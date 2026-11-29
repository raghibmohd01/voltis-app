import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import '../utils/formatters.dart';
import '../utils/color_helpers.dart';

class TelemetryChart extends StatefulWidget {
  final List<Map<String, dynamic>> data;
  final String title;
  final String metricKey;
  final Color color;
  final LinearGradient? gradient;
  final bool isArea;
  final bool isDaily;
  final String? unit;

  const TelemetryChart({
    super.key,
    required this.data,
    required this.title,
    required this.metricKey,
    required this.color,
    this.gradient,
    this.isArea = false,
    this.isDaily = false,
    this.unit,
  });

  @override
  State<TelemetryChart> createState() => _TelemetryChartState();
}

class _TelemetryChartState extends State<TelemetryChart> {
  bool _daylightOnly = true;
  late final TransformationController _transformationController;
  bool _isZoomed = false;

  @override
  void initState() {
    super.initState();
    _transformationController = TransformationController();
    _transformationController.addListener(_onTransformationChanged);
  }

  @override
  void dispose() {
    _transformationController.removeListener(_onTransformationChanged);
    _transformationController.dispose();
    super.dispose();
  }

  void _onTransformationChanged() {
    final scale = _transformationController.value.getMaxScaleOnAxis();
    final isZoomed = scale > 1.05 || _transformationController.value.row0[3].abs() > 1.0;
    if (mounted) {
      setState(() => _isZoomed = isZoomed);
    }
  }

  void _resetZoom() {
    _transformationController.value = Matrix4.identity();
    if (_isZoomed && mounted) {
      setState(() => _isZoomed = false);
    }
  }

  void _applyScale(double newScale, double chartWidth) {
    if (newScale <= 1.05) {
      _resetZoom();
      return;
    }
    final currentScale = _transformationController.value.getMaxScaleOnAxis();
    final currentTx = _transformationController.value.row0[3];
    final centerX = chartWidth / 2;
    final sceneX = (centerX - currentTx) / (currentScale > 0 ? currentScale : 1.0);
    final newTx = -(sceneX * newScale - centerX);

    // ignore: deprecated_member_use
    _transformationController.value = Matrix4.identity()
      // ignore: deprecated_member_use
      ..translate(newTx, 0.0)
      // ignore: deprecated_member_use
      ..scale(newScale, 1.0, 1.0);
  }

  void _zoomIn([double chartWidth = 350.0]) {
    final currentScale = _transformationController.value.getMaxScaleOnAxis();
    final newScale = (currentScale * 1.8).clamp(1.0, 25.0);
    _applyScale(newScale, chartWidth);
  }

  void _zoomOut([double chartWidth = 350.0]) {
    final currentScale = _transformationController.value.getMaxScaleOnAxis();
    final newScale = (currentScale / 1.8).clamp(1.0, 25.0);
    _applyScale(newScale, chartWidth);
  }

  void _toggleDoubleTapZoom(TapDownDetails details, double chartWidth) {
    if (_isZoomed) {
      _resetZoom();
    } else {
      const zoomFactor = 2.5;
      final touchX = details.localPosition.dx;
      final normalizedX = chartWidth > 0 ? touchX / chartWidth : 0.5;
      final translateX = -(chartWidth * (zoomFactor - 1.0) * normalizedX);

      // ignore: deprecated_member_use
      _transformationController.value = Matrix4.identity()
        // ignore: deprecated_member_use
        ..translate(translateX, 0.0)
        // ignore: deprecated_member_use
        ..scale(zoomFactor, 1.0, 1.0);
    }
  }

