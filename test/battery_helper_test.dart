import 'package:flutter_test/flutter_test.dart';
import 'package:inverter_dashboard/utils/battery_helper.dart';

void main() {
  setUp(() {
    BatteryHelper.resetState();
  });

  group('BatteryHelper Tests', () {
    test('Resting full battery with no load yields ~100% SOC', () {
      final soc = BatteryHelper.calculateSOC(
        batteryVoltage: 50.4,
        loadPercentage: 0,
        pvPower: 0,
      );
      expect(soc, closeTo(100.0, 0.1));
    });

    test('Replicates and solves the exact 5-stage geyser test sequence', () {
      final baseTime = DateTime(2026, 11, 11, 22, 6, 0);

      // Screenshot 1: Before test (idle 7% load, 49.17V)
      final soc1 = BatteryHelper.calculateSOC(
        batteryVoltage: 49.17,
        loadPercentage: 7.0, // 350W
        pvPower: 0,
        nowOverride: baseTime,
      );
      expect(soc1, closeTo(79.0, 2.0), reason: 'Screenshot 1 should be ~79%');

      // Screenshot 2: Heavy load starts (48% load = 2400W, voltage drops to 47.36V)
      // Must NOT spike to 94%!
      final soc2 = BatteryHelper.calculateSOC(
        batteryVoltage: 47.36,
        loadPercentage: 48.0, // 2400W
        pvPower: 0,
        nowOverride: baseTime.add(const Duration(seconds: 5)),
      );
      expect(soc2, lessThanOrEqualTo(soc1), reason: 'Discharge must never spike above resting baseline');
      expect(soc2, closeTo(78.5, 1.5), reason: 'Screenshot 2 should remain ~78-79%');

      // Screenshot 3: Heavy load sustained (59% load = 2950W, voltage drops to 46.39V)
      // Sustained for 60 seconds
      final soc3 = BatteryHelper.calculateSOC(
        batteryVoltage: 46.39,
        loadPercentage: 59.0, // 2950W
        pvPower: 0,
        nowOverride: baseTime.add(const Duration(seconds: 60)),
      );
      expect(soc3, closeTo(78.0, 1.5), reason: 'Screenshot 3 should be ~78% after 1 minute of drain');

      // Screenshot 4: Load turned off! (Load drops to 7%, but voltage is still chemically sagging at 46.34V)
      // Must NOT crash to 30%!
      final soc4 = BatteryHelper.calculateSOC(
        batteryVoltage: 46.34,
        loadPercentage: 7.0, // 350W
        pvPower: 0,
        nowOverride: baseTime.add(const Duration(seconds: 65)),
      );
      expect(soc4, greaterThan(70.0), reason: 'Must NOT crash to 30% due to relaxation buffer');
      expect(soc4, closeTo(78.0, 1.5), reason: 'Screenshot 4 should hold steady at ~78%');

      // Screenshot 5: 60 seconds later, battery surface chemically recovers to 48.93V
      final soc5 = BatteryHelper.calculateSOC(
        batteryVoltage: 48.93,
        loadPercentage: 7.0, // 350W
        pvPower: 0,
        nowOverride: baseTime.add(const Duration(seconds: 125)),
      );
      expect(soc5, closeTo(74.0, 3.0), reason: 'Screenshot 5 should smoothly settle around 74-76%');
    });

    test('Stabilizes SOC under submersible pump load (1500W)', () {
      final baseTime = DateTime(2026, 11, 11, 22, 0, 0);

      // Baseline before pump
      final preSoc = BatteryHelper.calculateSOC(
        batteryVoltage: 49.6,
        loadPercentage: 7.0,
        pvPower: 0,
        nowOverride: baseTime,
      );

      // 1500W load (30% load) drops voltage to ~47.5V
      final pumpSoc = BatteryHelper.calculateSOC(
        batteryVoltage: 47.5,
        loadPercentage: 30.0,
        pvPower: 0,
        nowOverride: baseTime.add(const Duration(seconds: 10)),
      );

      expect(pumpSoc, closeTo(preSoc, 2.0));
      expect(pumpSoc, greaterThan(75.0));
    });

    test('Does not apply discharge compensation when Grid power is active', () {
      final compensated = BatteryHelper.getCompensatedVoltage(
        batteryVoltage: 48.0,
        loadPercentage: 40.0,
        pvPower: 0.0,
        acInputVoltage: 230.0,
      );
      expect(compensated, equals(48.0));
    });

    test('Hard cutoff at 42.0V immediately drops SOC to 0%', () {
      final soc = BatteryHelper.calculateSOC(
        batteryVoltage: 42.0,
        loadPercentage: 50.0,
        pvPower: 0,
      );
      expect(soc, equals(0.0));
    });

    test('Tracks sustained battery depletion when voltage drops to 44V under 1500W net drain', () {
      final baseTime = DateTime(2026, 12, 4, 10, 0, 0);

      // Battery initially resting/charging at 50.0V (90% SOC)
      final startSoc = BatteryHelper.calculateSOC(
        batteryVoltage: 50.0,
        loadPercentage: 6.0,
        pvPower: 1000.0,
        nowOverride: baseTime,
      );
      expect(startSoc, closeTo(90.0, 2.0));

      // Sustained 2400W load with 900W PV (1500W net drain) and battery falling to 44.0V
      double soc = startSoc;
      for (int sec = 5; sec <= 90; sec += 5) {
        soc = BatteryHelper.calculateSOC(
          batteryVoltage: 44.0,
          loadPercentage: 48.0, // 2400W
          pvPower: 900.0,       // 1500W net battery discharge
          nowOverride: baseTime.add(Duration(seconds: sec)),
        );
      }
      // Must reflect real ~21-25% depletion rather than staying falsely high at ~88%
      expect(soc, lessThan(30.0));
    });

    test('Compensates surface voltage during strong solar bulk charging', () {
      // Observed live: 50.49V while charging at 18.4A is bulk charging (~48%), not 100%
      final bulkSoc = BatteryHelper.calculateSOC(
        batteryVoltage: 50.49,
        batteryCurrent: 18.4,
        loadPercentage: 5.0,
        pvPower: 1287.0,
      );
      expect(bulkSoc, lessThan(60.0));

      // Truly full float/absorption at 55.26V with 4.7A taper stays 100%
      BatteryHelper.resetState();
      final fullSoc = BatteryHelper.calculateSOC(
        batteryVoltage: 55.26,
        batteryCurrent: 4.7,
        loadPercentage: 6.0,
        pvPower: 600.0,
      );
      expect(fullSoc, closeTo(100.0, 0.1));
    });

    test('Prevents instant SOC spike right after heavy geyser load stops during solar charging', () {
      final t0 = DateTime(2026, 12, 7, 10, 0, 0);
      BatteryHelper.calculateSOC(
        batteryVoltage: 49.0,
        loadPercentage: 6.0,
        pvPower: 1000.0,
        nowOverride: t0,
      );

      // Geyser runs for 60s pulling 1500W net battery and sags to 47.4V
      double dischargedSoc = 0;
      for (int s = 5; s <= 60; s += 5) {
        dischargedSoc = BatteryHelper.calculateSOC(
          batteryVoltage: 47.4,
          loadPercentage: 50.0, // 2500W
          pvPower: 1000.0,
          nowOverride: t0.add(Duration(seconds: s)),
        );
      }

      // Geyser turns OFF: solar immediately pushes 52.0V @ 14.6A into battery
      final afterOffSoc = BatteryHelper.calculateSOC(
        batteryVoltage: 52.04,
        batteryCurrent: 14.6,
        loadPercentage: 5.0,
        pvPower: 1134.0,
        nowOverride: t0.add(const Duration(seconds: 70)),
      );

      // SOC must stay stabilized instead of bouncing immediately to 90%+
      expect(afterOffSoc, lessThan(dischargedSoc + 3.0));
      expect(afterOffSoc, lessThan(80.0));
    });

    test('SOC never drops when solar charging current increases from 10A to 20A to 25A', () {
      final t0 = DateTime(2026, 12, 7, 11, 15, 0);

      // Healthy charging at 51.8V with 10A charge current
      final soc10A = BatteryHelper.calculateSOC(
        batteryVoltage: 51.8,
        batteryCurrent: 10.0,
        loadPercentage: 6.0,
        pvPower: 900.0,
        nowOverride: t0,
      );
      expect(soc10A, greaterThan(85.0));

      // Solar increases -> charging current jumps to 20A at 52.0V
      final soc20A = BatteryHelper.calculateSOC(
        batteryVoltage: 52.0,
        batteryCurrent: 20.0,
        loadPercentage: 6.0,
        pvPower: 1500.0,
        nowOverride: t0.add(const Duration(seconds: 10)),
      );
      expect(soc20A, greaterThanOrEqualTo(soc10A));
      expect(soc20A, greaterThan(85.0));

      // Solar peaks further -> charging current rises to 25A at 52.3V
      final soc25A = BatteryHelper.calculateSOC(
        batteryVoltage: 52.3,
        batteryCurrent: 25.0,
        loadPercentage: 6.0,
        pvPower: 1850.0,
        nowOverride: t0.add(const Duration(seconds: 20)),
      );
      expect(soc25A, greaterThanOrEqualTo(soc20A));
    });

    test('Handles 0V or negative voltage safely', () {
      expect(BatteryHelper.calculateSOC(batteryVoltage: 0), equals(0.0));
      expect(BatteryHelper.calculateSOC(batteryVoltage: -5), equals(0.0));
      expect(BatteryHelper.getCompensatedVoltage(batteryVoltage: 0, loadPercentage: 50, pvPower: 0), equals(0.0));
    });
  });
}
