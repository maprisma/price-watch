/// One checking run at a time across processes (the window, the CLI, step 2's timer):
/// `flock(LOCK_EX | LOCK_NB)` on `~/.local/state/maprisma-price-watch/runner.lock`. The kernel
/// drops the lock when the process ends, so a crash never leaves it stuck.
library;

import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

final _libc = DynamicLibrary.open('libc.so.6');
final _open = _libc.lookupFunction<Int32 Function(Pointer<Uint8>, Int32, Int32), int Function(Pointer<Uint8>, int, int)>('open');
final _flock = _libc.lookupFunction<Int32 Function(Int32, Int32), int Function(int, int)>('flock');
final _close = _libc.lookupFunction<Int32 Function(Int32), int Function(int)>('close');
final _malloc = _libc.lookupFunction<Pointer<Void> Function(IntPtr), Pointer<Void> Function(int)>('malloc');
final _free = _libc.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('free');

const _oRdwr = 2, _oCreat = 0x40, _oNofollow = 0x20000, _oCloexec = 0x80000;
const _lockEx = 2, _lockNb = 4;

final class RunnerLock {
  RunnerLock._(this._fd, this.path);
  int _fd;
  final String path;

  /// The lock, or null when another run holds it.
  static RunnerLock? tryAcquire(String path) {
    final dir = Directory(File(path).parent.path);
    if (!dir.existsSync()) dir.createSync(recursive: true);
    final bytes = utf8.encode(path);
    final name = _malloc(bytes.length + 1).cast<Uint8>();
    if (name.address == 0) throw StateError('out of memory');
    try {
      name.asTypedList(bytes.length + 1)
        ..setAll(0, bytes)
        ..[bytes.length] = 0;
      final fd = _open(name, _oRdwr | _oCreat | _oNofollow | _oCloexec, 384); // 0600
      if (fd < 0) throw FileSystemException('cannot open the runner lock', path);
      if (_flock(fd, _lockEx | _lockNb) != 0) {
        _close(fd);
        return null;
      }
      return RunnerLock._(fd, path);
    } finally {
      _free(name.cast());
    }
  }

  bool get held => _fd >= 0;

  void release() {
    if (_fd < 0) return;
    _close(_fd);
    _fd = -1;
  }
}
