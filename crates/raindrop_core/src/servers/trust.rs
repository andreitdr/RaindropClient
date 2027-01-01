//! A server's long-lived key, and following a certificate its owner changed on purpose.
//!
//! A pinned certificate alone leaves an owner no way to renew it without every client refusing to connect. So the
//! server also keeps a P-256 key and signs the fingerprint of whatever certificate it presents. Once that key is
//! pinned, a new certificate is accepted only when the key vouches for the very one the connection saw. Anything else
//! stays a `certificate_mismatch`.

use aws_lc_rs::signature::{ECDSA_P256_SHA256_FIXED, UnparsedPublicKey};
use raindrop_proto::v1::{GetServerInfoRequest, GetServerInfoResponse};

use crate::{
    error::{ApiError, ApiResult},
    net::{Api, Fingerprint, Pinner, ServerChannel},
    storage::{KeystoreError, ServerSecrets},
};

/// Before what the server signs; its `ServerIdentityKey.TlsBindingContext`.
const BINDING_CONTEXT: &str = "raindrop/tls-binding/v1\n";

/// Whether `public_key` (an uncompressed P-256 point) signed `fingerprint` with `signature` (`r‖s`).
pub fn signed_certificate(public_key: &[u8], fingerprint: &Fingerprint, signature: &[u8]) -> bool {
    if public_key.len() != 65 {
        return false;
    }
    let message = format!("{BINDING_CONTEXT}{}", fingerprint.as_str());
    UnparsedPublicKey::new(&ECDSA_P256_SHA256_FIXED, public_key)
        .verify(message.as_bytes(), signature)
        .is_ok()
}

/// Whether what a server says about itself fits the certificate it `presented`: the fingerprint is that certificate's
/// and its own key signed it. A server without such a key passes on the fingerprint alone.
pub fn is_consistent(info: &GetServerInfoResponse, presented: &Fingerprint) -> bool {
    let advertised = info.tls_fingerprint.as_deref().map(Fingerprint::parse);
    if advertised.as_ref() != Some(presented) {
        return false;
    }
    match (&info.identity_key, &info.tls_binding_signature) {
        (Some(key), Some(signature)) => signed_certificate(key, presented, signature),
        _ => true,
    }
}

/// On the first connection to a server the certificate is taken on trust, so what it says about itself should at least
/// fit it. A certificate the system trusts needs no such vouching, and may be that of a proxy in front of the server.
pub fn check_first_contact(info: &GetServerInfoResponse, pinner: &Pinner) -> ApiResult<()> {
    let fits = pinner.system_trusts()
        || pinner
            .presented()
            .is_none_or(|presented| is_consistent(info, &presented));
    fits.then_some(()).ok_or_else(ApiError::certificate_mismatch)
}

/// For a pinned server whose certificate was refused. Asks it who it is over a connection that takes any certificate
/// and carries nothing else, and pins the new certificate only if the key pinned for `server` signed it.
pub async fn follow_certificate_change(
    server: &str,
    host: &str,
    port: u16,
    secrets: &ServerSecrets,
) -> ApiResult<Fingerprint> {
    // Without a key nothing can vouch for the new certificate: the case pinning is there to refuse.
    let pinned = secrets.identity_key(server).map_err(keystore_failed)?;
    let pinned = pinned.ok_or_else(ApiError::certificate_mismatch)?;

    let probe = ServerChannel::new(host, port, None);
    let info = Api::anonymous(probe.clone())
        .get_server_info(GetServerInfoRequest {})
        .await?;
    let vouched = |presented: &Fingerprint| vouches(&pinned, &info, presented);
    let presented = probe.pinner().presented().filter(vouched);
    let presented = presented.ok_or_else(ApiError::certificate_mismatch)?;
    secrets.pin_fingerprint(server, &presented).map_err(keystore_failed)?;
    Ok(presented)
}

/// Once a session is open. A certificate that the system trusts may have taken the pinned one's place, as after a renewal:
/// the pin follows it if the server's own key signed it, so the old one is no longer accepted either.
pub fn follow_renewal(
    server: &str,
    server_key: &[u8],
    info: &GetServerInfoResponse,
    pinner: &Pinner,
    secrets: &ServerSecrets,
) -> Result<(), KeystoreError> {
    let is_new = |presented: &Fingerprint| pinner.pinned().as_ref() != Some(presented);
    if let Some(presented) = pinner.presented().filter(is_new)
        && vouches(server_key, info, &presented)
    {
        secrets.pin_fingerprint(server, &presented)?;
        pinner.pin(presented);
    }
    Ok(())
}

