import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import '../services/database_service.dart';
import '../widgets/card_widget.dart';
import '../widgets/title_widget.dart';
import '../widgets/metric.dart';
import '../widgets/telemetry_chart.dart';
import '../utils/formatters.dart';
import '../utils/color_helpers.dart';
import '../services/hybrid_telemetry_service.dart';

class StatisticsView extends StatefulWidget {
  const StatisticsView({super.key});

  @override
  State<StatisticsView> createState() => _StatisticsViewState();
}

class _StatisticsViewState extends State<StatisticsView> {
  Map<String, dynamic>? _todayStats;
  Map<String, dynamic>? _monthStats;
  List<Map<String, dynamic>> _historyData = [];
  List<Map<String, dynamic>> _last7DaysData = [];
  List<Map<String, dynamic>> _last30DaysData = [];
  List<Map<String, dynamic>> _geyserHistory48h = [];
  bool _loading = true;
  late DateTime _selectedDate;

  @override
  void initState() {
    super.initState();
    final now = DateTime.now();
    _selectedDate = DateTime(now.year, now.month, now.day);
    _loadStats();
  }

  Future<void> _loadStats() async {
    setState(() => _loading = true);
    
    final now = DateTime.now();
    final todayDate = DateTime(now.year, now.month, now.day);
    final isSelectedToday = _selectedDate.year == todayDate.year &&
        _selectedDate.month == todayDate.month &&
        _selectedDate.day == todayDate.day;

    // Fetch chart history for selected date and today (if different)
    final history = await HybridTelemetryService.instance.getFirebaseHistoryForDay(
      _selectedDate.day,
      targetDate: _selectedDate,
    );
    final todayHistory = isSelectedToday 
        ? history 
        : await HybridTelemetryService.instance.getFirebaseHistoryForDay(
            todayDate.day,
            targetDate: todayDate,
          );
    
    // Calculate stats dynamically from today's Firebase data
    double maxLoad = 0.0;
    double maxSolar = 0.0;
    double minBattery = 999.0;
    double minEnergy = 999999.0;
    double maxEnergy = 0.0;
    
    for (var point in todayHistory) {
      final load = (point['loadPercentage'] as num?)?.toDouble() ?? 0.0;
      final solar = (point['pvPower'] as num?)?.toDouble() ?? 0.0;
      final battery = (point['batteryVoltage'] as num?)?.toDouble() ?? 0.0;
      final energy = (point['pvEnergy'] as num?)?.toDouble() ?? 0.0;
      
      // Filter out physical impossibilities (corrupted frames from boot/noise)
      if (load > 0 && load <= 150.0) {
        if (load > maxLoad) maxLoad = load;
      }
      if (solar > 0 && solar <= 8500.0) {
        if (solar > maxSolar) maxSolar = solar;
      }
      if (battery > 0 && battery < minBattery) minBattery = battery;
      
      if (energy > 0 && energy < minEnergy) minEnergy = energy;
      if (energy > maxEnergy) maxEnergy = energy;
    }
    
    if (minBattery == 999.0) minBattery = 0.0;
    // pvEnergy is reported in Watt-hours (Wh); divide by 1000.0 to display kWh
    final totalEnergy = (maxEnergy >= minEnergy && minEnergy != 999999.0) 
        ? ((maxEnergy - minEnergy) / 1000.0) 
        : 0.0;
    
    final today = {
      'maxLoad': maxLoad,
      'maxSolar': maxSolar,
      'minBattery': minBattery,
      'totalEnergy': totalEnergy,
    };
    
    // Fetch all history for 30-day aggregation
    final allHistory = await HybridTelemetryService.instance.getAllFirebaseHistory();
    List<Map<String, dynamic>> thirtyDays = [];
    for (int i = 29; i >= 0; i--) {
      final targetDate = now.subtract(Duration(days: i));
      final dayKey = targetDate.day;
      
      final dayData = allHistory[dayKey];
      if (dayData != null && dayData.isNotEmpty) {
        final startMs = DateTime(targetDate.year, targetDate.month, targetDate.day, 0, 0, 0).millisecondsSinceEpoch;
        final endMs = DateTime(targetDate.year, targetDate.month, targetDate.day, 23, 59, 59, 999).millisecondsSinceEpoch;

        final matchingPoints = dayData.where((pt) {
          final ts = pt['timestamp'] as int?;
          return ts != null && ts >= startMs && ts <= endMs;
        }).toList();

        if (matchingPoints.isNotEmpty) {
          double dMaxLoad = 0;
          double dMaxSolar = 0;
          double dMinBattery = 999;
          
          for (var pt in matchingPoints) {
            final l = (pt['loadPercentage'] as num?)?.toDouble() ?? 0;
            final s = (pt['pvPower'] as num?)?.toDouble() ?? 0;
            final b = (pt['batteryVoltage'] as num?)?.toDouble() ?? 0;
            if (l > 0 && l <= 150.0 && l > dMaxLoad) dMaxLoad = l;
            if (s > 0 && s <= 8500.0 && s > dMaxSolar) dMaxSolar = s;
            if (b > 0 && b < dMinBattery) dMinBattery = b;
          }
          if (dMinBattery == 999) dMinBattery = 0;
          
          // Midnight timestamp for the daily graph x-axis
          final midnight = DateTime(targetDate.year, targetDate.month, targetDate.day);
          thirtyDays.add({
            'timestamp': midnight.millisecondsSinceEpoch,
            'loadPercentage': dMaxLoad,
            'pvPower': dMaxSolar,
            'batteryVoltage': dMinBattery,
          });
        }
      }
    }
    
    final sevenDays = thirtyDays.length > 7 
        ? thirtyDays.sublist(thirtyDays.length - 7) 
        : thirtyDays;

    // Fallback to SQLite for all-time month stats until we implement Firebase month aggregation
    final month = await DatabaseService.instance.getMonthStats();
    final geyserHistory = await HybridTelemetryService.instance.getGeyserHeatingHistory48h();
    
    if (mounted) {
      setState(() {
        _todayStats = today;
        _monthStats = month;
        _historyData = history;
        _last7DaysData = sevenDays;
        _last30DaysData = thirtyDays;
        _geyserHistory48h = geyserHistory;
        _loading = false;
      });
    }
  }

