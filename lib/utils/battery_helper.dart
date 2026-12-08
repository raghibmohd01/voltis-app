import 'dart:math';

/// Battery calculation and stabilization helper for 48V Lead-Acid / Tubular setups.
///
/// Features a 3-Layer Hybrid Battery Monitor:
/// 1. OCV resting anchor during steady/idle loads (< 1000W).
/// 2. Anti-Spike Discharge Ceiling: Off-grid discharge strictly cannot exceed pre-load resting SOC.
/// 3. Post-Load Chemical Relaxation Buffer: Holds SOC during the 1-2 minute acid diffusion
///    recovery after heavy loads (e.g. 2.5kW geyser) stop, preventing false 30% "Very Low" alarms.
/// 4. Hard safety cutoff at 42.0V for true depletion protection.
class BatteryHelper {
  // Calibrated system loop resistance of the 48V bank + cables (0.055 Ohms)
  static const double defaultInternalResistance = 0.055;

  // Eastman Smart Max 5KVA/6KVA rated inverter AC capacity in Watts
  static const double inverterMaxPowerWatts = 5000.0;

  // Typical 48V 150Ah tubular bank usable capacity in Watt-hours
  static const double batteryBankCapacityWh = 7200.0;

  // 48V Lead-Acid / Tubular resting OCV curve points
  static final Map<double, double> ocvCurve = {
    42.0: 0.0,
    44.5: 10.0,
    45.8: 20.0,
    46.8: 30.0,
    47.6: 40.0,
    48.2: 50.0,
    48.7: 60.0,
    49.1: 70.0,
    49.6: 80.0,
    50.0: 90.0,
    50.4: 100.0,
    54.0: 100.0,
  };

  // State tracking for heavy load transients and post-load chemical relaxation
  static double _restingBaselineSoc = 80.0;
  static double _activeSoc = 80.0;
  static DateTime? _lastHeavyLoadTime;
  static DateTime? _lastUpdateTime;
  static DateTime? _lowRawSocTime;
  static bool _initialized = false;

  /// Resets state (useful for unit testing)
  static void resetState() {
    _initialized = false;
    _restingBaselineSoc = 80.0;
    _activeSoc = 80.0;
    _lastHeavyLoadTime = null;
    _lastUpdateTime = null;
    _lowRawSocTime = null;
  }

  /// Linear interpolation of SOC from voltage using resting OCV curve
  static double lookupSoc(double voltage) {
    if (voltage <= 42.0) return 0.0;
    if (voltage >= 50.4) return 100.0;

    final keys = ocvCurve.keys.toList()..sort();
    for (var n = 0; n < keys.length - 1; n++) {
      final a = keys[n];
      final b = keys[n + 1];
      if (voltage >= a && voltage <= b) {
        final f = (voltage - a) / (b - a);
        return ocvCurve[a]! + (ocvCurve[b]! - ocvCurve[a]!) * f;
      }
    }
    return 0.0;
  }

  /// Inverse lookup: maps an SOC percentage (0-100%) back to equivalent resting OCV
  static double lookupVoltage(double soc) {
    if (soc <= 0.0) return 42.0;
    if (soc >= 100.0) return 50.4;

    final entries = ocvCurve.entries.toList();
    for (int i = 0; i < entries.length - 1; i++) {
      final s1 = entries[i].value;
      final s2 = entries[i + 1].value;
      if (soc >= s1 && soc <= s2) {
        if (s2 == s1) return entries[i].key;
        final f = (soc - s1) / (s2 - s1);
        return entries[i].key + f * (entries[i + 1].key - entries[i].key);
      }
    }
    return 49.1;
  }

