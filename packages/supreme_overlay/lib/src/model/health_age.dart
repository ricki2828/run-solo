import 'package:meta/meta.dart';

enum FactorStatus {
  ok,
  estimated,
  missing;

  static FactorStatus fromWire(Object? s) {
    for (final v in FactorStatus.values) {
      if (v.name == s) return v;
    }
    return missing;
  }
}

@immutable
class HealthFactor {
  const HealthFactor({
    required this.key,
    required this.years,
    required this.status,
  });
  final String key;
  final double years;
  final FactorStatus status;

  static HealthFactor? fromJson(Object? j) {
    if (j is! Map) return null;
    final key = j['key'], years = j['years'];
    if (key is! String) return null;
    return HealthFactor(
      key: key,
      years: years is num ? years.toDouble() : 0,
      status: FactorStatus.fromWire(j['status']),
    );
  }
}

@immutable
class HealthAge {
  const HealthAge({
    required this.value,
    required this.chronoAge,
    required this.offsetY,
    required this.bandY,
    required this.changeVs28d,
    required this.trend,
    required this.computedOn,
    required this.label,
    required this.factors,
  });

  /// Null when the server has no age or sex: then only [offsetY] is shown.
  final double? value;
  final int? chronoAge;

  /// Years against the person's age; negative is younger.
  final double? offsetY;
  final double bandY;

  /// Null until a snapshot 28 days back exists.
  final double? changeVs28d;
  final bool trend;
  final DateTime? computedOn;
  final String label;
  final List<HealthFactor> factors;

  /// There is something to show: a number or an offset.
  bool get hasNumber => value != null || offsetY != null;

  static HealthAge? fromJson(Object? j) {
    if (j is! Map) return null;
    double? num_(Object? o) => o is num ? o.toDouble() : null;
    final on = j['computed_on'];
    final label = j['label'];
    final age = j['chrono_age'];
    return HealthAge(
      value: num_(j['value']),
      chronoAge: age is num ? age.toInt() : null,
      offsetY: num_(j['offset_y']),
      bandY: num_(j['band_y']) ?? 3,
      changeVs28d: num_(j['change_28d']),
      trend: j['trend'] == true,
      computedOn: on is String ? DateTime.tryParse(on) : null,
      label: label is String ? label : '',
      factors: [
        if (j['factors'] is List)
          for (final f in j['factors'] as List) ?HealthFactor.fromJson(f),
      ],
    );
  }
}
