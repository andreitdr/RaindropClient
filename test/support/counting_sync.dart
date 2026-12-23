import 'package:raindrop_client/features/identity/controllers/device_sync.dart';

/// A device sync controller that is on no network and only counts how often it
/// was told to compare with the connected devices again.
class CountingSync extends DeviceSyncController {
  int compared = 0;

  @override
  DeviceSyncState build() => const DeviceSyncState();

  @override
  void compareAgain() => compared++;
}