/// Whether this is the server with that key, and `presented` is a certificate it signed.
fn vouches(server_key: &[u8], info: &GetServerInfoResponse, presented: &Fingerprint) -> bool {
    info.identity_key.as_deref() == Some(server_key)
        && info.tls_binding_signature.is_some()
        && is_consistent(info, presented)
}

fn keystore_failed(error: KeystoreError) -> ApiError {
    ApiError::new("keystore_failed", error.to_string())
}

#[cfg(test)]
mod tests {
    use std::sync::Arc;

    use base64::{Engine, prelude::BASE64_STANDARD};

    use super::*;
    use crate::storage::MemoryKeystore;

    // What a running RaindropServer said, so this is checked against what .NET really signs.
    const PRESENTED: &str = "b5f1c984e9bb012c0f7372a3501977145c5a3dcd224b1a7b984efad09f807975";

    fn info() -> GetServerInfoResponse {
        let decode = |text| BASE64_STANDARD.decode(text).unwrap();
        GetServerInfoResponse {
            protocol_version: "2".into(),
            tls_fingerprint: Some(
                "B5:F1:C9:84:E9:BB:01:2C:0F:73:72:A3:50:19:77:14:5C:5A:3D:CD:22:4B:1A:7B:98:4E:FA:D0:9F:80:79:75"
                    .into(),
            ),
            identity_key: Some(decode(
                "BB+JzxqycAN/b7ie4UUbXzC1ctO1eB6KKbgkrs2X+yMrAx2XZvPTPShYsOIIFXi13tmOmkl9v2y6bYze6V1RnDg=",
            )),
            tls_binding_signature: Some(decode(
                "TVg9ue1EUkZxRsBtpESjjERgZON3aIfoiPHNtI96qBkcYzzNH4r3An1fBchu0vcH9Y+rwj+Y9yu7KjByX8YxkA==",
            )),
            ..Default::default()
        }
    }

    #[test]
    fn the_servers_own_signature_is_accepted_and_nothing_else() {
        let presented = Fingerprint::parse(PRESENTED);
        assert!(is_consistent(&info(), &presented));

        let other = Fingerprint::parse(&PRESENTED.replacen("b5", "b6", 1));
        let mut lying = info();
        lying.tls_fingerprint = Some(other.as_str().into());
        assert!(!is_consistent(&info(), &other), "not the certificate it speaks of");
        assert!(!is_consistent(&lying, &other), "not the one it signed");

        let mut tampered = info();
        tampered.tls_binding_signature.as_mut().unwrap()[10] ^= 1;
        assert!(!is_consistent(&tampered, &presented));

        let mut off_the_curve = vec![0; 65];
        off_the_curve[0] = 4;
        for key in [off_the_curve, vec![0, 0, 0]] {
            let mut malformed = info();
            malformed.identity_key = Some(key);
            assert!(!is_consistent(&malformed, &presented));
        }
    }

    #[test]
    fn the_pin_follows_a_renewal_that_the_servers_own_key_signed() {
        let (old, new) = (Fingerprint::parse(&"ab".repeat(32)), Fingerprint::parse(PRESENTED));
        let key = info().identity_key.unwrap();
        let follows = |info: &GetServerInfoResponse, key: &[u8]| {
            let secrets = ServerSecrets::new(Arc::new(MemoryKeystore::default()));
            let pinner = Pinner::new(Some(old.clone()));
            assert!(pinner.check(new.clone(), true), "the system trusts it");
            follow_renewal("home", key, info, &pinner, &secrets).unwrap();
            let kept = secrets.fingerprint("home").unwrap();
            assert_eq!(kept.is_some(), pinner.pinned().as_ref() == Some(&new));
            kept == Some(new.clone())
        };
        assert!(follows(&info(), &key));

        let mut other = key.clone();
        other[20] ^= 1;
        assert!(!follows(&info(), &other), "another server's certificate");
        let mut unsigned = info();
        unsigned.tls_binding_signature = None;
        assert!(!follows(&unsigned, &key));
    }

    #[test]
    fn a_server_without_a_key_passes_on_its_fingerprint() {
        let mut old = info();
        old.identity_key = None;
        old.tls_binding_signature = None;
        assert!(is_consistent(&old, &Fingerprint::parse(PRESENTED)));
        old.tls_fingerprint = None;
        assert!(!is_consistent(&old, &Fingerprint::parse(PRESENTED)));
    }
}
