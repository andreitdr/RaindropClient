//! Whether the person here is the computer's owner: Windows Hello. Linux has nothing of the kind.

#[cfg(windows)]
mod system {
    use windows::{
        Security::Credentials::UI::{
            UserConsentVerificationResult, UserConsentVerifier, UserConsentVerifierAvailability,
        },
        Win32::{Foundation::HWND, System::WinRT::IUserConsentVerifierInterop},
        core::{HSTRING, factory},
    };
    use windows_future::IAsyncOperation;

    pub fn can_check_owner() -> bool {
        let found = UserConsentVerifier::CheckAvailabilityAsync().and_then(|asked| asked.join());
        found.is_ok_and(|found| found == UserConsentVerifierAvailability::Available)
    }

    /// Shows Windows' own prompt over the window with this handle, and waits for the answer.
    pub fn is_owner(window: isize, reason: &str) -> bool {
        let ask = || {
            let verifier = factory::<UserConsentVerifier, IUserConsentVerifierInterop>()?;
            let window = HWND(window as *mut _);
            // SAFETY: Windows checks the handle itself, and only refuses when the window is gone.
            let asked: IAsyncOperation<UserConsentVerificationResult> =
                unsafe { verifier.RequestVerificationForWindowAsync(window, &HSTRING::from(reason)) }?;
            asked.join()
        };
        ask().is_ok_and(|answer| answer == UserConsentVerificationResult::Verified)
    }
}

#[cfg(not(windows))]
mod system {
    pub fn can_check_owner() -> bool {
        false
    }

    pub fn is_owner(_: isize, _: &str) -> bool {
        false
    }
}

pub use system::{can_check_owner, is_owner};
