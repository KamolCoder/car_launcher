import 'package:flutter/material.dart';

import '../../core/platform/native_bridge.dart';
import '../../core/theme.dart';

enum CarAlert { normal, warning, critical }

/// Overall car state from live OBD values; drives the accent / glow color.
/// Coolant: >= 105 °C critical, >= 101 °C warning.
/// Voltage out of range or Check Engine on -> warning (see [voltageBad]).
CarAlert carAlert(ObdState obd) {
  if (!obd.connected) return CarAlert.normal;
  final v = obd.values;
  final coolant = v['coolant'];

  if (coolant != null && coolant >= 105) return CarAlert.critical;
  if (coolant != null && coolant >= 101) return CarAlert.warning;
  if (voltageBad(v)) return CarAlert.warning;
  if ((v['monitor'] ?? 0) >= 128) return CarAlert.warning; // MIL on
  if (obd.dtc.stored?.isNotEmpty ?? false) return CarAlert.warning;
  return CarAlert.normal;
}

/// Running engine (rpm > 400): < 13.0 V = alternator not charging. Off: < 12.0 V = weak battery.
/// > 15.0 V = overcharge.
bool voltageBad(Map<String, double> v) {
  final voltage = v['voltage'];
  if (voltage == null) return false;
  final running = (v['rpm'] ?? 0) > 400;
  return voltage > 15.0 || (running ? voltage < 13.0 : voltage < 12.0);
}

Color alertColor(CarAlert alert) => switch (alert) {
      CarAlert.normal => AppColors.accent,
      CarAlert.warning => AppColors.warning,
      CarAlert.critical => AppColors.error,
    };
