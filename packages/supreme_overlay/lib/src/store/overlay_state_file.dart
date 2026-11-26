import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// `overlay_state.json`: the one file that holds the cache and the outbox.
///
/// Written atomically (a tmp file in the same directory, then a rename) and
/// carrying a schema `v`. A missing, damaged or newer file reads as empty.
/// Writes are serialised, so two quick edits never interleave.
/// Where the overlay's one document lives. The file is the real one; tests
/// use [MemoryOverlayStateStore].
abstract class OverlayStateStore {
  /// The stored document, or an empty map.
  Future<Map<String, Object?>> read();

  /// Replaces the document. Completes when it is stored.
  Future<void> write(Map<String, Object?> doc);

  Future<void> delete();
}

/// Keeps the document in memory (tests; no file IO, so no zone surprises).
class MemoryOverlayStateStore implements OverlayStateStore {
  Map<String, Object?>? doc;
  int writes = 0;

  @override
  Future<Map<String, Object?>> read() async => doc == null ? {} : {...doc!};

  @override
  Future<void> write(Map<String, Object?> doc) async {
    // Through JSON, as the file would: nothing but plain data survives.
    this.doc = jsonDecode(
      jsonEncode({...doc, 'v': OverlayStateFile.schema}),
    ) as Map<String, Object?>;
    writes++;
  }

  @override
  Future<void> delete() async => doc = null;
}

class OverlayStateFile implements OverlayStateStore {
  OverlayStateFile(this.dir);

  static const int schema = 1;
  static const String fileName = 'overlay_state.json';

  final Directory dir;
  // Not created up front: a future made in one zone (a fake-async test zone)
  // would run its callbacks there.
  Future<void>? _tail;

  File get file => File('${dir.path}/$fileName');

  @override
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

  @override
  Future<void> write(Map<String, Object?> doc) {
    final out = <String, Object?>{...doc, 'v': schema};
    final prev = _tail;
    final next = prev == null
        ? _writeNow(out)
        : prev.then((_) => _writeNow(out));
    // A failed write must not poison the next one.
    _tail = next.catchError((_) {});
    return next;
  }

  int _seq = 0;

  Future<void> _writeNow(Map<String, Object?> doc) async {
    await dir.create(recursive: true);
    final tmp = File('${file.path}.${_seq++}.tmp');
    try {
      await tmp.writeAsString(jsonEncode(doc), flush: true);
      await tmp.rename(file.path);
    } catch (_) {
      try {
        if (await tmp.exists()) await tmp.delete();
      } catch (_) {}
      rethrow;
    }
  }

  @override
  Future<void> delete() {
    Future<void> run() async {
      if (await file.exists()) await file.delete();
    }

    final prev = _tail;
    final next = prev == null ? run() : prev.then((_) => run());
    _tail = next.catchError((_) {});
    return next;
  }
}
