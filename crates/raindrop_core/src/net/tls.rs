//! Which server this is: the system's own trust first, and a pinned certificate where that fails.
//!
//! Most Raindrop servers have a certificate they made themselves, which no system trusts. The first connection
//! records its fingerprint, and every later one requires that certificate, as SSH does with host keys. A
//! certificate the system trusts never reaches the pin, but is recorded all the same: a server known without one would
//! be open to anybody with a certificate they made themselves.

use std::{
    fmt,
    sync::{
        Arc, OnceLock,
        atomic::{AtomicBool, Ordering},
    },
    time::Duration,
};

use parking_lot::Mutex;
use rustls::{
    CertificateError, ClientConfig, DigitallySignedStruct, Error, SignatureScheme,
    client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier},
    crypto::CryptoProvider,
    pki_types::{CertificateDer, ServerName, UnixTime},
};
use sha2::{Digest, Sha256};
use tokio::net::TcpStream;
use tokio_rustls::TlsConnector;

pub type TlsStream = tokio_rustls::client::TlsStream<TcpStream>;

/// How long connecting may take, the TLS handshake included.
const CONNECT_TIMEOUT: Duration = Duration::from_secs(10);

/// The SHA-256 of a certificate, written as lower-case hex.
#[derive(Clone, PartialEq, Eq, Hash)]
pub struct Fingerprint(String);

impl Fingerprint {
    pub fn of(certificate: &CertificateDer<'_>) -> Self {
        Self(
            Sha256::digest(certificate)
                .iter()
                .map(|byte| format!("{byte:02x}"))
                .collect(),
        )
    }

    /// Reads one however it is written: the server's console has colons and capitals.
    pub fn parse(text: &str) -> Self {
        let digits = text.chars().filter(char::is_ascii_hexdigit);
        Self(digits.map(|digit| digit.to_ascii_lowercase()).collect())
    }

    pub fn as_str(&self) -> &str {
        &self.0
    }
}

impl fmt::Debug for Fingerprint {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(&self.0)
    }
}

/// The certificate one server is held to, and what its last connection presented.
#[derive(Debug, Default)]
pub struct Pinner {
    pinned: Mutex<Option<Fingerprint>>,
    presented: Mutex<Option<Fingerprint>>,
    system_trusts: AtomicBool,
    refused: AtomicBool,
}

impl Pinner {
    /// Holds the server to `pinned`. When nothing is pinned yet it takes the first certificate it is shown, and holds the
    /// server to that one.
    pub fn new(pinned: Option<Fingerprint>) -> Arc<Self> {
        Arc::new(Self {
            pinned: Mutex::new(pinned),
            ..Self::default()
        })
    }

    /// Accepts only what the system trusts.
    pub(super) fn of_the_system() -> Arc<Self> {
        // No certificate has this one.
        Self::new(Some(Fingerprint::parse("")))
    }

    /// The certificate that the server is held to: the first one shown, when none was known before.
    pub fn pinned(&self) -> Option<Fingerprint> {
        self.pinned.lock().clone()
    }

    /// The certificate last presented, whether or not it was accepted.
    pub fn presented(&self) -> Option<Fingerprint> {
        self.presented.lock().clone()
    }

    /// Whether the system trusted that certificate by itself, and so nothing else was asked of it.
    pub fn system_trusts(&self) -> bool {
        self.system_trusts.load(Ordering::Acquire)
    }

    /// Whether the last certificate was refused, which a failed connection does not say.
    pub fn refused(&self) -> bool {
        self.refused.load(Ordering::Acquire)
    }

    /// Holds later connections to `fingerprint`.
    pub fn pin(&self, fingerprint: Fingerprint) {
        *self.pinned.lock() = Some(fingerprint);
    }

    /// Whether a certificate that was `presented` is accepted.
    pub(crate) fn check(&self, presented: Fingerprint, system_trusts: bool) -> bool {
        let is_pinned = *self.pinned.lock().get_or_insert_with(|| presented.clone()) == presented;
        let accepted = system_trusts || is_pinned;
        *self.presented.lock() = Some(presented);
        self.system_trusts.store(system_trusts, Ordering::Release);
        self.refused.store(!accepted, Ordering::Release);
        accepted
    }

    /// Connects to `host` and checks it, speaking the first of `protocols` it knows.
    pub(super) async fn connect(
        self: &Arc<Self>,
        host: &str,
        port: u16,
        protocols: &[&str],
    ) -> std::io::Result<TlsStream> {
        let mut config = ClientConfig::builder_with_provider(provider())
            .with_safe_default_protocol_versions()
            .map_err(std::io::Error::other)?
            .dangerous()
            .with_custom_certificate_verifier(Arc::new(Verifier {
                system: system_verifier().map_err(std::io::Error::other)?,
                pinner: self.clone(),
            }))
            .with_no_client_auth();
        config.alpn_protocols = protocols.iter().map(|protocol| protocol.as_bytes().to_vec()).collect();
        let name = ServerName::try_from(host.to_owned())
            .map_err(|_| std::io::Error::other(format!("{host} is not a server's address")))?;
        let connect = async {
            let stream = TcpStream::connect((host, port)).await?;
            stream.set_nodelay(true)?;
            TlsConnector::from(Arc::new(config)).connect(name, stream).await
        };
        tokio::time::timeout(CONNECT_TIMEOUT, connect)
            .await
            .map_err(|_| std::io::Error::from(std::io::ErrorKind::TimedOut))?
    }
}

