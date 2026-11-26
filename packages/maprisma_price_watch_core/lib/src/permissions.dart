/// Private state on disk: the state folder 0700 and the database 0600, owned by this user, never
/// through a symbolic link. Checked and enforced on every open, not only when they are made
/// (a restored backup may come back 0644).
library;

import 'dart:convert';
import 'dart:ffi';

import 'package:maprisma_core_kit/files.dart' show fileIdentity, fileOwnerUid;

final _libc = DynamicLibrary.open('libc.so.6');
final _chmod = _libc.lookupFunction<Int32 Function(Pointer<Uint8>, Uint32), int Function(Pointer<Uint8>, int)>('chmod');
final _open = _libc.lookupFunction<Int32 Function(Pointer<Uint8>, Int32, Int32), int Function(Pointer<Uint8>, int, int)>('open');
final _close = _libc.lookupFunction<Int32 Function(Int32), int Function(int)>('close');
final _mkdir = _libc.lookupFunction<Int32 Function(Pointer<Uint8>, Uint32), int Function(Pointer<Uint8>, int)>('mkdir');
final _malloc = _libc.lookupFunction<Pointer<Void> Function(IntPtr), Pointer<Void> Function(int)>('malloc');
final _free = _libc.lookupFunction<Void Function(Pointer<Void>), void Function(Pointer<Void>)>('free');

const _sIfmt = 0xf000, _sIfdir = 0x4000, _sIfreg = 0x8000;
const _oWronly = 1, _oCreat = 0x40, _oExcl = 0x80, _oNofollow = 0x20000, _oCloexec = 0x80000;

/// Why a private path can't be used: not_private (someone else's, a link or another kind of file)
/// or chmod_failed.
final class PrivacyError implements Exception {
  PrivacyError(this.code, this.path);
  final String code, path;
  @override
  String toString() => 'PrivacyError($code: $path)';
}

T _withName<T>(String path, T Function(Pointer<Uint8>) body) {
  final bytes = utf8.encode(path);
  final p = _malloc(bytes.length + 1).cast<Uint8>();
  if (p.address == 0) throw StateError('out of memory');
  try {
    p.asTypedList(bytes.length + 1)
      ..setAll(0, bytes)
      ..[bytes.length] = 0;
    return body(p);
  } finally {
    _free(p.cast());
  }
}

/// [path] as a folder of ours with [mode] (made with it when missing; parents as usual).
void ensurePrivateDir(String path, {int mode = 448 /* 0700 */}) {
  var id = fileIdentity(path);
  if (id == null) {
    _withName(path, (p) => _mkdir(p, mode));
    id = fileIdentity(path);
    if (id == null) throw PrivacyError('not_private', path);
  }
  _ensure(path, id, _sIfdir, mode);
}

/// [path] as a regular file of ours with [mode]; created empty with that mode when missing
/// (never through a link: O_NOFOLLOW | O_EXCL).
void ensurePrivateFile(String path, {int mode = 384 /* 0600 */}) {
  var id = fileIdentity(path);
  if (id == null) {
    final fd = _withName(path, (p) => _open(p, _oWronly | _oCreat | _oExcl | _oNofollow | _oCloexec, mode));
    if (fd >= 0) _close(fd);
    id = fileIdentity(path);
    if (id == null) throw PrivacyError('not_private', path);
  }
  _ensure(path, id, _sIfreg, mode);
}

void _ensure(String path, ({int uid, int links, int mode, int inode, int device, int size}) id, int type, int mode) {
  if (id.uid != fileOwnerUid || (id.mode & _sIfmt) != type) throw PrivacyError('not_private', path);
  if ((id.mode & 0xfff) == mode) return;
  if (_withName(path, (p) => _chmod(p, mode)) != 0) throw PrivacyError('chmod_failed', path);
  final again = fileIdentity(path);
  if (again == null || (again.mode & 0xfff) != mode || again.inode != id.inode || again.device != id.device) {
    throw PrivacyError('chmod_failed', path);
  }
}