  void _changeDay(int delta) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final earliest = today.subtract(const Duration(days: 29));

    final newDate = _selectedDate.add(Duration(days: delta));
    final newDayDate = DateTime(newDate.year, newDate.month, newDate.day);

    if (newDayDate.isAfter(today)) return;
    if (newDayDate.isBefore(earliest)) return;

    setState(() {
      _selectedDate = newDayDate;
    });
    _loadStats();
  }

  String _getFormattedDate(DateTime date) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(date.year, date.month, date.day);
    
    if (target.isAtSameMomentAs(today)) {
      return 'Today';
    }
    
    final yesterday = today.subtract(const Duration(days: 1));
    if (target.isAtSameMomentAs(yesterday)) {
      return 'Yesterday';
    }

    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final monthName = months[target.month - 1];
    return '$monthName ${target.day}';
  }

  @override
  Widget build(BuildContext context) {
    final maxLoad = _todayStats?['maxLoad'] ?? 0.0;
    final maxSolar = _todayStats?['maxSolar'] ?? 0.0;
    final minBattery = _todayStats?['minBattery'] ?? 0.0;
    final totalEnergy = _todayStats?['totalEnergy'] ?? 0.0;
    
    final monthMaxLoad = _monthStats?['monthMaxLoad'] ?? 0.0;
    final monthMaxSolar = _monthStats?['monthMaxSolar'] ?? 0.0;
    final bestDailyEnergy = _monthStats?['bestDailyEnergy'] ?? 0.0;

    return Scaffold(
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _loadStats,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 28),
            children: [
              const Row(
                children: [
                  Icon(Icons.bar_chart_rounded, size: 38, color: Color(0xFF55D6BE)),
                  SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Statistics',
                            style: TextStyle(
                                fontSize: 27,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFFDCE2EC),
                                letterSpacing: -0.3)),
                        Text("Rolling 30-day history",
                            style: TextStyle(color: Color(0xFF8E9BAE))),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 24),

              AnimatedOpacity(
                opacity: _loading ? 0.4 : 1.0,
                duration: const Duration(milliseconds: 400),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                // Section: TODAY
                const Padding(
                  padding: EdgeInsets.only(left: 8.0, bottom: 8.0),
                  child: Text('TODAY', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w700, letterSpacing: 1.0, fontSize: 11)),
                ),
                CustomCard(
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(child: Metric('PEAK LOAD', '${(maxLoad as num).toStringAsFixed(1)}', '%', valueColor: getLoadColor((maxLoad as num).toDouble()))),
                          Expanded(child: Metric('PEAK SOLAR', formatPower((maxSolar as num).toDouble()), '', valueColor: getSolarColor((maxSolar as num).toDouble()))),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(child: Metric('MIN BATTERY', '${(minBattery as num).toStringAsFixed(1)}', 'V', valueColor: getBatteryColor((minBattery as num).toDouble()))),
                          Expanded(child: Metric('TOTAL ENERGY', '${(totalEnergy as num).toStringAsFixed(1)}', 'kWh', valueColor: Colors.blueAccent)),
                        ],
                      ),
                    ],
                  ),
                ),
                
                const SizedBox(height: 24),

                _buildGeyserHistorySection(),

                const SizedBox(height: 24),
                
                // Section: LAST 30 DAYS
                const Padding(
                  padding: EdgeInsets.only(left: 8.0, bottom: 8.0),
                  child: Text('LAST 30 DAYS', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w700, letterSpacing: 1.0, fontSize: 11)),
                ),
                CustomCard(
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(child: Metric('ALL-TIME LOAD', '${(monthMaxLoad as num).toStringAsFixed(1)}', '%', valueColor: getLoadColor((monthMaxLoad as num).toDouble()))),
                          Expanded(child: Metric('ALL-TIME SOLAR', formatPower((monthMaxSolar as num).toDouble()), '', valueColor: getSolarColor((monthMaxSolar as num).toDouble()))),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Expanded(child: Metric('BEST DAILY ENERGY', '${(bestDailyEnergy as num).toStringAsFixed(1)}', 'kWh', valueColor: Colors.blueAccent)),
                          Expanded(child: Container()), // Empty placeholder
                        ],
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),
                
                // Section: CHARTS
                const Padding(
                  padding: EdgeInsets.only(left: 8.0, bottom: 8.0),
                  child: Text('GRAPHS', style: TextStyle(color: Color(0xFF64748B), fontWeight: FontWeight.w700, letterSpacing: 1.0, fontSize: 11)),
                ),
                
                // Today Expanded View
                CustomCard(
                  child: ExpansionTile(
                    initiallyExpanded: true,
                    title: const Text('Daily Trends', style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFFDCE2EC))),
                    subtitle: const Text('Detailed 5-minute interval data', style: TextStyle(color: Color(0xFF8E9BAE), fontSize: 12)),
                    iconColor: const Color(0xFF55D6BE),
                    collapsedIconColor: Colors.white70,
                    childrenPadding: const EdgeInsets.only(bottom: 16),
                    children: [
                      Builder(
                        builder: (context) {
                          final now = DateTime.now();
                          final today = DateTime(now.year, now.month, now.day);
                          final earliest = today.subtract(const Duration(days: 29));
                          final isToday = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day).isAtSameMomentAs(today);
                          final isEarliest = DateTime(_selectedDate.year, _selectedDate.month, _selectedDate.day).isAtSameMomentAs(earliest);

                          return Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconButton(
                                icon: Icon(Icons.chevron_left, color: isEarliest ? Colors.white24 : Colors.white70),
                                onPressed: isEarliest ? null : () => _changeDay(-1),
                                constraints: const BoxConstraints(),
                              ),
                              const SizedBox(width: 8),
                              Text(_getFormattedDate(_selectedDate), style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF55D6BE))),
                              const SizedBox(width: 8),
                              IconButton(
                                icon: Icon(Icons.chevron_right, color: isToday ? Colors.white24 : Colors.white70),
                                onPressed: isToday ? null : () => _changeDay(1),
                                constraints: const BoxConstraints(),
                              ),
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 16),
                      TelemetryChart(
                        data: _historyData,
                        title: 'Solar Power (W)',
                        metricKey: 'pvPower',
                        color: const Color(0xFF2ECC71), // fallback
                        gradient: const LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Color(0xFFE74C3C), Color(0xFFF39C12), Color(0xFF2ECC71)],
                        ),
                        isArea: true,
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 22),
                        child: Divider(color: Colors.white12, height: 1, thickness: 1),
                      ),
                      TelemetryChart(
                        data: _historyData,
                        title: 'Load (%)',
                        metricKey: 'loadPercentage',
                        color: const Color(0xFF2ECC71), // fallback
                        gradient: const LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Color(0xFF2ECC71), Color(0xFFF39C12), Color(0xFFE74C3C)],
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 22),
                        child: Divider(color: Colors.white12, height: 1, thickness: 1),
                      ),
                      TelemetryChart(
                        data: _historyData,
                        title: 'Battery Voltage (V)',
                        metricKey: 'batteryVoltage',
                        color: const Color(0xFF2ECC71), // fallback
                        gradient: const LinearGradient(
                          begin: Alignment.bottomCenter,
                          end: Alignment.topCenter,
                          colors: [Color(0xFFE74C3C), Color(0xFFF39C12), Color(0xFF2ECC71)],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Last 7 Days Collapsed View
                CustomCard(
                  child: ExpansionTile(
                    initiallyExpanded: false,
                    title: const Text('Last 7 Days', style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFFDCE2EC))),
                    subtitle: const Text('Weekly summary trends', style: TextStyle(color: Color(0xFF8E9BAE), fontSize: 12)),
                    iconColor: const Color(0xFF55D6BE),
                    collapsedIconColor: Colors.white70,
                    childrenPadding: const EdgeInsets.all(16),
                    children: [
                      if (_last7DaysData.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(16.0),
                          child: Text('Not enough data yet.', style: TextStyle(color: Color(0xFF8E9BAE))),
                        )
                      else ...[
                        TelemetryChart(
                          data: _last7DaysData,
                          title: 'Peak Solar Power (W)',
                          metricKey: 'pvPower',
                          color: const Color(0xFF2ECC71),
                          gradient: const LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [Color(0xFFE74C3C), Color(0xFFF39C12), Color(0xFF2ECC71)],
                          ),
                          isArea: true,
                          isDaily: true,
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 22),
                          child: Divider(color: Colors.white12, height: 1, thickness: 1),
                        ),
                        TelemetryChart(
                          data: _last7DaysData,
                          title: 'Peak Load (%)',
                          metricKey: 'loadPercentage',
                          color: const Color(0xFF2ECC71),
                          gradient: const LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [Color(0xFF2ECC71), Color(0xFFF39C12), Color(0xFFE74C3C)],
                          ),
                          isDaily: true,
                        ),
                        const SizedBox(height: 16),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                // Last 30 Days Collapsed View
                CustomCard(
                  child: ExpansionTile(
                    initiallyExpanded: false,
                    title: const Text('Last 30 Days', style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFFDCE2EC))),
                    subtitle: const Text('Monthly summary trends', style: TextStyle(color: Color(0xFF8E9BAE), fontSize: 12)),
                    iconColor: const Color(0xFF55D6BE),
                    collapsedIconColor: Colors.white70,
                    childrenPadding: const EdgeInsets.all(16),
                    children: [
                      if (_last30DaysData.isEmpty)
                        const Padding(
                          padding: EdgeInsets.all(16.0),
                          child: Text('Not enough data yet.', style: TextStyle(color: Colors.white54)),
                        )
                      else ...[
                        TelemetryChart(
                          data: _last30DaysData,
                          title: 'Peak Solar Power (W)',
                          metricKey: 'pvPower',
                          color: const Color(0xFF2ECC71),
                          gradient: const LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [Color(0xFFE74C3C), Color(0xFFF39C12), Color(0xFF2ECC71)],
                          ),
                          isArea: true,
                          isDaily: true,
                        ),
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 22),
                          child: Divider(color: Colors.white12, height: 1, thickness: 1),
                        ),
                        TelemetryChart(
                          data: _last30DaysData,
                          title: 'Peak Load (%)',
                          metricKey: 'loadPercentage',
                          color: const Color(0xFF2ECC71),
                          gradient: const LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [Color(0xFF2ECC71), Color(0xFFF39C12), Color(0xFFE74C3C)],
                          ),
                          isDaily: true,
                        ),
                        const SizedBox(height: 16),
                      ],
                    ],
                  ),
                ),

                  ],
                ),
              ),
            ], // End of children: [
          ),
        ),
      ),
    );
  }

  String _formatDurationCompact(int totalSec) {
    if (totalSec < 60) return '${totalSec}s';
    final int mins = totalSec ~/ 60;
    final int hrs = mins ~/ 60;
    final int remMins = mins % 60;
    if (hrs > 0) {
      return remMins > 0 ? '${hrs}h ${remMins}m' : '${hrs}h';
    }
    return '${mins}m';
  }

  String _formatTimeHm(int epochMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    return '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
  }

  String _formatDayLabel(int epochMs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(dt.year, dt.month, dt.day);
    if (target.isAtSameMomentAs(today)) return 'Today';
    if (target.isAtSameMomentAs(today.subtract(const Duration(days: 1)))) return 'Yesterday';
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    return '${months[dt.month - 1]} ${dt.day}';
  }

  Widget _buildGeyserHistorySection() {
    final now = DateTime.now();
    final todayStartMs = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;

    int totalSec = 0;
    int todaySec = 0;
    int heatedCuts = 0;
    bool hasActiveSession = false;

    for (final item in _geyserHistory48h) {
      final int dur = (item['duration_sec'] as num?)?.toInt() ?? 0;
      final int startMs = (item['start'] as num?)?.toInt() ?? 0;
      final String reason = item['end_reason']?.toString().toLowerCase() ?? '';
      totalSec += dur;
      if (startMs >= todayStartMs) todaySec += dur;
      if (reason.contains('thermostat')) heatedCuts++;
      if (item['status'] == 'heating') hasActiveSession = true;
    }

    final int sessionCount = _geyserHistory48h.length;
    final int avgSec = sessionCount > 0 ? (totalSec ~/ sessionCount) : 0;
    final Map<String, dynamic>? latest = sessionCount > 0 ? _geyserHistory48h.first : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Padding(
          padding: EdgeInsets.only(left: 8.0, bottom: 8.0),
          child: Text(
            'GEYSER HEATING (LAST 48H)',
            style: TextStyle(
              color: Color(0xFF64748B),
              fontWeight: FontWeight.w700,
              letterSpacing: 1.0,
              fontSize: 11,
            ),
          ),
        ),
        GestureDetector(
          onTap: sessionCount > 0 ? _showGeyserSessionsSheet : null,
          child: CustomCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header Row
                Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: (hasActiveSession ? const Color(0xFF2ECC71) : const Color(0xFF55D6BE))
                            .withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        hasActiveSession ? Icons.local_fire_department_rounded : Icons.hot_tub_rounded,
                        color: hasActiveSession ? const Color(0xFF2ECC71) : const Color(0xFF55D6BE),
                        size: 18,
                      ),
                    ),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Water Heating',
                            style: TextStyle(
                              color: Color(0xFFDCE2EC),
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            'Active element runtime',
                            style: TextStyle(color: Color(0xFF8E9BAE), fontSize: 11.5),
                          ),
                        ],
                      ),
                    ),
                    if (hasActiveSession)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF2ECC71).withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFF2ECC71).withValues(alpha: 0.4)),
                        ),
                        child: const Text(
                          'HEATING',
                          style: TextStyle(
                            color: Color(0xFF2ECC71),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.4,
                          ),
                        ),
                      )
                    else if (sessionCount > 0)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '$sessionCount ${sessionCount == 1 ? 'cycle' : 'cycles'}',
                              style: const TextStyle(
                                color: Color(0xFF55D6BE),
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(width: 2),
                            const Icon(Icons.chevron_right_rounded, size: 15, color: Color(0xFF55D6BE)),
                          ],
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),

                // Compact 3-Column KPIs
                Row(
                  children: [
                    Expanded(
                      child: _buildCompactKpi(
                        label: 'TOTAL 48H',
                        value: _formatDurationCompact(totalSec),
                        color: totalSec > 0 ? const Color(0xFF55D6BE) : Colors.white54,
                      ),
                    ),
                    Container(width: 1, height: 28, color: Colors.white10),
                    Expanded(
                      child: _buildCompactKpi(
                        label: 'TODAY',
                        value: _formatDurationCompact(todaySec),
                        color: const Color(0xFF5B9DFF),
                      ),
                    ),
                    Container(width: 1, height: 28, color: Colors.white10),
                    Expanded(
                      child: _buildCompactKpi(
                        label: heatedCuts > 0 ? 'WATER HEATED' : 'AVG CYCLE',
                        value: heatedCuts > 0 ? '$heatedCuts / $sessionCount' : _formatDurationCompact(avgSec),
                        color: const Color(0xFFDCE2EC),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 16),

                // 48-Hour Visual Timeline Bar
                _build48hTimelineBar(now),

                if (latest != null) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.03),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.05)),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          latest['status'] == 'heating'
                              ? Icons.bolt_rounded
                              : Icons.history_rounded,
                          size: 14,
                          color: const Color(0xFF8E9BAE),
                        ),
                        const SizedBox(width: 7),
                        Expanded(
                          child: Text(
                            'Latest: ${_formatDayLabel((latest['start'] as num).toInt())} '
                            '${_formatTimeHm((latest['start'] as num).toInt())} → '
                            '${latest['status'] == 'heating' ? 'Now' : _formatTimeHm((latest['end'] as num).toInt())} '
                            '(${_formatDurationCompact((latest['duration_sec'] as num).toInt())})',
                            style: const TextStyle(color: Color(0xFFCBD5E1), fontSize: 11.5, fontWeight: FontWeight.w500),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const Text(
                          'View all',
                          style: TextStyle(
                            color: Color(0xFF55D6BE),
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const Icon(Icons.chevron_right_rounded, size: 15, color: Color(0xFF55D6BE)),
                      ],
                    ),
                  ),
                ] else ...[
                  const SizedBox(height: 10),
                  const Text(
                    'No active heating cycles in the last 48 hours.',
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 11.5),
                  ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCompactKpi({
    required String label,
    required String value,
    required Color color,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Text(
          label,
          style: const TextStyle(
            color: Color(0xFF64748B),
            fontSize: 9.5,
            fontWeight: FontWeight.w700,
            letterSpacing: 0.6,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          value,
          style: TextStyle(
            color: color,
            fontSize: 16,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }

  Widget _build48hTimelineBar(DateTime now) {
    final int endMs = now.millisecondsSinceEpoch;
    const int windowMs = 48 * 3600 * 1000;
    final int startWindowMs = endMs - windowMs;

    return Column(
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            final double width = constraints.maxWidth;
            return Container(
              height: 12,
              width: width,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.05),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Stack(
                children: [
                  // 24h midpoint marker
                  Positioned(
                    left: width * 0.5,
                    top: 0,
                    bottom: 0,
                    child: Container(width: 1, color: Colors.white12),
                  ),
                  ..._geyserHistory48h.map((s) {
                    final int sStart = ((s['start'] as num?)?.toInt() ?? endMs).clamp(startWindowMs, endMs);
                    final int sEnd = ((s['end'] as num?)?.toInt() ?? sStart).clamp(startWindowMs, endMs);
                    final double left = ((sStart - startWindowMs) / windowMs) * width;
                    final double rawW = ((sEnd - sStart) / windowMs) * width;
                    final double barW = rawW < 4.0 ? 4.0 : rawW;
                    final bool isActive = s['status'] == 'heating';
                    final bool heatedCut = (s['end_reason']?.toString().toLowerCase() ?? '').contains('thermostat');
                    final Color barColor = isActive
                        ? const Color(0xFF2ECC71)
                        : (heatedCut ? const Color(0xFF55D6BE) : const Color(0xFFF39C12));

                    return Positioned(
                      left: left.clamp(0.0, width - barW),
                      top: 2,
                      bottom: 2,
                      width: barW,
                      child: Container(
                        decoration: BoxDecoration(
                          color: barColor,
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                    );
                  }),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 5),
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text('-48h', style: TextStyle(color: Color(0xFF64748B), fontSize: 10)),
            Text('-24h', style: TextStyle(color: Color(0xFF64748B), fontSize: 10)),
            Text('Now', style: TextStyle(color: Color(0xFF8E9BAE), fontSize: 10, fontWeight: FontWeight.w600)),
          ],
        ),
      ],
    );
  }

  void _showGeyserSessionsSheet() {
    final now = DateTime.now();
    final todayStartMs = DateTime(now.year, now.month, now.day).millisecondsSinceEpoch;
    int todaySec = 0;
    int yesterdaySec = 0;

    for (final item in _geyserHistory48h) {
      final int dur = (item['duration_sec'] as num?)?.toInt() ?? 0;
      final int startMs = (item['start'] as num?)?.toInt() ?? 0;
      if (startMs >= todayStartMs) {
        todaySec += dur;
      } else {
        yesterdaySec += dur;
      }
    }

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF12161E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
      ),
      builder: (ctx) {
        return DraggableScrollableSheet(
          expand: false,
          initialChildSize: 0.62,
          minChildSize: 0.4,
          maxChildSize: 0.88,
          builder: (_, scrollController) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 38,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Row(
                    children: [
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Water Heating Log',
                              style: TextStyle(
                                color: Color(0xFFDCE2EC),
                                fontSize: 19,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            SizedBox(height: 2),
                            Text(
                              'Rolling 48-hour session timeline',
                              style: TextStyle(color: Color(0xFF8E9BAE), fontSize: 12.5),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, color: Color(0xFF8E9BAE)),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      _buildSheetChip('Today: ${_formatDurationCompact(todaySec)}', const Color(0xFF5B9DFF)),
                      const SizedBox(width: 8),
                      _buildSheetChip('Yesterday: ${_formatDurationCompact(yesterdaySec)}', const Color(0xFF55D6BE)),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Divider(color: Colors.white12, height: 1),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ListView.separated(
                      controller: scrollController,
                      itemCount: _geyserHistory48h.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, index) {
                        final session = _geyserHistory48h[index];
                        final int startMs = (session['start'] as num?)?.toInt() ?? 0;
                        final int endMs = (session['end'] as num?)?.toInt() ?? startMs;
                        final int durSec = (session['duration_sec'] as num?)?.toInt() ?? 0;
                        final bool isActive = session['status'] == 'heating';
                        final String endReason = session['end_reason']?.toString() ?? '';
                        final double minBattV = (session['min_batt_v'] as num?)?.toDouble() ?? 0.0;
                        final double startPv = (session['start_pv_w'] as num?)?.toDouble() ?? 0.0;
                        final double endPv = (session['end_pv_w'] as num?)?.toDouble() ?? startPv;

                        final bool heatedCut = endReason.toLowerCase().contains('thermostat');
                        final Color accent = isActive
                            ? const Color(0xFF2ECC71)
                            : (heatedCut ? const Color(0xFF55D6BE) : const Color(0xFFF39C12));

                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.03),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: isActive
                                  ? accent.withValues(alpha: 0.35)
                                  : Colors.white.withValues(alpha: 0.06),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                isActive
                                    ? Icons.local_fire_department_rounded
                                    : (heatedCut ? Icons.thermostat_rounded : Icons.hot_tub_rounded),
                                color: accent,
                                size: 19,
                              ),
                              const SizedBox(width: 11),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${_formatDayLabel(startMs)} • ${_formatTimeHm(startMs)} → ${isActive ? 'Now' : _formatTimeHm(endMs)}',
                                      style: const TextStyle(
                                        color: Color(0xFFDCE2EC),
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 3),
                                    Text(
                                      isActive
                                          ? 'Heating now • PV ${formatPower(endPv)} • Min ${minBattV.toStringAsFixed(1)}V'
                                          : '${endReason.isNotEmpty ? endReason : 'Completed'} • PV ${formatPower(startPv)} • Min ${minBattV.toStringAsFixed(1)}V',
                                      style: const TextStyle(color: Color(0xFF8E9BAE), fontSize: 11.5),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Text(
                                  isActive
                                      ? 'LIVE ${_formatDurationCompact(durSec)}'
                                      : _formatDurationCompact(durSec),
                                  style: TextStyle(
                                    color: accent,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildSheetChip(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        text,
        style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w600),
      ),
    );
  }
}
