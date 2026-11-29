#include "notifications.h"

#include <flutter/standard_method_codec.h>
#include <roapi.h>
#include <shobjidl_core.h>
#include <windows.data.xml.dom.h>
#include <windows.foundation.h>
#include <windows.ui.notifications.h>
#include <wrl.h>
#include <wrl/wrappers/corewrappers.h>

#include <string>

namespace {

using ABI::Windows::Data::Xml::Dom::IXmlDocument;
using ABI::Windows::Data::Xml::Dom::IXmlDocumentIO;
using ABI::Windows::Foundation::ITypedEventHandler;
using ABI::Windows::UI::Notifications::IToastActivatedEventArgs;
using ABI::Windows::UI::Notifications::IToastNotification;
using ABI::Windows::UI::Notifications::IToastNotification2;
using ABI::Windows::UI::Notifications::IToastNotificationFactory;
using ABI::Windows::UI::Notifications::IToastNotificationHistory;
using ABI::Windows::UI::Notifications::IToastNotificationManagerStatics;
using ABI::Windows::UI::Notifications::IToastNotificationManagerStatics2;
using ABI::Windows::UI::Notifications::IToastNotifier;
using ABI::Windows::UI::Notifications::ToastNotification;
using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HString;
using Microsoft::WRL::Wrappers::HStringReference;

constexpr wchar_t kAppId[] = L"Raindrop.Client";

// A toast's click, posted to the window's thread from the one Windows reports
// it on. lparam is a heap-allocated std::string: the toast's launch argument.
constexpr UINT kToastOpened = WM_APP + 40;

std::wstring Widen(const std::string& text) {
  if (text.empty()) return std::wstring();
  const int length = ::MultiByteToWideChar(
      CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0);
  std::wstring wide(static_cast<size_t>(length), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.data(), static_cast<int>(text.size()),
                        wide.data(), length);
  return wide;
}

std::string Narrow(const wchar_t* text, UINT32 length) {
  if (length == 0) return std::string();
  const int size = ::WideCharToMultiByte(CP_UTF8, 0, text,
                                         static_cast<int>(length), nullptr, 0,
                                         nullptr, nullptr);
  std::string narrow(static_cast<size_t>(size), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, text, static_cast<int>(length),
                        narrow.data(), size, nullptr, nullptr);
  return narrow;
}

// What goes inside the toast's XML, escaped.
std::wstring Escape(const std::wstring& text) {
  std::wstring escaped;
  for (wchar_t c : text) {
    switch (c) {
      case L'&': escaped += L"&amp;"; break;
      case L'<': escaped += L"&lt;"; break;
      case L'>': escaped += L"&gt;"; break;
      case L'"': escaped += L"&quot;"; break;
      case L'\'': escaped += L"&apos;"; break;
      default: escaped += c;
    }
  }
  return escaped;
}

std::string StringAt(const flutter::EncodableMap& map, const char* key) {
  auto found = map.find(flutter::EncodableValue(key));
  if (found == map.end()) return std::string();
  const auto* text = std::get_if<std::string>(&found->second);
  return text != nullptr ? *text : std::string();
}

ComPtr<IToastNotificationManagerStatics> Manager() {
  ComPtr<IToastNotificationManagerStatics> manager;
  ::RoGetActivationFactory(
      HStringReference(
          RuntimeClass_Windows_UI_Notifications_ToastNotificationManager)
          .Get(),
      __uuidof(IToastNotificationManagerStatics),
      reinterpret_cast<void**>(manager.GetAddressOf()));
  return manager;
}

}  // namespace

void MessageNotifications::RegisterAppId() {
  ::SetCurrentProcessExplicitAppUserModelID(kAppId);

  HKEY key = nullptr;
  const std::wstring path =
      std::wstring(L"Software\\Classes\\AppUserModelId\\") + kAppId;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, path.c_str(), 0, nullptr, 0,
                        KEY_SET_VALUE, nullptr, &key, nullptr) == ERROR_SUCCESS) {
    const wchar_t name[] = L"Raindrop";
    ::RegSetValueExW(key, L"DisplayName", 0, REG_SZ,
                     reinterpret_cast<const BYTE*>(name), sizeof(name));
    ::RegCloseKey(key);
  }
}

MessageNotifications::MessageNotifications(HWND window,
                                           flutter::BinaryMessenger* messenger)
    : window_(window) {
  channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
      messenger, "raindrop/notifications",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler([this](const auto& call, auto result) {
    Handle(call, std::move(result));
  });
}

MessageNotifications::~MessageNotifications() {
  if (channel_) channel_->SetMethodCallHandler(nullptr);
}

void MessageNotifications::Handle(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const auto* arguments = std::get_if<flutter::EncodableMap>(call.arguments());
  const flutter::EncodableMap empty;
  const flutter::EncodableMap& map = arguments != nullptr ? *arguments : empty;

  if (method == "requestPermission") {
    result->Success(flutter::EncodableValue(true));
    return;
  }
  if (method == "show") {
    Show(map);
  } else if (method == "cancelChannel") {
    const std::wstring tag = Widen(StringAt(map, "channelId"));
    Remove(Widen(StringAt(map, "serverTag")), &tag);
  } else if (method == "cancelServer") {
    Remove(Widen(StringAt(map, "serverTag")), nullptr);
  } else if (method != "takeLaunchTap" && method != "pushToken" &&
             method != "setPushKey" && method != "removePushKey") {
    result->NotImplemented();
    return;
  }
  // Nothing launches the app from a toast here, and nothing pushes to a
  // desktop: those answer null.
  result->Success();
}

