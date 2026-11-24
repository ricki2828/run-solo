import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// `overlay_state.json`: the one file that holds the cache and the outbox.
///
/// Written atomically (a tmp file in the same directory, then a rename) and
/// carrying a schema `v`. A missing, damaged or newer file reads as empty.
/// Writes are serialised, so two quick edits never interleave.
class OverlayStateFile {
  OverlayStateFile(this.dir);

  static const int schema = 1;
  static const String fileName = 'overlay_state.json';

  final Directory dir;
  Future<void> _tail = Future.value();

  File get file => File('${dir.path}/$fileName');

  /// The stored document, or an empty map.
  Future<Map<String, Object?>> read() async {
    try {
      if (!await file.exists()) return {};
      final j = jsonDecode(await file.readAsString());
      if (j is! Map<String, Object?>) return {};
      final v = j['v'];
      if (v is! int || v > schema) return {};
      return j;
    } catch (_) {
      return {};
    }
  }

  /// Replaces the document. Completes when it is on disk.
  Future<void> write(Map<String, Object?> doc) {
    final out = <String, Object?>{...doc, 'v': schema};
    final next = _tail.then((_) => _writeNow(out));
    // A failed write must not poison the next one.
    _tail = next.catchError((_) {});
    return next;
  }

  int _seq = 0;

  Future<void> _writeNow(Map<String, Object?> doc) async {
    await dir.create(recursive: true);
    final tmp = File('${file.path}.${_seq++}.tmp');
    await tmp.writeAsString(jsonEncode(doc), flush: true);
    await tmp.rename(file.path);
  }

  Future<void> delete() {
    final next = _tail.then((_) async {
      if (await file.exists()) await file.delete();
    });
    _tail = next.catchError((_) {});
    return next;
  }
}
