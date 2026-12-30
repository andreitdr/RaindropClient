//! Whether a message could be reported.

use raindrop_crypto::session::verify_message_attestation;

use super::payload::{Payload, PayloadKind};

/// Who sent a message, as the encryption proves it.
pub struct Sender<'a> {
    pub device_id: &'a str,
    /// The device's certificate, when this device has it.
    pub certificate: Option<&'a [u8]>,
}

/// Whether the server would refuse a report of this message, so that somebody could write what they like and never
/// answer for it: without the sending device's signature, or with one over something else. Such a message is not shown.
///
/// `stated_device` is the device that the server names. A sender whose certificate is not known is given the benefit of
/// the doubt: that only happens to a message from before they were kept.
pub fn is_unproven(payload: &Payload, channel: &str, sender: &Sender<'_>, stated_device: Option<&str>) -> bool {
    if !matches!(payload.kind, PayloadKind::Text | PayloadKind::Files | PayloadKind::Edit) {
        return false;
    }
    let Some(attestation) = &payload.attestation else {
        return true;
    };
    let with_files = payload.attests_files();
    if (!payload.files.is_empty() && !with_files)
        || stated_device.is_some_and(|stated| stated != sender.device_id)
        || (with_files && !payload.attested_files().all(|(id, _)| is_plain_uuid(id)))
    {
        return true;
    }
    let attested = payload.attested(channel);
    sender
        .certificate
        .is_some_and(|certificate| !verify_message_attestation(certificate, &attested, attestation, with_files))
}

/// Written as the server writes them. Another way to write the same one would not be what was signed.
fn is_plain_uuid(id: &str) -> bool {
    uuid::Uuid::try_parse(id).is_ok_and(|uuid| uuid.hyphenated().to_string() == id)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_message_without_a_signature_for_all_of_it_is_unproven() {
        let sender = Sender {
            device_id: "phone",
            certificate: None,
        };
        let mut payload = Payload::new(PayloadKind::Text, "hi", "c", 0);
        let unproven = |payload: &Payload, stated| is_unproven(payload, "channel", &sender, stated);
        assert!(unproven(&payload, None));
        payload.attestation = Some(vec![1; 64]);
        assert!(!unproven(&payload, None) && !unproven(&payload, Some("phone")));
        assert!(unproven(&payload, Some("laptop")), "the server names another device");
        let known = Sender {
            certificate: Some(&[1, 2, 3]),
            ..sender
        };
        assert!(is_unproven(&payload, "channel", &known, None));

        for kind in [PayloadKind::Reaction, PayloadKind::Unknown("poll".into())] {
            assert!(!unproven(&Payload::new(kind, "", "c", 0), None), "nobody reports those");
        }
        assert!(is_plain_uuid("0f8fad5b-d9cb-469f-a165-70867728950e"));
        assert!(!is_plain_uuid("0F8FAD5B-D9CB-469F-A165-70867728950E"));
        assert!(!is_plain_uuid("0f8fad5bd9cb469fa16570867728950e"));
    }
}
