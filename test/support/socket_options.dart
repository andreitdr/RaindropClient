// Socket options Dart has no names for, so that a test meets the same socket on
// every system: their numbers are the system's own.
import 'dart:io';
import 'dart:typed_data';

final _isLinux = Platform.isLinux || Platform.isAndroid;

/// Keeps [socket]'s receive buffer small. Linux grows one by itself, to 32 MB
/// at most, but leaves one that was set as it is.
void keepReceiveBufferSmall(Socket socket) => socket.setRawOption(
  RawSocketOption.fromInt(
    RawSocketOption.levelSocket,
    _isLinux ? 8 : 0x1002, // SO_RCVBUF
    64 << 10,
  ),
);

/// Closes [socket] with a reset. Linux does so by itself when something that
/// arrived was not read; macOS does not.
void reset(Socket socket) {
  socket
    ..setRawOption(
      RawSocketOption(
        RawSocketOption.levelSocket,
        _isLinux ? 13 : 0x80, // SO_LINGER
        Uint8List(8)..[0] = 1, // On, and not a moment.
      ),
    )
    ..destroy();
}