void MessageNotifications::Show(const flutter::EncodableMap& arguments) {
  const std::string server_tag = StringAt(arguments, "serverTag");
  const std::string channel_id = StringAt(arguments, "channelId");
  if (server_tag.empty() || channel_id.empty()) return;
  const std::string message_id = StringAt(arguments, "messageId");

  // The launch argument the click hands back: serverTag|channelId|messageId.
  // None of the three contains a '|': they are the app's ids and UUIDs.
  const std::wstring launch =
      Widen(server_tag + "|" + channel_id + "|" + message_id);
  const std::wstring xml =
      L"<toast launch=\"" + Escape(launch) +
      L"\"><visual><binding template=\"ToastGeneric\"><text>" +
      Escape(Widen(StringAt(arguments, "title"))) + L"</text><text>" +
      Escape(Widen(StringAt(arguments, "body"))) +
      L"</text></binding></visual></toast>";

  ComPtr<IInspectable> instance;
  ComPtr<IXmlDocument> document;
  if (FAILED(::RoActivateInstance(
          HStringReference(RuntimeClass_Windows_Data_Xml_Dom_XmlDocument).Get(),
          instance.GetAddressOf())) ||
      FAILED(instance.As(&document))) {
    return;
  }
  ComPtr<IXmlDocumentIO> io;
  if (FAILED(document.As(&io)) ||
      FAILED(io->LoadXml(HStringReference(xml.c_str()).Get()))) {
    return;
  }

  ComPtr<IToastNotificationFactory> factory;
  if (FAILED(::RoGetActivationFactory(
          HStringReference(RuntimeClass_Windows_UI_Notifications_ToastNotification)
              .Get(),
          __uuidof(IToastNotificationFactory),
          reinterpret_cast<void**>(factory.GetAddressOf())))) {
    return;
  }
  ComPtr<IToastNotification> toast;
  if (FAILED(factory->CreateToastNotification(document.Get(), &toast))) return;

  // Tag and group make a channel's next toast replace this one, and let
  // reading the channel, or the server, take them down.
  ComPtr<IToastNotification2> tagged;
  if (SUCCEEDED(toast.As(&tagged))) {
    const std::wstring tag = Widen(channel_id);
    const std::wstring group = Widen(server_tag);
    tagged->put_Tag(HStringReference(tag.c_str()).Get());
    tagged->put_Group(HStringReference(group.c_str()).Get());
  }

  HWND window = window_;
  EventRegistrationToken token;
  toast->add_Activated(
      Callback<ITypedEventHandler<ToastNotification*, IInspectable*>>(
          [window](IToastNotification*, IInspectable* event) -> HRESULT {
            ComPtr<IInspectable> inspectable(event);
            ComPtr<IToastActivatedEventArgs> activated;
            if (FAILED(inspectable.As(&activated))) return S_OK;
            HString arguments;
            if (FAILED(activated->get_Arguments(arguments.GetAddressOf()))) {
              return S_OK;
            }
            UINT32 length = 0;
            const wchar_t* raw = arguments.GetRawBuffer(&length);
            auto* launch = new std::string(Narrow(raw, length));
            if (!::PostMessage(window, kToastOpened, 0,
                               reinterpret_cast<LPARAM>(launch))) {
              delete launch;
            }
            return S_OK;
          })
          .Get(),
      &token);

  ComPtr<IToastNotificationManagerStatics> manager = Manager();
  ComPtr<IToastNotifier> notifier;
  if (!manager || FAILED(manager->CreateToastNotifierWithId(
                      HStringReference(kAppId).Get(), &notifier))) {
    return;
  }
  notifier->Show(toast.Get());
}

void MessageNotifications::Remove(const std::wstring& group,
                                  const std::wstring* tag) {
  ComPtr<IToastNotificationManagerStatics> manager = Manager();
  ComPtr<IToastNotificationManagerStatics2> manager2;
  ComPtr<IToastNotificationHistory> history;
  if (!manager || FAILED(manager.As(&manager2)) ||
      FAILED(manager2->get_History(&history))) {
    return;
  }
  if (tag != nullptr) {
    history->RemoveGroupedTagWithId(HStringReference(tag->c_str()).Get(),
                                    HStringReference(group.c_str()).Get(),
                                    HStringReference(kAppId).Get());
  } else {
    history->RemoveGroupWithId(HStringReference(group.c_str()).Get(),
                               HStringReference(kAppId).Get());
  }
}

std::optional<LRESULT> MessageNotifications::HandleMessage(HWND hwnd,
                                                           UINT message,
                                                           WPARAM wparam,
                                                           LPARAM lparam) {
  if (message != kToastOpened) return std::nullopt;
  std::unique_ptr<std::string> launch(reinterpret_cast<std::string*>(lparam));
  Opened(*launch);
  return 0;
}

void MessageNotifications::Opened(const std::string& launch) {
  const size_t first = launch.find('|');
  const size_t second =
      first == std::string::npos ? std::string::npos : launch.find('|', first + 1);
  if (second == std::string::npos) return;

  // Back from the notification area, or from under other windows.
  ::ShowWindow(window_, SW_SHOW);
  if (::IsIconic(window_)) ::ShowWindow(window_, SW_RESTORE);
  ::SetForegroundWindow(window_);

  flutter::EncodableMap tap{
      {flutter::EncodableValue("serverTag"),
       flutter::EncodableValue(launch.substr(0, first))},
      {flutter::EncodableValue("channelId"),
       flutter::EncodableValue(launch.substr(first + 1, second - first - 1))},
      {flutter::EncodableValue("messageId"),
       flutter::EncodableValue(launch.substr(second + 1))},
  };
  channel_->InvokeMethod(
      "tap", std::make_unique<flutter::EncodableValue>(std::move(tap)));
}
