#include "notifications.h"

#include <gio/gio.h>

#include <iterator>
#include <map>
#include <string>

namespace {

constexpr const char* kService = "org.freedesktop.Notifications";
constexpr const char* kPath = "/org/freedesktop/Notifications";
constexpr const char* kInterface = "org.freedesktop.Notifications";

struct Tap {
  std::string server_tag;
  std::string channel_id;
  std::string message_id;
};

struct Notifications {
  FlMethodChannel* channel = nullptr;
  GtkWindow* window = nullptr;
  GDBusConnection* bus = nullptr;
  // Each channel's notification on screen, by "serverTag/channelId".
  std::map<std::string, guint32> by_thread;
  // What each one opens, by its id.
  std::map<guint32, Tap> taps;
};

Notifications* state = nullptr;

std::string StringAt(FlValue* map, const char* key) {
  if (map == nullptr || fl_value_get_type(map) != FL_VALUE_TYPE_MAP) return "";
  FlValue* value = fl_value_lookup_string(map, key);
  return value != nullptr && fl_value_get_type(value) == FL_VALUE_TYPE_STRING
             ? fl_value_get_string(value)
             : "";
}

std::string Thread(const std::string& server_tag,
                   const std::string& channel_id) {
  return server_tag + "/" + channel_id;
}

void Forget(guint32 id) {
  state->taps.erase(id);
  for (auto it = state->by_thread.begin(); it != state->by_thread.end();) {
    it = it->second == id ? state->by_thread.erase(it) : std::next(it);
  }
}

void Close(guint32 id) {
  if (state->bus == nullptr) return;
  g_dbus_connection_call(state->bus, kService, kPath, kInterface,
                         "CloseNotification", g_variant_new("(u)", id),
                         nullptr, G_DBUS_CALL_FLAGS_NONE, -1, nullptr, nullptr,
                         nullptr);
  Forget(id);
}

// The service's answer to Notify: the id the notification goes by.
struct Pending {
  std::string thread;
  Tap tap;
};

void OnNotified(GObject* source, GAsyncResult* result, gpointer data) {
  Pending* pending = static_cast<Pending*>(data);
  g_autoptr(GError) error = nullptr;
  g_autoptr(GVariant) reply =
      g_dbus_connection_call_finish(G_DBUS_CONNECTION(source), result, &error);
  if (reply != nullptr && state != nullptr) {
    guint32 id = 0;
    g_variant_get(reply, "(u)", &id);
    state->by_thread[pending->thread] = id;
    state->taps[id] = pending->tap;
  }
  delete pending;
}

void Show(FlValue* arguments) {
  if (state->bus == nullptr) return;
  Tap tap{StringAt(arguments, "serverTag"), StringAt(arguments, "channelId"),
          StringAt(arguments, "messageId")};
  if (tap.server_tag.empty() || tap.channel_id.empty()) return;
  const std::string thread = Thread(tap.server_tag, tap.channel_id);
  const std::string title = StringAt(arguments, "title");
  const std::string body = StringAt(arguments, "body");

  auto existing = state->by_thread.find(thread);
  const guint32 replaces = existing == state->by_thread.end() ? 0 : existing->second;

  GVariantBuilder actions;
  g_variant_builder_init(&actions, G_VARIANT_TYPE("as"));
  // "default" is what clicking the notification itself invokes.
  g_variant_builder_add(&actions, "s", "default");
  g_variant_builder_add(&actions, "s", "Open");

  GVariantBuilder hints;
  g_variant_builder_init(&hints, G_VARIANT_TYPE("a{sv}"));
  g_variant_builder_add(&hints, "{sv}", "desktop-entry",
                        g_variant_new_string(APPLICATION_ID));
  g_variant_builder_add(&hints, "{sv}", "category",
                        g_variant_new_string("im.received"));

  g_dbus_connection_call(
      state->bus, kService, kPath, kInterface, "Notify",
      g_variant_new("(susssasa{sv}i)", "Raindrop", replaces, "", title.c_str(),
                    body.c_str(), &actions, &hints, -1),
      G_VARIANT_TYPE("(u)"), G_DBUS_CALL_FLAGS_NONE, -1, nullptr, OnNotified,
      new Pending{thread, tap});
}

void OnSignal(GDBusConnection* connection, const gchar* sender,
              const gchar* path, const gchar* interface, const gchar* signal,
              GVariant* parameters, gpointer data) {
  if (state == nullptr) return;
  if (g_strcmp0(signal, "NotificationClosed") == 0) {
    guint32 id = 0;
    guint32 reason = 0;
    g_variant_get(parameters, "(uu)", &id, &reason);
    Forget(id);
    return;
  }
  if (g_strcmp0(signal, "ActionInvoked") != 0) return;

  guint32 id = 0;
  const gchar* action = nullptr;
  g_variant_get(parameters, "(u&s)", &id, &action);
  auto found = state->taps.find(id);
  if (found == state->taps.end()) return;
  const Tap tap = found->second;

  if (state->window != nullptr) gtk_window_present(state->window);
  if (state->channel == nullptr) return;
  g_autoptr(FlValue) map = fl_value_new_map();
  fl_value_set_string_take(map, "serverTag",
                           fl_value_new_string(tap.server_tag.c_str()));
  fl_value_set_string_take(map, "channelId",
                           fl_value_new_string(tap.channel_id.c_str()));
  fl_value_set_string_take(map, "messageId",
                           fl_value_new_string(tap.message_id.c_str()));
  fl_method_channel_invoke_method(state->channel, "tap", map, nullptr, nullptr,
                                  nullptr);
}

void OnCall(FlMethodChannel* channel, FlMethodCall* call, gpointer data) {
  const gchar* method = fl_method_call_get_name(call);
  FlValue* arguments = fl_method_call_get_args(call);

  if (g_strcmp0(method, "requestPermission") == 0) {
    g_autoptr(FlValue) granted = fl_value_new_bool(state->bus != nullptr);
    fl_method_call_respond_success(call, granted, nullptr);
    return;
  }
  if (g_strcmp0(method, "show") == 0) {
    Show(arguments);
  } else if (g_strcmp0(method, "cancelChannel") == 0) {
    auto found = state->by_thread.find(Thread(StringAt(arguments, "serverTag"),
                                              StringAt(arguments, "channelId")));
    if (found != state->by_thread.end()) Close(found->second);
  } else if (g_strcmp0(method, "cancelServer") == 0) {
    const std::string prefix = StringAt(arguments, "serverTag") + "/";
    std::map<std::string, guint32> threads = state->by_thread;
    for (const auto& thread : threads) {
      if (thread.first.compare(0, prefix.size(), prefix) == 0) {
        Close(thread.second);
      }
    }
  } else if (g_strcmp0(method, "takeLaunchTap") != 0 &&
             g_strcmp0(method, "pushToken") != 0 &&
             g_strcmp0(method, "setPushKey") != 0 &&
             g_strcmp0(method, "removePushKey") != 0) {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  // Nothing launches the app from a notification here, and nothing pushes
  // to a desktop: those answer null, like everything that has no answer.
  fl_method_call_respond_success(call, nullptr, nullptr);
}

}  // namespace

void raindrop_notifications_attach(FlBinaryMessenger* messenger,
                                   GtkWindow* window) {
  if (state == nullptr) state = new Notifications();
  state->window = window;

  g_autoptr(GError) error = nullptr;
  state->bus = g_bus_get_sync(G_BUS_TYPE_SESSION, nullptr, &error);
  if (state->bus != nullptr) {
    g_dbus_connection_signal_subscribe(state->bus, kService, kInterface,
                                       nullptr, kPath, nullptr,
                                       G_DBUS_SIGNAL_FLAGS_NONE, OnSignal,
                                       nullptr, nullptr);
  } else {
    g_warning("No session bus, so no notifications: %s",
              error != nullptr ? error->message : "unknown");
  }

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  state->channel = fl_method_channel_new(messenger, "raindrop/notifications",
                                         FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(state->channel, OnCall, nullptr,
                                            nullptr);
}
