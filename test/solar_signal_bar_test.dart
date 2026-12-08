import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inverter_dashboard/widgets/solar_signal_bar.dart';

void main() {
  group('SolarSignalStatus.evaluate', () {
    test('Night idle when pvPower is 0 outside daytime hours', () {
      final status = SolarSignalStatus.evaluate(
        pvPower: 0,
        pvVoltage: 4,
        isDaytimeOverride: false,
      );
      expect(status.bars, 0);
      expect(status.progress, 0.0);
      expect(status.label, 'Night / Idle');
      expect(status.badgeText, '0%');
      expect(status.isActive, isFalse);
    });

    test('No Output warning when pvPower is 0 during daytime hours', () {
      final status = SolarSignalStatus.evaluate(
        pvPower: 0,
        pvVoltage: 12,
        isDaytimeOverride: true,
      );
      expect(status.bars, 0);
      expect(status.label, 'No Output');
      expect(status.isActive, isFalse);
    });

    test('Capped standby overrides low wattage when battery is full', () {
      final status = SolarSignalStatus.evaluate(
        pvPower: 180,
        pvVoltage: 142,
        isCapped: true,
        isDaytimeOverride: true,
      );
      expect(status.isCapped, isTrue);
      expect(status.isActive, isTrue);
      expect(status.bars, 3);
      expect(status.label, 'Standby (Capped)');
      expect(status.badgeText, 'FULL');
    });

    test('Maps Poor, Fair, Moderate, Good, and Excellent tiers accurately for 4.5 kW peak', () {
      final poor = SolarSignalStatus.evaluate(pvPower: 300, pvVoltage: 110);
      expect(poor.bars, 1);
      expect(poor.label, 'Poor');
      expect(poor.progress, inInclusiveRange(0.04, 0.20));

      final fair = SolarSignalStatus.evaluate(pvPower: 900, pvVoltage: 120);
      expect(fair.bars, 2);
      expect(fair.label, 'Fair');
      expect(fair.progress, closeTo(0.30, 0.01));

      final moderate = SolarSignalStatus.evaluate(pvPower: 1800, pvVoltage: 128);
      expect(moderate.bars, 3);
      expect(moderate.label, 'Moderate');
      expect(moderate.progress, closeTo(0.50, 0.01));

      final good = SolarSignalStatus.evaluate(pvPower: 3000, pvVoltage: 135);
      expect(good.bars, 4);
      expect(good.label, 'Good');
      expect(good.progress, closeTo(0.70, 0.01));

      final peak = SolarSignalStatus.evaluate(pvPower: 4500, pvVoltage: 145);
      expect(peak.bars, 5);
      expect(peak.label, 'Excellent');
      expect(peak.progress, 1.0);
      expect(peak.badgeText, '100%');
    });
  });

  testWidgets('SolarSignalBar renders active solar status cleanly', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: EdgeInsets.all(16),
            child: SolarSignalBar(
              pvPower: 3000,
              pvVoltage: 135,
              isCapped: false,
            ),
          ),
        ),
      ),
    );

    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('Good'), findsOneWidget);
    expect(find.text('70%'), findsOneWidget);
    expect(find.text('SOLAR SIGNAL'), findsNothing);
    expect(find.text('4.5 kW peak'), findsNothing);
  });
}