fn provider() -> Arc<CryptoProvider> {
    static PROVIDER: OnceLock<Arc<CryptoProvider>> = OnceLock::new();
    PROVIDER
        .get_or_init(|| Arc::new(rustls::crypto::aws_lc_rs::default_provider()))
        .clone()
}

type SystemVerifier = Arc<dyn ServerCertVerifier>;

/// The system's trust, read once: it is slow to load.
fn system_verifier() -> Result<SystemVerifier, Error> {
    static SYSTEM: Mutex<Option<SystemVerifier>> = Mutex::new(None);
    let mut system = SYSTEM.lock();
    if let Some(verifier) = &*system {
        return Ok(verifier.clone());
    }
    let verifier = load_system_verifier()?;
    *system = Some(verifier.clone());
    Ok(verifier)
}

#[cfg(not(target_os = "android"))]
fn load_system_verifier() -> Result<SystemVerifier, Error> {
    Ok(Arc::new(rustls_platform_verifier::Verifier::new(provider())?))
}

/// Android's trusted certificates are PEM files, updated with the system (`conscrypt`) or with the phone.
#[cfg(target_os = "android")]
fn load_system_verifier() -> Result<SystemVerifier, Error> {
    use rustls::{RootCertStore, client::WebPkiServerVerifier, pki_types::pem::PemObject};

    let mut roots = RootCertStore::empty();
    for folder in ["/apex/com.android.conscrypt/cacerts", "/system/etc/security/cacerts"] {
        let files = std::fs::read_dir(folder).into_iter().flatten().flatten();
        roots.add_parsable_certificates(files.filter_map(|file| CertificateDer::from_pem_file(file.path()).ok()));
        if !roots.is_empty() {
            break;
        }
    }
    let verifier = WebPkiServerVerifier::builder_with_provider(Arc::new(roots), provider())
        .build()
        .map_err(|error| Error::General(error.to_string()))?;
    Ok(verifier)
}

#[derive(Debug)]
struct Verifier {
    system: SystemVerifier,
    pinner: Arc<Pinner>,
}

impl ServerCertVerifier for Verifier {
    fn verify_server_cert(
        &self,
        certificate: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        name: &ServerName<'_>,
        ocsp_response: &[u8],
        now: UnixTime,
    ) -> Result<ServerCertVerified, Error> {
        let trusted = self
            .system
            .verify_server_cert(certificate, intermediates, name, ocsp_response, now);
        if self.pinner.check(Fingerprint::of(certificate), trusted.is_ok()) {
            return Ok(ServerCertVerified::assertion());
        }
        Err(Error::InvalidCertificate(
            CertificateError::ApplicationVerificationFailure,
        ))
    }

    // The certificate may be one the server made, but the server still has to hold its key.
    fn verify_tls12_signature(
        &self,
        message: &[u8],
        certificate: &CertificateDer<'_>,
        signature: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        rustls::crypto::verify_tls12_signature(
            message,
            certificate,
            signature,
            &provider().signature_verification_algorithms,
        )
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        certificate: &CertificateDer<'_>,
        signature: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, Error> {
        rustls::crypto::verify_tls13_signature(
            message,
            certificate,
            signature,
            &provider().signature_verification_algorithms,
        )
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        provider().signature_verification_algorithms.supported_schemes()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Trusts the certificates whose first byte is 1.
    #[derive(Debug)]
    struct System;

    impl ServerCertVerifier for System {
        fn verify_server_cert(
            &self,
            certificate: &CertificateDer<'_>,
            _: &[CertificateDer<'_>],
            _: &ServerName<'_>,
            _: &[u8],
            _: UnixTime,
        ) -> Result<ServerCertVerified, Error> {
            if certificate[0] == 1 {
                return Ok(ServerCertVerified::assertion());
            }
            Err(Error::InvalidCertificate(CertificateError::UnknownIssuer))
        }

        fn verify_tls12_signature(
            &self,
            _: &[u8],
            _: &CertificateDer<'_>,
            _: &DigitallySignedStruct,
        ) -> Result<HandshakeSignatureValid, Error> {
            unreachable!()
        }

        fn verify_tls13_signature(
            &self,
            _: &[u8],
            _: &CertificateDer<'_>,
            _: &DigitallySignedStruct,
        ) -> Result<HandshakeSignatureValid, Error> {
            unreachable!()
        }

        fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
            unreachable!()
        }
    }

    #[test]
    fn a_server_the_system_trusted_is_not_open_to_a_certificate_anybody_made() {
        let (issued, renewed, homemade) = ([1, 1], [1, 2], [2, 2]);
        let accepts = |pinner: &Arc<Pinner>, certificate: &[u8]| {
            let verifier = Verifier {
                system: Arc::new(System),
                pinner: pinner.clone(),
            };
            let name = ServerName::try_from("chat.example").unwrap();
            let certificate = CertificateDer::from(certificate.to_vec());
            verifier
                .verify_server_cert(&certificate, &[], &name, &[], UnixTime::now())
                .is_ok()
        };

        let first = Pinner::new(None);
        assert!(accepts(&first, &issued) && first.system_trusts());
        assert!(!accepts(&first, &homemade), "also before the pin is kept anywhere");
        let later = Pinner::new(first.pinned());
        assert!(!accepts(&later, &homemade) && later.refused());
        assert!(accepts(&later, &renewed) && !later.refused(), "its owner renewed it");
        assert!(accepts(&later, &issued));
    }
}
