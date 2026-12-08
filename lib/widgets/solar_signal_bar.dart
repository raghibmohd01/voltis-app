import 'package:flutter/material.dart';
import '../utils/solar_timing_helper.dart';

/// Immutable evaluation of current solar generation strength and quality.
class SolarSignalStatus {
  final int bars; // 0..5 ascending signal bars
  final double progress; // 0.0..1.0 across the 5-segment meter
  final String label; // Poor, Fair, Moderate, Good, Excellent, Standby (Capped), No Output, Night / Idle
  final String badgeText; // e.g. '73%', '100%', 'CAPPED', '0%'
  final String detailText; // Short contextual explanation
  final Color color;
  final Color gradientEndColor;
  final bool isCapped;
  final bool isActive;

  const SolarSignalStatus({
    required this.bars,
    required this.progress,
    required this.label,
    required this.badgeText,
    required this.detailText,
    required this.color,
    required this.gradientEndColor,
    required this.isCapped,
    required this.isActive,
  });

  /// Maps instantaneous PV power, voltage, and throttle status into a 5-tier
  /// signal strength model aligned with household solar thresholds.
  factory SolarSignalStatus.evaluate({
    required double pvPower,
    required double pvVoltage,
    bool isCapped = false,
    bool? isDaytimeOverride,
  }) {
    final bool isDaytime = isDaytimeOverride ?? SolarTimingHelper.isDaytimeSolarHours();

    if (isCapped && pvPower < 600.0) {
      return SolarSignalStatus(
        bars: 3,
        progress: 0.60,
        label: 'Standby (Capped)',
        badgeText: 'FULL',
        detailText: 'Battery full • ${pvVoltage.toStringAsFixed(0)} V ready',
        color: const Color(0xFF3498DB),
        gradientEndColor: const Color(0xFF55D6BE),
        isCapped: true,
        isActive: true,
      );
    }

    if (pvPower < 1.0) {
      return SolarSignalStatus(
        bars: 0,
        progress: 0.0,
        label: isDaytime ? 'No Output' : 'Night / Idle',
        badgeText: '0%',
        detailText: pvVoltage >= 20.0
            ? 'Low irradiance (${pvVoltage.toStringAsFixed(0)} V)'
            : (isDaytime ? 'Heavy cloud or PV switch off' : 'Waiting for daylight'),
        color: const Color(0xFF8E9BAE),
        gradientEndColor: const Color(0xFF8E9BAE),
        isCapped: false,
        isActive: false,
      );
    }

    final int bars;
    final double progress;
    final String label;
    final String detailText;
    final Color color;
    final Color gradientEndColor;

    if (pvPower >= 3600.0) {
      bars = 5;
      final double sub = ((pvPower - 3600.0) / 900.0).clamp(0.0, 1.0);
      progress = 0.80 + sub * 0.20;
      label = 'Excellent';
      detailText = 'Peak sun • Maximum solar output';
      color = const Color(0xFF2ECC71);
      gradientEndColor = const Color(0xFF55D6BE);
    } else if (pvPower >= 2400.0) {
      bars = 4;
      final double sub = ((pvPower - 2400.0) / 1200.0).clamp(0.0, 1.0);
      progress = 0.60 + sub * 0.20;
      label = 'Good';
      detailText = 'Strong yield • Charging & heavy loads';
      color = const Color(0xFF2ECC71);
      gradientEndColor = const Color(0xFF54D6A2);
    } else if (pvPower >= 1200.0) {
      bars = 3;
      final double sub = ((pvPower - 1200.0) / 1200.0).clamp(0.0, 1.0);
      progress = 0.40 + sub * 0.20;
      label = 'Moderate';
      detailText = 'Steady output • Solar geyser threshold met';
      color = const Color(0xFFF1C40F);
      gradientEndColor = const Color(0xFF2ECC71);
    } else if (pvPower >= 600.0) {
      bars = 2;
      final double sub = ((pvPower - 600.0) / 600.0).clamp(0.0, 1.0);
      progress = 0.20 + sub * 0.20;
      label = 'Fair';
      detailText = 'Light generation • Partial load coverage';
      color = const Color(0xFFF39C12);
      gradientEndColor = const Color(0xFFF1C40F);
    } else {
      bars = 1;
      final double sub = (pvPower / 600.0).clamp(0.0, 1.0);
      progress = 0.04 + sub * 0.16;
      label = 'Poor';
      detailText = 'Weak sunlight • Trickle PV input';
      color = const Color(0xFFE74C3C);
      gradientEndColor = const Color(0xFFF39C12);
    }

    final int pct = (progress * 100).round().clamp(1, 100);
    return SolarSignalStatus(
      bars: bars,
      progress: progress,
      label: label,
      badgeText: '$pct%',
      detailText: detailText,
      color: color,
      gradientEndColor: gradientEndColor,
      isCapped: false,
      isActive: true,
    );
  }
}

