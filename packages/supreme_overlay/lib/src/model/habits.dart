import 'package:meta/meta.dart';

/// The three daily rows (contract v1).
enum HabitRow {
  food('food', ['yes', 'no']),
  sleep('sleep', ['yes', 'no']),
  alcohol('alcohol', ['none', 'few', 'lot']);

  const HabitRow(this.wire, this.accepted);

  /// The name on the wire.
  final String wire;

  /// The values the server accepts for this row.
  final List<String> accepted;

  bool accepts(String? value) => value == null || accepted.contains(value);

  static HabitRow? fromWire(Object? s) {
    for (final r in HabitRow.values) {
      if (r.wire == s) return r;
    }
    return null;
  }
}

/// One stored answer. [value] null means unanswered: a `cleared` row, a null,
/// or a value that does not belong to the row all read as unknown.
@immutable
class HabitEntry {
  const HabitEntry({
    required this.day,
    required this.row,
    required this.value,
    this.editedAt,
    this.source,
  });

  /// `YYYY-MM-DD`, the day the food and drink belong to.
  final String day;
  final HabitRow row;
  final String? value;
  final DateTime? editedAt;
  final String? source;

  /// Null when the map is not a usable entry (unknown row, no day).
  static HabitEntry? fromJson(Object? j) {
    if (j is! Map) return null;
    final day = j['day'];
    final row = HabitRow.fromWire(j['row']);
    if (day is! String || row == null) return null;
    final raw = j['value'];
    final value = raw is String && row.accepted.contains(raw) ? raw : null;
    final at = j['edited_at'];
    final src = j['source'];
    return HabitEntry(
      day: day,
      row: row,
      value: value,
      editedAt: at is String ? DateTime.tryParse(at) : null,
      source: src is String ? src : null,
    );
  }
}

/// A queued local edit, keyed by (day, row).
@immutable
class HabitEdit {
  const HabitEdit({
    required this.opId,
    required this.day,
    required this.row,
    required this.value,
    required this.editedAt,
  });

  /// A uuid4.
  final String opId;
  final String day;
  final HabitRow row;

  /// Null clears the row.
  final String? value;
  final DateTime editedAt;

  String get key => '$day|${row.wire}';

  Map<String, Object?> toWire() => {
    'op_id': opId,
    'day': day,
    'row': row.wire,
    'value': value,
    'edited_at': editedAt.toUtc().toIso8601String(),
  };

  Map<String, Object?> toJson() => toWire();

  static HabitEdit? fromJson(Object? j) {
    if (j is! Map) return null;
    final op = j['op_id'], day = j['day'];
    final row = HabitRow.fromWire(j['row']);
    final at = j['edited_at'] is String
        ? DateTime.tryParse(j['edited_at'] as String)
        : null;
    final value = j['value'];
    if (op is! String || day is! String || row == null || at == null) {
      return null;
    }
    if (value != null && (value is! String || !row.accepts(value))) return null;
    return HabitEdit(
      opId: op,
      day: day,
      row: row,
      value: value as String?,
      editedAt: at,
    );
  }
}