  /// Calculates State of Charge (SOC 0-100%) with transient suppression
  /// and chemical relaxation buffering.
  static double calculateSOC({
    required double batteryVoltage,
    double batteryCurrent = 0.0,
    double loadPercentage = 0.0,
    double pvPower = 0.0,
    double acInputVoltage = 0.0,
    bool compensateForLoad = true,
    double internalResistance = defaultInternalResistance,
    DateTime? nowOverride,
  }) {
    if (batteryVoltage <= 0) return 0.0;

    // Hard safety cutoff: true battery depletion overrides all buffers
    if (batteryVoltage <= 42.0) {
      _activeSoc = 0.0;
      _restingBaselineSoc = 0.0;
      _lastHeavyLoadTime = null;
      _lowRawSocTime = null;
      return 0.0;
    }

    final double loadWatts = (loadPercentage / 100.0) * inverterMaxPowerWatts;
    final bool isOnGrid = acInputVoltage > 50.0;
    final double netDischargeWatts = (!isOnGrid && loadWatts > pvPower) ? (loadWatts - pvPower) : 0.0;

    // Instantaneous Ohmic-compensated voltage (discharge adds IR sag; charging subtracts surface boost)
    final double effectiveVoltage = batteryVoltage > 30.0 ? batteryVoltage : 48.0;
    final double dischargeAmps = netDischargeWatts / effectiveVoltage;
    final double voltageSag = dischargeAmps * internalResistance;
    final double chargeSurfaceBoost = (dischargeAmps <= 0.0 && batteryCurrent > 0.5)
        ? min(batteryCurrent * 0.11, 2.0)
        : 0.0;
    final double compensatedV = max(42.0, batteryVoltage + voltageSag - chargeSurfaceBoost);
    final double rawSoc = lookupSoc(compensatedV);

    if (!compensateForLoad) {
      return lookupSoc(batteryVoltage);
    }

    final now = nowOverride ?? DateTime.now();

    if (!_initialized) {
      _initialized = true;
      _restingBaselineSoc = rawSoc;
      _activeSoc = rawSoc;
      _lastUpdateTime = now;
      _lowRawSocTime = null;
      return rawSoc;
    }

    final double dtSeconds = _lastUpdateTime != null
        ? (now.difference(_lastUpdateTime!).inMilliseconds / 1000.0).clamp(0.0, 60.0)
        : 2.5;
    _lastUpdateTime = now;

    // 1. Grid Active -> Normal OCV tracking
    if (isOnGrid) {
      _lastHeavyLoadTime = null;
      _lowRawSocTime = null;
      _restingBaselineSoc = rawSoc;
      _activeSoc = rawSoc;
      return rawSoc;
    }

    // 2. Active Heavy Load (>= 1000W: geyser, submersible pump, induction)
    if (netDischargeWatts >= 1000.0) {
      _lastHeavyLoadTime = now;

      // Coulomb energy drain tracking
      if (dtSeconds > 0) {
        final double drainedWh = (netDischargeWatts * dtSeconds) / 3600.0;
        final double deltaSoc = (drainedWh / batteryBankCapacityWh) * 100.0;
        _activeSoc = (_activeSoc - deltaSoc).clamp(0.0, 100.0);
      }

      // Anti-Spike Rule: Off-grid discharge can NEVER increase SOC above pre-load resting baseline!
      // This strictly prevents the 79% -> 94% spike
      _activeSoc = min(_activeSoc, _restingBaselineSoc);

      // Sustained depletion tracking: if compensated rawSoc stays below activeSoc > 20s,
      // converge downward toward rawSoc so Peukert/surface-charge sag cannot mask an empty bank
      if (rawSoc < (_activeSoc - 2.0)) {
        _lowRawSocTime ??= now;
        if (now.difference(_lowRawSocTime!).inSeconds > 20 && dtSeconds > 0) {
          final double alpha = (dtSeconds / 45.0).clamp(0.0, 1.0);
          _activeSoc = _activeSoc * (1.0 - alpha) + rawSoc * alpha;
        }
      } else {
        _lowRawSocTime = null;
      }

      // Emergency degradation floor: If battery voltage physically collapses near cutoff (<= 45.0V),
      // allow raw voltage to drag activeSoc down immediately so the user/controller sees depletion
      if (batteryVoltage <= 45.0) {
        _activeSoc = min(_activeSoc, rawSoc);
      }

      return _activeSoc;
    }

    // 3. Post-Load Chemical Relaxation Buffer (Heavy load just stopped!)
    // For 120 seconds after heavy load ends, lead-acid surface voltage is depressed (e.g. 46.34V),
    // and solar bulk charging cannot bounce SOC artificially upward instantaneously.
    if (_lastHeavyLoadTime != null) {
      _lowRawSocTime = null;
      final elapsed = now.difference(_lastHeavyLoadTime!).inSeconds;
      if (elapsed < 120) {
        final double progress = (elapsed / 120.0).clamp(0.0, 1.0);
        double targetSoc = rawSoc;
        if (pvPower > loadWatts && batteryVoltage < 54.0 && targetSoc > _activeSoc) {
          final double netChargeW = pvPower - loadWatts;
          final double maxGain = max(0.02, ((netChargeW * dtSeconds / 3600.0) / batteryBankCapacityWh) * 100.0 * 1.5);
          targetSoc = min(targetSoc, _activeSoc + maxGain);
        }
        final double blended = _activeSoc * (1.0 - progress) + targetSoc * progress;
        final double effectiveHold = (pvPower <= loadWatts) ? max(blended, rawSoc) : blended;
        final double result = (pvPower <= loadWatts) ? min(effectiveHold, _restingBaselineSoc) : effectiveHold;
        if (pvPower > loadWatts) {
          _activeSoc = result;
        }
        return result;
      } else {
        // Buffer window expired, normal resting tracking resumes
        _lastHeavyLoadTime = null;
      }
    }

    // 4. Normal Steady / Idle Load (< 1000W) or Off-Grid Solar Charging
    _lowRawSocTime = null;
    final bool isCharging = (pvPower > loadWatts && pvPower > 50.0) || (batteryCurrent > 0.5);
    if (isCharging) {
      // While actively charging, SOC must never drop if charging current spikes!
      if (rawSoc > _activeSoc) {
        if (batteryVoltage >= 54.0) {
          _activeSoc = rawSoc;
        } else {
          final double netChargeW = pvPower > loadWatts
              ? (pvPower - loadWatts)
              : (batteryCurrent * batteryVoltage);
          final double maxGain = dtSeconds > 0
              ? max(0.02, ((netChargeW * dtSeconds / 3600.0) / batteryBankCapacityWh) * 100.0 * 1.5)
              : 0.0;
          _activeSoc = min(rawSoc, _activeSoc + maxGain);
        }
      }
    } else {
      _activeSoc = rawSoc;
    }
    _restingBaselineSoc = _activeSoc;
    return _activeSoc;
  }

  /// Returns the estimated resting Open-Circuit Voltage (OCV) corresponding
  /// to the stabilized State of Charge.
  static double getCompensatedVoltage({
    required double batteryVoltage,
    double batteryCurrent = 0.0,
    required double loadPercentage,
    required double pvPower,
    double acInputVoltage = 0.0,
    double internalResistance = defaultInternalResistance,
    DateTime? nowOverride,
  }) {
    if (batteryVoltage <= 0) return 0.0;
    if (batteryVoltage <= 42.0) return batteryVoltage;

    final soc = calculateSOC(
      batteryVoltage: batteryVoltage,
      batteryCurrent: batteryCurrent,
      loadPercentage: loadPercentage,
      pvPower: pvPower,
      acInputVoltage: acInputVoltage,
      compensateForLoad: true,
      internalResistance: internalResistance,
      nowOverride: nowOverride,
    );

    return lookupVoltage(soc);
  }
}
