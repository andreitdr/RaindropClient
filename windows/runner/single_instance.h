#ifndef RUNNER_SINGLE_INSTANCE_H_
#define RUNNER_SINGLE_INSTANCE_H_

#include <windows.h>

// One Raindrop per signed-in Windows user.
//
// Two processes on the same identity and the same encrypted stores would race
// each other for MLS epochs, the message cache and the session tokens, so a
// second launch - the Start menu, a pinned taskbar icon, the executable again -
// does not start another app: it brings the running one's window back (from
// the notification area too) and exits.
//
// The first instance holds a named mutex in the session's own namespace for
// its whole life; the window is found by its class, which is Raindrop's alone.

// The main window's class, unique to Raindrop so another instance finds it.
inline constexpr wchar_t kRaindropWindowClass[] = L"RAINDROP_CLIENT_WINDOW";

// The registered message a second instance posts to the running window to
// have it shown and brought to the front. RaindropShell handles it.
UINT RaindropShowWindowMessage();

class SingleInstance {
 public:
  SingleInstance();
  ~SingleInstance();

  SingleInstance(const SingleInstance&) = delete;
  SingleInstance& operator=(const SingleInstance&) = delete;

  // True when this process is the only Raindrop and should start. Otherwise
  // the running one has been asked to show its window, and this one should
  // exit. If the running one is on its way out, this one waits a moment for
  // it and then starts in its place.
  bool Acquire();

 private:
  HANDLE mutex_ = nullptr;
  bool owned_ = false;
};

#endif  // RUNNER_SINGLE_INSTANCE_H_