/// Modern Wi-Fi/signal-inspired segmented solar yield meter designed for the
/// dashboard Solar card.
class SolarSignalBar extends StatefulWidget {
  final double pvPower;
  final double pvVoltage;
  final bool isCapped;

  const SolarSignalBar({
    super.key,
    required this.pvPower,
    required this.pvVoltage,
    this.isCapped = false,
  });

  @override
  State<SolarSignalBar> createState() => _SolarSignalBarState();
}

class _SolarSignalBarState extends State<SolarSignalBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shimmerController;

  @override
  void initState() {
    super.initState();
    _shimmerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2600),
    );
    _syncAnimationState();
  }

  @override
  void didUpdateWidget(covariant SolarSignalBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncAnimationState();
  }

  void _syncAnimationState() {
    final bool shouldAnimate = widget.pvPower >= 1.0 || widget.isCapped;
    if (shouldAnimate && !_shimmerController.isAnimating) {
      _shimmerController.repeat();
    } else if (!shouldAnimate && _shimmerController.isAnimating) {
      _shimmerController.stop();
      _shimmerController.value = 0.0;
    }
  }

  @override
  void dispose() {
    _shimmerController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final status = SolarSignalStatus.evaluate(
      pvPower: widget.pvPower,
      pvVoltage: widget.pvVoltage,
      isCapped: widget.isCapped,
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.30),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: status.isActive
              ? status.color.withValues(alpha: 0.16)
              : Colors.white.withValues(alpha: 0.05),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CustomPaint(
                size: const Size(18, 14),
                painter: _SignalStrengthIconPainter(
                  activeBars: status.bars,
                  activeColor: status.color,
                  inactiveColor: Colors.white.withValues(alpha: 0.15),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  status.label,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: status.isActive ? const Color(0xFFDCE2EC) : Colors.white54,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: status.color.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: status.color.withValues(alpha: 0.25)),
                ),
                child: Text(
                  status.badgeText,
                  style: TextStyle(
                    color: status.color,
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TweenAnimationBuilder<double>(
            tween: Tween<double>(end: status.progress),
            duration: const Duration(milliseconds: 550),
            curve: Curves.easeOutCubic,
            builder: (context, animatedProgress, _) {
              return AnimatedBuilder(
                animation: _shimmerController,
                builder: (context, _) {
                  return SizedBox(
                    height: 8,
                    width: double.infinity,
                    child: CustomPaint(
                      painter: _SegmentedSolarMeterPainter(
                        progress: animatedProgress,
                        startColor: status.color,
                        endColor: status.gradientEndColor,
                        shimmerPhase: _shimmerController.value,
                        isActive: status.isActive,
                        isCapped: status.isCapped,
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ],
      ),
    );
  }
}

/// Draws a 5-bar ascending Wi-Fi / cellular signal icon with rounded tops.
class _SignalStrengthIconPainter extends CustomPainter {
  final int activeBars;
  final Color activeColor;
  final Color inactiveColor;

  _SignalStrengthIconPainter({
    required this.activeBars,
    required this.activeColor,
    required this.inactiveColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const int barCount = 5;
    const double spacing = 1.6;
    final double barWidth = (size.width - (barCount - 1) * spacing) / barCount;

    for (int i = 0; i < barCount; i++) {
      final double heightFraction = (i + 1) / barCount;
      final double barHeight = size.height * (0.28 + 0.72 * heightFraction);
      final double left = i * (barWidth + spacing);
      final double top = size.height - barHeight;
      final bool isLit = i < activeBars;

      final RRect rrect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, top, barWidth, barHeight),
        Radius.circular(barWidth / 2),
      );

      if (isLit) {
        final glowPaint = Paint()
          ..color = activeColor.withValues(alpha: 0.35)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3);
        canvas.drawRRect(rrect, glowPaint);
      }

      final paint = Paint()..color = isLit ? activeColor : inactiveColor;
      canvas.drawRRect(rrect, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _SignalStrengthIconPainter oldDelegate) {
    return oldDelegate.activeBars != activeBars ||
        oldDelegate.activeColor != activeColor ||
        oldDelegate.inactiveColor != inactiveColor;
  }
}

/// Draws a 5-segment horizontal pill meter with per-segment partial fill and shimmer.
class _SegmentedSolarMeterPainter extends CustomPainter {
  final double progress;
  final Color startColor;
  final Color endColor;
  final double shimmerPhase;
  final bool isActive;
  final bool isCapped;

  _SegmentedSolarMeterPainter({
    required this.progress,
    required this.startColor,
    required this.endColor,
    required this.shimmerPhase,
    required this.isActive,
    required this.isCapped,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const int segments = 5;
    const double gap = 5.0;
    final double segWidth = (size.width - (segments - 1) * gap) / segments;
    final double radius = size.height / 2;

    for (int i = 0; i < segments; i++) {
      final double left = i * (segWidth + gap);
      final Rect segRect = Rect.fromLTWH(left, 0, segWidth, size.height);
      final RRect segRRect = RRect.fromRectAndRadius(segRect, Radius.circular(radius));

      // Base dark inset capsule
      canvas.drawRRect(
        segRRect,
        Paint()..color = Colors.white.withValues(alpha: 0.06),
      );

      final double segStart = i / segments;
      final double segEnd = (i + 1) / segments;
      final double segFill = ((progress - segStart) / (segEnd - segStart)).clamp(0.0, 1.0);

      if (segFill <= 0.0) continue;

      final double fillWidth = segWidth * segFill;
      final Color segColor = Color.lerp(startColor, endColor, (i + 0.5) / segments)!;
      final Rect fillRect = Rect.fromLTWH(left, 0, fillWidth, size.height);
      final RRect fillRRect = RRect.fromRectAndRadius(fillRect, Radius.circular(radius));

      // Subtle glow behind active segment
      if (isActive) {
        final double glowOpacity = isCapped ? 0.16 : 0.24;
        canvas.drawRRect(
          fillRRect,
          Paint()
            ..color = segColor.withValues(alpha: glowOpacity)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        );
      }

      canvas.save();
      canvas.clipRRect(segRRect);

      // Gradient fill across the segment
      canvas.drawRRect(
        fillRRect,
        Paint()
          ..shader = LinearGradient(
            colors: [
              segColor.withValues(alpha: isCapped ? 0.55 : 0.78),
              segColor,
            ],
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
          ).createShader(segRect),
      );

      // Soft traveling shimmer over active segments
      if (isActive && !isCapped) {
        final double shimmerX = (size.width + 80) * shimmerPhase - 40;
        final Rect shimmerBand = Rect.fromLTWH(shimmerX - 24, 0, 48, size.height);
        if (shimmerBand.overlaps(fillRect)) {
          canvas.drawRect(
            fillRect,
            Paint()
              ..shader = LinearGradient(
                colors: [
                  Colors.transparent,
                  Colors.white.withValues(alpha: 0.32),
                  Colors.transparent,
                ],
              ).createShader(shimmerBand)
              ..blendMode = BlendMode.screen,
          );
        }
      }

      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _SegmentedSolarMeterPainter oldDelegate) {
    return oldDelegate.progress != progress ||
        oldDelegate.startColor != startColor ||
        oldDelegate.endColor != endColor ||
        oldDelegate.shimmerPhase != shimmerPhase ||
        oldDelegate.isActive != isActive ||
        oldDelegate.isCapped != isCapped;
  }
}
