#ifndef RUNNER_NOTIFICATIONS_H_
#define RUNNER_NOTIFICATIONS_H_

#include <flutter_linux/flutter_linux.h>

// Message notifications on Linux, over `raindrop/notifications` (see
// lib/core/notifications/notification_host.dart): the freedesktop
// notification service (org.freedesktop.Notifications) on the session bus,
// which every desktop with notifications provides.
//
// From Dart: `requestPermission` (always granted: the desktop has no such
// question), `show`, `cancelChannel`, `cancelServer`, `takeLaunchTap`. Back
// to Dart: `tap`, when the person clicks one, after the window is brought
// forward.
//
// One notification per channel: a new message replaces the channel's last
// one (`replaces_id`), so a busy channel does not stack up the screen.
void raindrop_notifications_attach(FlBinaryMessenger* messenger,
                                   GtkWindow* window);

#endif  // RUNNER_NOTIFICATIONS_H_
