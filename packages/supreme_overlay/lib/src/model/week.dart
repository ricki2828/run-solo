import 'package:meta/meta.dart';

import '../util/days.dart';

enum SlotKind {
  run,
  gym,
  raceSim('race_sim'),
  fixed,
  rest,

  /// A kind a newer server added. Drawn neutral.
  other;

  const SlotKind([this._wire]);
  final String? _wire;
  String get wire => _wire ?? name;

  static SlotKind fromWire(Object? s) {
    for (final k in SlotKind.values) {
      if (k != other && k.wire == s) return k;
    }
    return other;
  }
}

enum SlotState {
  planned,
  done,
  moved,
  skipped;

  static SlotState fromWire(Object? s) {
    for (final v in SlotState.values) {
      if (v.name == s) return v;
    }
    return planned;
  }
}

@immutable
class WeekSlot {
  const WeekSlot({
    required this.slotId,
    required this.date,
    required this.kind,
    required this.title,
    required this.size,
    required this.state,
    this.source,
  });

  final String slotId;
  final DateTime date;
  final SlotKind kind;
  final String title;
  final String size;
  final SlotState state;
  final String? source;

  static WeekSlot? fromJson(Object? j) {
    if (j is! Map) return null;
    final id = j['slot_id'];
    final date = parseDay(j['date']);
    if (id is! String || date == null) return null;
    final title = j['title'], size = j['size'], src = j['source'];
    return WeekSlot(
      slotId: id,
      date: date,
      kind: SlotKind.fromWire(j['kind']),
      title: title is String ? title : '',
      size: size is String ? size : '',
      state: SlotState.fromWire(j['state']),
      source: src is String ? src : null,
    );
  }
}

@immutable
class WeekPlan {
  const WeekPlan({
    required this.monday,
    required this.source,
    required this.slots,
  });

  final DateTime monday;

  /// `app_plan` or `default`.
  final String source;
  final List<WeekSlot> slots;

  List<WeekSlot> slotsOn(DateTime day) => [
    for (final s in slots)
      if (s.date == dateOnly(day)) s,
  ];

  static WeekPlan? fromJson(Object? j) {
    if (j is! Map) return null;
    final monday = parseDay(j['monday']);
    if (monday == null) return null;
    final raw = j['slots'];
    final src = j['source'];
    return WeekPlan(
      monday: monday,
      source: src is String ? src : 'default',
      slots: [
        if (raw is List)
          for (final s in raw) ?WeekSlot.fromJson(s),
      ],
    );
  }
}
