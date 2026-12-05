/// Home / dashboard (work screen — no living thing, Rule 1).
///
/// One hero number: the latest systolic estimate, always with its
/// "estimate" label and confidence badge. Below it: the trend chart,
/// a sudden-change alert when one exists, and the calibration status.
library;

import 'package:flutter/material.dart';
import 'package:haider_ui/haider_ui.dart';

import '../../app_state.dart';
import '../../core/reading.dart';
import '../../services/reading_store.dart';
import 'calibration_screen.dart';
import 'capture_screen.dart';
import 'history_screen.dart';
import 'settings_screen.dart';
import '../widgets/trend_chart.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final latest = state.latest;
        final points = TrendAnalysis.dailyPoints(state.readings);
        final suddenChange = TrendAnalysis.hasSuddenChange(state.readings);
        final median = TrendAnalysis.sevenDayMedianSystolic(state.readings);
        return Scaffold(
          appBar: AppBar(
            title: const Text('PulseCheck'),
            actions: [
              IconButton(
                icon: const Icon(Icons.settings_rounded),
                tooltip: 'Settings',
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => SettingsScreen(state: state),
                  ),
                ),
              ),
            ],
          ),
          body: latest == null
              ? HaiderEmptyState(
                  title: 'No readings yet',
                  message:
                      'Take your first measurement — finger on the camera, 20 seconds, hold still.',
                  buttonLabel: 'Take your first measurement',
                  onButtonPressed: () => _openCapture(context),
                )
              : ListView(
                  padding: const EdgeInsets.all(HaiderSpacing.s16),
                  children: [
                    _latestCard(context, latest, median, suddenChange),
                    const SizedBox(height: HaiderSpacing.s24),
                    HaiderSection(
                      title: 'Trend — last 14 days',
                      child: HaiderCard(
                        child: points.isEmpty
                            ? const Text(
                                'Not enough data for a trend yet. Take a few readings over several days.',
                                style: HaiderText.body,
                              )
                            : Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  TrendChart(points: points),
                                  const SizedBox(height: HaiderSpacing.s8),
                                  Row(
                                    children: [
                                      _legend(context, 'Systolic',
                                          Theme.of(context).colorScheme.primary),
                                      const SizedBox(width: HaiderSpacing.s16),
                                      _legend(context, 'Diastolic',
                                          Theme.of(context).colorScheme.secondary),
                                    ],
                                  ),
                                ],
                              ),
                      ),
                    ),
                    const SizedBox(height: HaiderSpacing.s24),
                    HaiderSection(
                      title: 'Calibration',
                      child: HaiderListGroup(
                        children: [
                          HaiderListRow(
                            title: state.calibration.isCalibrated
                                ? 'Calibrated ${state.calibration.calibrationAgeDays()} days ago'
                                : 'Not calibrated yet',
                            subtitle: state.calibration.isCalibrated
                                ? '${state.calibration.pairs.length} cuff pairs — estimates are fitted to you'
                                : 'Estimates use the population model only and are less accurate',
                            icon: Icons.tune_rounded,
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) =>
                                    CalibrationScreen(state: state),
                              ),
                            ),
                          ),
                          HaiderListRow(
                            title: 'History',
                            subtitle: '${state.readings.length} readings saved',
                            icon: Icons.history_rounded,
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => HistoryScreen(state: state),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: HaiderSpacing.s48),
                  ],
                ),
          bottomNavigationBar: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(HaiderSpacing.s16),
              child: HaiderButton(
                label: 'Measure now',
                icon: Icons.favorite_rounded,
                onPressed: () => _openCapture(context),
              ),
            ),
          ),
        );
      },
    );
  }

  void _openCapture(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => CaptureScreen(state: state),
      ),
    );
  }

  Widget _legend(BuildContext context, String label, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 12,
          height: 4,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(HaiderRadius.pill),
          ),
        ),
        const SizedBox(width: HaiderSpacing.s8),
        Text(label, style: HaiderText.small),
      ],
    );
  }

  Widget _latestCard(
    BuildContext context,
    BpReading latest,
    double? median,
    bool suddenChange,
  ) {
    final delta = median == null
        ? null
        : latest.systolic - median;
    return HaiderCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const HaiderBadge(
                label: 'Estimate',
                kind: HaiderStatusKind.info,
                icon: Icons.info_rounded,
              ),
              const SizedBox(width: HaiderSpacing.s8),
              HaiderBadge(
                label: latest.lowConfidence
                    ? 'Low confidence'
                    : 'High confidence',
                kind: latest.lowConfidence
                    ? HaiderStatusKind.warning
                    : HaiderStatusKind.success,
              ),
              const Spacer(),
              Text(
                latest.state == ActivityState.resting
                    ? 'Resting'
                    : 'After activity',
                style: HaiderText.small,
              ),
            ],
          ),
          const SizedBox(height: HaiderSpacing.s16),
          HaiderStat(
            label: 'Systolic estimate',
            value: '${latest.systolic.round()}',
            numeric: latest.systolic,
            format: (v) => v.round().toString(),
            delta: delta == null
                ? null
                : '${delta >= 0 ? '+' : ''}${delta.round()} vs 7-day median',
            trend: delta == null
                ? HaiderTrend.flat
                : delta > 2
                    ? HaiderTrend.up
                    : delta < -2
                        ? HaiderTrend.down
                        : HaiderTrend.flat,
            hero: true,
          ),
          const SizedBox(height: HaiderSpacing.s16),
          Row(
            children: [
              Expanded(
                child: HaiderStat(
                  label: 'Diastolic estimate',
                  value: '${latest.diastolic.round()}',
                  numeric: latest.diastolic,
                  format: (v) => v.round().toString(),
                ),
              ),
              Expanded(
                // No beats were found for an estimate — the stored
                // 72 is the neutral prior, never show it as measured.
                child: latest.isEstimate
                    ? const HaiderStat(
                        label: 'Heart rate',
                        value: '—',
                      )
                    : HaiderStat(
                        label: 'Heart rate',
                        value: '${latest.heartRate.round()} bpm',
                        numeric: latest.heartRate,
                        format: (v) => '${v.round()} bpm',
                      ),
              ),
            ],
          ),
          const SizedBox(height: HaiderSpacing.s16),
          Text(
            'Estimate only — not a diagnostic device. Confirm with a cuff before acting on it.',
            style: HaiderText.small,
          ),
          if (latest.isEstimate) ...[
            const SizedBox(height: HaiderSpacing.s12),
            const HaiderBadge(
              label: 'Weak signal estimate — no pulse found in this capture',
              kind: HaiderStatusKind.warning,
            ),
          ],
          if (suddenChange) ...[
            const SizedBox(height: HaiderSpacing.s12),
            const HaiderBadge(
              label: 'Sudden change vs your 7-day trend — re-check with a cuff',
              kind: HaiderStatusKind.warning,
            ),
          ],
          if (latest.calibrationAgeDays >= 0) ...[
            const SizedBox(height: HaiderSpacing.s8),
            Text(
              latest.calibrationAgeDays == 0
                  ? 'Calibrated today'
                  : 'Calibration ${latest.calibrationAgeDays} days old',
              style: HaiderText.small,
            ),
          ],
        ],
      ),
    );
  }
}
