import '../model/overlay_snapshot.dart';

/// The last good `GET /v1/overlay`, with when it was fetched. The raw reply
/// is kept (not the parsed model) so a newer app reads fields this one skips.
class OverlayCache {
  OverlayCache({this.raw, this.fetchedAt, this.offSince});

  Map<String, Object?>? raw;
  DateTime? fetchedAt;

  /// When the server first said 404 (overlay off for this runner). Null while
  /// it is on.
  DateTime? offSince;

  OverlaySnapshot? get snapshot => OverlaySnapshot.parse(raw);

  void store(Map<String, Object?> reply, DateTime now) {
    raw = reply;
    fetchedAt = now;
    offSince = null;
  }

  /// A 404: hide everything. The reply stays so the edits can be kept.
  void markOff(DateTime now) => offSince ??= now;

  bool get isOff => offSince != null;

  void clear() {
    raw = null;
    fetchedAt = null;
    offSince = null;
  }

  Map<String, Object?> toJson() => {
    if (raw != null) 'snapshot': raw,
    if (fetchedAt != null) 'fetched_at': fetchedAt!.toUtc().toIso8601String(),
    if (offSince != null) 'off_since': offSince!.toUtc().toIso8601String(),
  };

  static OverlayCache fromJson(Map<String, Object?> doc) {
    final cache = doc['cache'];
    if (cache is! Map) return OverlayCache();
    DateTime? at(Object? s) => s is String ? DateTime.tryParse(s) : null;
    final snap = cache['snapshot'];
    return OverlayCache(
      raw: snap is Map ? Map<String, Object?>.from(snap) : null,
      fetchedAt: at(cache['fetched_at']),
      offSince: at(cache['off_since']),
    );
  }
}
