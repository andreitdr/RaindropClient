#include "single_instance.h"

namespace {

// Local\ is the logon session's namespace: each Windows user signed in to the
// machine (fast user switching, Remote Desktop) has a Raindrop of their own.
constexpr wchar_t kMutexName[] = L"Local\\Raindrop.Client.SingleInstance";

// How long a second launch looks for the running instance's window: the first
// instance takes the mutex before it has created the window.
constexpr int kAttempts = 50;
constexpr DWORD kAttemptDelayMs = 100;

}  // namespace

UINT RaindropShowWindowMessage() {
  static const UINT message =
      ::RegisterWindowMessageW(L"Raindrop.Client.ShowWindow");
  return message;
}

SingleInstance::SingleInstance() = default;

SingleInstance::~SingleInstance() {
  if (mutex_ != nullptr) {
    if (owned_) {
      ::ReleaseMutex(mutex_);
    }
    ::CloseHandle(mutex_);
  }
}

bool SingleInstance::Acquire() {
  mutex_ = ::CreateMutexW(nullptr, TRUE, kMutexName);
  if (mutex_ == nullptr) {
    // Nothing to coordinate with (out of handles, or a name another program
    // holds with other rights): starting is better than refusing to.
    return true;
  }
  if (::GetLastError() != ERROR_ALREADY_EXISTS) {
    owned_ = true;
    return true;
  }

  for (int attempt = 0; attempt < kAttempts; ++attempt) {
    // The running instance quit (or crashed) since: start in its place.
    const DWORD wait = ::WaitForSingleObject(mutex_, 0);
    if (wait == WAIT_OBJECT_0 || wait == WAIT_ABANDONED) {
      owned_ = true;
      return true;
    }

    HWND window = ::FindWindowW(kRaindropWindowClass, nullptr);
    if (window != nullptr) {
      // This process was started by the person, so it may hand the right to
      // take the foreground to the one that has the window.
      DWORD process = 0;
      ::GetWindowThreadProcessId(window, &process);
      if (process != 0) {
        ::AllowSetForegroundWindow(process);
      }
      ::PostMessageW(window, RaindropShowWindowMessage(), 0, 0);
      return false;
    }
    ::Sleep(kAttemptDelayMs);
  }

  // Another instance holds the mutex but never showed a window: still
  // starting very slowly, or stuck. Starting a second one beside it is what
  // this guards against, so step aside.
  return false;
}
