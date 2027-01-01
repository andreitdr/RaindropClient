# Outside the window

Somebody in a call who is in another app, or has closed the window, should still see the call, know whether they are heard,
and be able to hang up from there.

| System | The call | With the window closed |
|---|---|---|
| macOS 27.3 or later | A Live Activity, else as below | Goes on, in the menu bar |
| macOS before that | An island around the notch, or a pill in the menu bar | The same |
| iOS | A Live Activity | — |
| Android | A call's notification | — |
| Windows, Linux | The icon in the notification area or tray | Goes on, where there is a tray |

[`outside.rs`](../crates/raindrop_app/src/voice/outside.rs) says what there is to show: the channel and the server, since
when, whether the person is heard, how many are there, whether something is shared. While the app is locked it only says
"In a voice call". The systems count the time by themselves, so nothing is sent while nothing changes. The buttons press
the same tools as those in the window.

Two settings are each device's own ([settings](settings.md#background)): going on without the window, on a computer, and
showing calls outside the app, where the system has a place for them.

## On a Mac

[`MacShell`](../apps/apple/Raindrop/Outside/MacShell.swift) keeps the app going. Closing the window puts it away, and the
Dock, the menu bar or a notification brings it back. The menu has *Open Raindrop*, the call with *Mute*, *Deafen* and
*Leave Call*, *Settings…* and *Quit Raindrop*. Quitting leaves the call first. While it is in a call or without its window,
the app asks the system not to slow it down.

The app finds out by itself which Mac it is on. A call shows in the first of these that there is:

1. **A Live Activity** ([`CallActivity`](../apps/apple/Raindrop/Outside/CallActivity.swift)), which macOS 27.3 puts into
   the Dynamic Island, or into a pill in the menu bar of a Mac without a notch. Building it takes Xcode 27.3.
2. **An island around the notch** ([`NotchIsland`](../apps/apple/Raindrop/Outside/NotchIsland.swift)): the microphone on one
   side and the time on the other. Under the pointer it grows and shows the rest, with the buttons. It never takes the
   keyboard. What is beside the notch in the menu bar cannot be clicked while it is there.
3. **A pill in the menu bar**: the microphone and the time in the place of the icon. A MacBook with another screen has both,
   as the island is only on its own.

When the person sends a Live Activity away, it stays away for that call, and the next in the list takes over.

**The same happens when macOS takes a Live Activity but draws nothing.** It calls one active even if it does not know the
extension, and the call would then be seen nowhere. So the extension says when it draws
([`CallActivityDrawing`](../apps/apple/LiveActivity/CallActivityDrawing.swift)), and after four seconds without that the app
shows the call itself. This is seen on a Mac that remembers copies of the app in folders that are gone
([how to mend it](building.md#macos-and-ios)).

## On an iPhone or iPad

The same Live Activity, drawn by an extension
([`RaindropLiveActivity`](../apps/apple/RaindropLiveActivity)): on the Lock Screen, and in the Dynamic Island where there is
one. A tap opens the call. Its buttons run in the app, whichever process drew them.

- The system starts one only for an app in front, and ends it after eight hours.
- It may hold back changes while the app is in the background. The time goes on regardless.
- What a killed app left behind is ended at the next start.
- Swiping the app away ends the call.

What keeps the call going is the `audio` background mode, not this.

## On Android

[`CallService`](../apps/android/app/src/main/kotlin/com/raindrop/client/calls/CallService.kt) keeps the call going while the
app is not on the screen, which takes a notification. It is a call's: with the time, *Hang Up* and *Mute*, and *Stop
sharing* while the screen is shared. Android 12 draws it as a chip in the status bar, and Android 16 as a Live Update,
unless the person turned that off for the app. Phone makers may show those in islands of their own.

With *Show calls in the status bar* off it is a plain notification, but it does not go away: the system wants one. Swiping
the app away ends the call.

## On Windows and Linux

[`tray.rs`](../apps/desktop/src/tray.rs) has the icon, with the same menu as a Mac's. Windows shows the call in its hint, and
Linux with its time.

**Without a tray**, as on GNOME without its extension, there is no way back to a hidden window. So closing it during a call
only makes it small, and otherwise quits.

**One Raindrop at a time** on Windows ([`instance.rs`](../crates/raindrop_system/src/instance.rs)): starting it again brings
the window back. Two would share one identity and the same encrypted stores.
