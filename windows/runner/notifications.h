#ifndef RUNNER_NOTIFICATIONS_H_
#define RUNNER_NOTIFICATIONS_H_

#include <flutter/binary_messenger.h>
#include <flutter/encodable_value.h>
#include <flutter/method_channel.h>
#include <windows.h>

#include <memory>
#include <optional>
#include <string>

// Message notifications on Windows - toasts - over `raindrop/notifications`
// (see lib/core/notifications/notification_host.dart).
//
// From Dart: `requestPermission` (granted: Windows asks nothing first),
// `show`, `cancelChannel`, `cancelServer`, `takeLaunchTap`. Back to Dart:
// `tap`, when the person clicks a toast, after the window is brought back.
//
// The app is not packaged, so it gives itself an AppUserModelID
// (RegisterAppId, called before any window exists) and registers that id's
// display name under HKCU, which is what Windows shows toasts as coming from.
// A toast is clicked while the app runs - it keeps running with its window
// closed - so the click is heard in-process; no COM activator is registered.
//
// One toast per channel: a new message replaces the channel's last one
// (same tag and group), and reading the channel takes it down.
class MessageNotifications {
 public:
  // The id toasts are sent under. Call first thing in wWinMain.
  static void RegisterAppId();

  MessageNotifications(HWND window, flutter::BinaryMessenger* messenger);
  ~MessageNotifications();

  MessageNotifications(const MessageNotifications&) = delete;
  MessageNotifications& operator=(const MessageNotifications&) = delete;

  // Gives this the main window's |message| before Flutter sees it: a toast's
  // click, posted here from the thread Windows reports it on.
  std::optional<LRESULT> HandleMessage(HWND hwnd, UINT message, WPARAM wparam,
                                       LPARAM lparam);

 private:
  void Handle(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  void Show(const flutter::EncodableMap& arguments);
  void Remove(const std::wstring& group, const std::wstring* tag);
  void Opened(const std::string& launch);

  HWND window_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> channel_;
};

#endif  // RUNNER_NOTIFICATIONS_H_
