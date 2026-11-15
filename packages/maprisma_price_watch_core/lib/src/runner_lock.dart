/// One checking run at a time across processes (the window, the CLI, step 2's timer):
/// `flock(LOCK_EX | LOCK_NB)` on `~/.local/state/maprisma-price-watch/runner.lock`. The kernel
/// drops the lock when the process ends, so a crash never leaves it stuck.
///
/// The holder writes its pid into the file (emptied again on release), so the bar icon can tell
/// "a run is going on" without taking the lock itself: [RunnerLock.holder] reads that pid and
/// checks the opened file's flock in /proc/<pid>/fdinfo (a stale pid counts as nobody).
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
final _ftruncate = _libc.lookupFunction<Int32 Function(Int32, Int64), int Function(int, int)>('ftruncate');
final _pwrite = _libc.lookupFunction<IntPtr Function(Int32, Pointer<Uint8>, IntPtr, Int64), int Function(int, Pointer<Uint8>, int, int)>('pwrite');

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
    final name = _malloc(bytes.length + 32).cast<Uint8>();
    if (name.address == 0) throw StateError('out of memory');
    // the buffer also carries the pid written below (32 bytes more than the path)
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
      final mine = utf8.encode('$pid\n');
      name.asTypedList(mine.length).setAll(0, mine);
      _ftruncate(fd, 0);
      _pwrite(fd, name, mine.length, 0);
      return RunnerLock._(fd, path);
    } finally {
      _free(name.cast());
    }
  }

  bool get held => _fd >= 0;

  void release() {
    if (_fd < 0) return;
    _ftruncate(_fd, 0);
    _close(_fd);
    _fd = -1;
  }

  /// The pid of the process holding the lock at [path], without touching the lock (null:
  /// nobody). [procLocks]: synthetic /proc/locks text for the parser tests.
  static int? holder(String path, {String? procLocks}) {
    final int? who;
    try {
      who = int.tryParse(File(path).readAsStringSync().trim());
    } on FileSystemException {
      return null;
    }
    if (who == null) return null;
    if (procLocks != null) return flockHeldBy(procLocks, who) ? who : null;
    // /proc/locks reports btrfs subvolume device numbers differently from stat(2).
    // The holder's fdinfo identifies both the flock and the actual opened file.
    try {
      final target = File(path).resolveSymbolicLinksSync();
      for (final fd in Directory('/proc/$who/fd').listSync(followLinks: false)) {
        try {
          if (File(fd.path).resolveSymbolicLinksSync() != target) continue;
          final number = fd.uri.pathSegments.last;
          final info = File('/proc/$who/fdinfo/$number').readAsStringSync();
          if (RegExp('FLOCK\\s+ADVISORY\\s+WRITE\\s+$who\\b').hasMatch(info)) return who;
        } on FileSystemException {
          // A short-lived descriptor may disappear while the directory is read.
        }
      }
    } on FileSystemException {
      return null;
    }
    return null;
  }
}

/// Whether /proc/locks lists an exclusive flock of [pid] ("1: FLOCK  ADVISORY  WRITE 1234 …").
bool flockHeldBy(String procLocks, int pid) {
  for (final line in procLocks.split('\n')) {
    final f = line.trim().split(RegExp(r'\s+'));
    // "1:" "FLOCK" "ADVISORY" "WRITE" "<pid>" "<dev:inode>" …; blocked waiters start with "->"
    if (f.length >= 6 && f[0] != '->' && f[1] == 'FLOCK' && f[3] == 'WRITE' && f[4] == '$pid') return true;
  }
  return false;
}