  @override
  void didUpdateWidget(TelemetryChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) {
      _resetZoom();
    }
  }

  String _formatValue(double val) {
    if (widget.metricKey == 'pvPower') {
      return formatPower(val);
    } else if (widget.metricKey == 'batteryVoltage') {
      return '${val.toStringAsFixed(1)} V';
    } else if (widget.metricKey == 'loadPercentage') {
      return '${val.toStringAsFixed(1)}%';
    }
    return '${val.toStringAsFixed(1)}${widget.unit != null ? ' ${widget.unit}' : ''}';
  }

  List<Map<String, dynamic>> _getEffectiveData() {
    if (widget.metricKey != 'pvPower' || widget.isDaily || !_daylightOnly || widget.data.isEmpty) {
      return widget.data;
    }

    final raw = widget.data;
    int firstActive = -1;
    int lastActive = -1;

    for (int i = 0; i < raw.length; i++) {
      final p = (raw[i]['pvPower'] as num?)?.toDouble() ?? 0.0;
      if (p > 5.0) {
        if (firstActive == -1) firstActive = i;
        lastActive = i;
      }
    }

    // If no solar power detected yet today, keep full data
    if (firstActive == -1) {
      return raw;
    }

    // Include 2 zero-padding points before first solar generation so the curve starts gracefully at 0
    final startIdx = (firstActive - 2).clamp(0, raw.length - 1);

    // If solar has set for the night, include 2 zero-padding points after dusk
    int endIdx = raw.length - 1;
    if (lastActive < raw.length - 3) {
      endIdx = (lastActive + 2).clamp(0, raw.length - 1);
    }

    if (startIdx < endIdx) {
      return raw.sublist(startIdx, endIdx + 1);
    }
    return raw;
  }

  Widget _buildStatTile({
    required String label,
    required String value,
    required IconData icon,
    required Color color,
  }) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: color.withValues(alpha: 0.2),
            width: 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Icon(icon, size: 12, color: color),
                const SizedBox(width: 4),
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.2,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final effectiveData = _getEffectiveData();

    if (effectiveData.isEmpty) {
      return Container(
        height: 200,
        alignment: Alignment.center,
        child: const Text('No data available yet', style: TextStyle(color: Colors.white54)),
      );
    }

    final spots = effectiveData.map((entry) {
      final timestamp = entry['timestamp'] as int;
      final value = (entry[widget.metricKey] as num).toDouble();
      return FlSpot(timestamp.toDouble(), value);
    }).toList();

    final minX = spots.first.x;
    final maxX = spots.last.x;
    final xRange = maxX - minX;

    final values = spots.map((s) => s.y).toList();
    final nonZeroValues = values.where((v) => v > 0).toList();
    final statValues = (widget.metricKey == 'batteryVoltage' && nonZeroValues.isNotEmpty)
        ? nonZeroValues
        : values;

    final double actualMin = statValues.reduce((a, b) => a < b ? a : b);
    final double actualMax = statValues.reduce((a, b) => a > b ? a : b);
    final double avgVal = statValues.reduce((a, b) => a + b) / statValues.length;

    double finalMinY = 0;
    double finalMaxY = 100;

    if (widget.metricKey == 'batteryVoltage') {
      finalMinY = actualMin < 45.0 ? actualMin : 45.0;
      finalMaxY = actualMax > 55.0 ? actualMax : 55.0;
    } else if (widget.metricKey == 'loadPercentage') {
      finalMinY = actualMin < 5.0 ? actualMin : 5.0;
      finalMaxY = actualMax > 70.0 ? actualMax : 70.0;
    } else if (widget.metricKey == 'pvPower') {
      finalMinY = 0;
      finalMaxY = actualMax > 3900.0 ? actualMax : 3900.0;
    }

    final yRange = finalMaxY - finalMinY;

    Color maxColor = const Color(0xFF2ECC71);
    Color avgColor = const Color(0xFF5B9DFF);
    Color minColor = const Color(0xFFF39C12);

    if (widget.metricKey == 'loadPercentage') {
      maxColor = getLoadColor(actualMax);
      avgColor = const Color(0xFF5B9DFF);
      minColor = getLoadColor(actualMin);
    } else if (widget.metricKey == 'batteryVoltage') {
      maxColor = getBatteryColor(actualMax);
      avgColor = const Color(0xFF5B9DFF);
      minColor = getBatteryColor(actualMin);
    } else if (widget.metricKey == 'pvPower') {
      maxColor = actualMax >= 1500 ? const Color(0xFF2ECC71) : const Color(0xFF55D6BE);
      avgColor = const Color(0xFF55D6BE);
      minColor = const Color(0xFFF39C12);
    }

    final double currentScale = _transformationController.value.getMaxScaleOnAxis().clamp(1.0, 25.0);
    final double baseInterval = xRange > 0 ? xRange / 4 : 1.0;
    final double minInterval = widget.isDaily ? 86400000.0 : 60000.0;
    final double dynamicInterval = (baseInterval / currentScale).clamp(minInterval, double.infinity);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(widget.title, style: const TextStyle(color: Color(0xFFDCE2EC), fontWeight: FontWeight.w600, fontSize: 13.5)),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_isZoomed) ...[
                  GestureDetector(
                    onTap: _resetZoom,
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                      margin: const EdgeInsets.only(right: 6),
                      decoration: BoxDecoration(
                        color: const Color(0xFF55D6BE).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: const Color(0xFF55D6BE).withValues(alpha: 0.35),
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.refresh_rounded, size: 12, color: Color(0xFF55D6BE)),
                          const SizedBox(width: 3),
                          Text(
                            '${currentScale.toStringAsFixed(1)}x Reset',
                            style: const TextStyle(
                              color: Color(0xFF55D6BE),
                              fontSize: 10.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
                Container(
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      GestureDetector(
                        onTap: () => _zoomOut(350.0),
                        behavior: HitTestBehavior.opaque,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                          child: Icon(Icons.remove_rounded, size: 13, color: Colors.white70),
                        ),
                      ),
                      Container(width: 1, height: 10, color: Colors.white12),
                      GestureDetector(
                        onTap: () => _zoomIn(350.0),
                        behavior: HitTestBehavior.opaque,
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                          child: Icon(Icons.add_rounded, size: 13, color: Colors.white70),
                        ),
                      ),
                    ],
                  ),
                ),
                if (widget.metricKey == 'pvPower' && !widget.isDaily && widget.data.isNotEmpty)
                  GestureDetector(
                    onTap: () {
                      _resetZoom();
                      setState(() => _daylightOnly = !_daylightOnly);
                    },
                    behavior: HitTestBehavior.opaque,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: _daylightOnly ? const Color(0xFF55D6BE).withValues(alpha: 0.15) : Colors.white10,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: _daylightOnly ? const Color(0xFF55D6BE).withValues(alpha: 0.4) : Colors.white24,
                          width: 1,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _daylightOnly ? Icons.wb_sunny_rounded : Icons.nights_stay_rounded,
                            size: 13,
                            color: _daylightOnly ? const Color(0xFF55D6BE) : Colors.white70,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            _daylightOnly ? 'Daylight' : '24h',
                            style: TextStyle(
                              color: _daylightOnly ? const Color(0xFF55D6BE) : Colors.white70,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 16),
        SizedBox(
          height: 180,
          child: LayoutBuilder(
            builder: (context, constraints) {
              return GestureDetector(
                onDoubleTapDown: (details) => _toggleDoubleTapZoom(details, constraints.maxWidth),
                child: LineChart(
                  transformationConfig: FlTransformationConfig(
                    scaleAxis: FlScaleAxis.horizontal,
                    minScale: 1.0,
                    maxScale: 25.0,
                    panEnabled: true,
                    scaleEnabled: true,
                    transformationController: _transformationController,
                  ),
                  duration: Duration.zero,
                  LineChartData(
                    clipData: const FlClipData.all(),
                    lineTouchData: LineTouchData(
                      touchTooltipData: LineTouchTooltipData(
                        getTooltipColor: (touchedSpot) => const Color(0xFF1B222E),
                        getTooltipItems: (List<LineBarSpot> touchedSpots) {
                          return touchedSpots.map((LineBarSpot touchedSpot) {
                            final date = DateTime.fromMillisecondsSinceEpoch(touchedSpot.x.toInt());
                            final formattedDate = widget.isDaily 
                                ? '${date.month}/${date.day}'
                                : '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
                            return LineTooltipItem(
                              '$formattedDate\n${_formatValue(touchedSpot.y)}',
                              const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                            );
                          }).toList();
                        },
                      ),
                      handleBuiltInTouches: true,
                    ),
                    gridData: FlGridData(
                      show: true,
                      drawVerticalLine: false,
                      horizontalInterval: yRange > 0 ? yRange / 4 : 1,
                      getDrawingHorizontalLine: (value) => FlLine(
                        color: Colors.white12,
                        strokeWidth: 1,
                      ),
                    ),
                    titlesData: FlTitlesData(
                      show: true,
                      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      bottomTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                          reservedSize: 30,
                          interval: dynamicInterval,
                          getTitlesWidget: (value, meta) {
                            if (value == minX || value == maxX) return const SizedBox();
                            final date = DateTime.fromMillisecondsSinceEpoch(value.toInt());
                            final formattedDate = widget.isDaily 
                                ? '${date.month}/${date.day}'
                                : '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
                            return Padding(
                              padding: const EdgeInsets.only(top: 8.0),
                              child: Text(formattedDate, style: const TextStyle(color: Colors.white54, fontSize: 10)),
                            );
                          },
                        ),
                      ),
                      leftTitles: AxisTitles(
                        sideTitles: SideTitles(
                          showTitles: true,
                    interval: yRange > 0 ? yRange / 4 : 1,
                    getTitlesWidget: (value, meta) {
                      if (value == meta.max) {
                        return Text(value.toInt().toString(), style: const TextStyle(color: Colors.white54, fontSize: 10));
                      }
                      if (yRange > 0 && (meta.max - value).abs() < (yRange / 4) * 0.5) {
                        return const SizedBox.shrink();
                      }
                      return Text(value.toInt().toString(), style: const TextStyle(color: Colors.white54, fontSize: 10));
                    },
                    reservedSize: 40,
                  ),
                ),
              ),
              borderData: FlBorderData(show: false),
              minX: minX,
              maxX: maxX,
              minY: finalMinY,
              maxY: finalMaxY, // Strict upper bound
              lineBarsData: [
                LineChartBarData(
                  spots: spots,
                  isCurved: true,
                  color: widget.gradient == null ? widget.color : null,
                  gradient: widget.gradient,
                  barWidth: 2,
                  isStrokeCapRound: true,
                  dotData: const FlDotData(show: false),
                  belowBarData: BarAreaData(
                    show: widget.isArea,
                    color: widget.gradient == null ? widget.color.withValues(alpha: 0.2) : null,
                    gradient: widget.gradient != null 
                        ? LinearGradient(
                            colors: widget.gradient!.colors.map((c) => c.withValues(alpha: 0.2)).toList(),
                            stops: widget.gradient!.stops,
                            begin: widget.gradient!.begin,
                            end: widget.gradient!.end,
                          ) 
                        : null,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  ),
  const SizedBox(height: 12),
        Row(
          children: [
            _buildStatTile(
              label: 'MAX',
              value: _formatValue(actualMax),
              icon: Icons.arrow_upward_rounded,
              color: maxColor,
            ),
            const SizedBox(width: 8),
            _buildStatTile(
              label: 'AVG',
              value: _formatValue(avgVal),
              icon: Icons.show_chart_rounded,
              color: avgColor,
            ),
            const SizedBox(width: 8),
            _buildStatTile(
              label: 'LOW',
              value: _formatValue(actualMin),
              icon: Icons.arrow_downward_rounded,
              color: minColor,
            ),
          ],
        ),
      ],
    );
  }
}
