#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>

#include <memory>

#include "notifications.h"
#include "raindrop_shell.h"
#include "win32_window.h"

// A window that does nothing but host a Flutter view.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // What closing the window does, and the notification-area icon. Declared
  // after the controller, so it is destroyed first: its channels are on the
  // controller's engine.
  std::unique_ptr<RaindropShell> shell_;

  // Message toasts, and opening the one the person clicked. Same reason to
  // be declared after the controller.
  std::unique_ptr<MessageNotifications> notifications_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
