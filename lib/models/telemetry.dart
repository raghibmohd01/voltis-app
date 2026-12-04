import '../utils/battery_helper.dart';

class Telemetry {
  final String status;
  final bool inverterConnected;
  final double batteryVoltage, batteryCurrent;
  final double pvVoltage, pvCurrent, pvPower;
  final double acInputVoltage, acInputFrequency;
  final double acOutputVoltage, acOutputFrequency;
  final double loadPercentage, pvEnergy;
  final int lastUpdateMs;
  final int lastUpdatedSec;

  const Telemetry({
    required this.status,
    required this.inverterConnected,
    required this.batteryVoltage,
    required this.batteryCurrent,
    required this.pvVoltage,
    required this.pvCurrent,
    required this.pvPower,
    required this.acInputVoltage,
    required this.acInputFrequency,
    required this.acOutputVoltage,
    required this.acOutputFrequency,
    required this.loadPercentage,
    required this.pvEnergy,
    required this.lastUpdateMs,
    this.lastUpdatedSec = 0,
  });

  /// Battery voltage compensated for internal resistance (IR) sag under heavy discharge loads.
  double get compensatedBatteryVoltage => BatteryHelper.getCompensatedVoltage(
        batteryVoltage: batteryVoltage,
        batteryCurrent: batteryCurrent,
        loadPercentage: loadPercentage,
        pvPower: pvPower,
        acInputVoltage: acInputVoltage,
      );

  /// Stabilized State of Charge (SOC 0-100%) taking into account voltage sag during heavy load.
  double get soc => BatteryHelper.calculateSOC(
        batteryVoltage: batteryVoltage,
        batteryCurrent: batteryCurrent,
        loadPercentage: loadPercentage,
        pvPower: pvPower,
        acInputVoltage: acInputVoltage,
      );

  factory Telemetry.fromJson(Map<String, dynamic> json) {
    final data = Map<String, dynamic>.from(json['data'] as Map? ?? {});

    double d(String key) {
      final v = data[key];
      return v is num ? v.toDouble() : 0;
    }

    int i(String key) {
      final v = data[key];
      return v is num ? v.toInt() : 0;
    }

    final int lastUpdatedSec = (json['last_updated'] as num?)?.toInt() ?? 0;
    String rawStatus = '${json['status'] ?? 'offline'}';
    bool connected = json['inverter_connected'] == true;

    // Detect stale cloud snapshots if ESP32 powered off abruptly
    if (lastUpdatedSec > 1700000000) {
      final int nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      if ((nowSec - lastUpdatedSec) > 60) {
        rawStatus = 'offline';
        connected = false;
      }
    }

    return Telemetry(
      status: rawStatus,
      inverterConnected: connected,
      batteryVoltage: d('batteryVoltage'),
      batteryCurrent: d('batteryCurrent'),
      pvVoltage: d('pvVoltage'),
      pvCurrent: d('pvCurrent'),
      pvPower: d('pvPower'),
      acInputVoltage: d('acInputVoltage'),
      acInputFrequency: d('acInputFrequency'),
      acOutputVoltage: d('acOutputVoltage'),
      acOutputFrequency: d('acOutputFrequency'),
      loadPercentage: d('loadPercentage'), // Unclamped to allow 110% - 150% overloads
      pvEnergy: d('pvEnergy'),
      lastUpdateMs: i('lastUpdateMs'),
      lastUpdatedSec: lastUpdatedSec,
    );
  }

  static const empty = Telemetry(
    status: 'offline',
    inverterConnected: false,
    batteryVoltage: 0,
    batteryCurrent: 0,
    pvVoltage: 0,
    pvCurrent: 0,
    pvPower: 0,
    acInputVoltage: 0,
    acInputFrequency: 0,
    acOutputVoltage: 0,
    acOutputFrequency: 0,
    loadPercentage: 0,
    pvEnergy: 0,
    lastUpdateMs: 0,
    lastUpdatedSec: 0,
  );
}
