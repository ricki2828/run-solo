/// Health Supreme session strain, contract v1 (`session_strain_v1.json`).
library;

import 'package:flutter/services.dart';

const int kSessionStrainVersion = 1;

/// One validated `session_strain` payload.
class SessionStrain {
  const SessionStrain({
    required this.app,
    required this.id,
    required this.startTs,
    required this.endTs,
    required this.strain,
    required this.covered,
    required this.avgHr,
    required this.isFinal,
    required this.scoredAt,
    required this.sentAt,
  });
  final String app;
  final String id;
  final int startTs;
  final int endTs;
  final double strain;
  final double covered;
  final int? avgHr;
  final bool isFinal;
  final int scoredAt;
  final int sentAt;
}

/// Null when [extras] satisfy the contract, else a short reason.
String? validateSessionStrainExtras(
  Map<String, Object?> extras, {
  required DateTime now,
}) => 'stub';

/// The payload as Run's own, or null: contract-valid AND for [app].
SessionStrain? decodeSessionStrain(
  Map<String, Object?> extras, {
  required DateTime now,
  String app = 'run',
}) => null;

/// One queued record from native: its sequence number and the JSON text.
class SessionStrainEntry {
  const SessionStrainEntry(this.seq, this.json);
  final int seq;
  final String json;
}

abstract class SessionStrainTransport {
  Future<List<SessionStrainEntry>> peek();
  Future<void> ack(int seq);
  void onPoke(void Function()? handler);
}

class ChannelSessionStrainTransport implements SessionStrainTransport {
  ChannelSessionStrainTransport();
  static const MethodChannel channel = MethodChannel(
    'app.runsupreme/session_strain',
  );

  @override
  Future<List<SessionStrainEntry>> peek() async => const [];

  @override
  Future<void> ack(int seq) async {}

  @override
  void onPoke(void Function()? handler) {}
}
