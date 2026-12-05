/// History (work screen): every saved reading, newest first, with
/// its confidence flag. A row tap shows the full output contract.
library;

import 'package:flutter/material.dart';
import 'package:haider_ui/haider_ui.dart';

import '../../app_state.dart';
import '../../core/reading.dart';

class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final readings = state.readings;
        return Scaffold(
          appBar: AppBar(title: const Text('History')),
          body: readings.isEmpty
              ? HaiderEmptyState(
                  title: 'No readings yet',
                  message: 'Your saved estimates will appear here.',
                  buttonLabel: 'Take a measurement',
                  onButtonPressed: () => Navigator.of(context).pop(),
                )
              : ListView(
                  padding: const EdgeInsets.all(HaiderSpacing.s16),
                  children: [
                    HaiderListGroup(
                      children: [
                        for (final reading in readings)
                          HaiderListRow(
                            title:
                                '${reading.systolic.round()} / ${reading.diastolic.round()} mmHg',
                            subtitle:
                                '${_formatDateTime(reading.timestamp)} · ${reading.state == ActivityState.resting ? 'Resting' : 'After activity'}',
                            trailing: HaiderBadge(
                              label: reading.lowConfidence
                                  ? 'Low confidence'
                                  : 'High confidence',
                              kind: reading.lowConfidence
                                  ? HaiderStatusKind.warning
                                  : HaiderStatusKind.success,
                            ),
                            onTap: () => _showDetail(context, reading),
                          ),
                      ],
                    ),
                    const SizedBox(height: HaiderSpacing.s16),
                    const Text(
                      'Every number here is an estimate, not a diagnostic reading.',
                      style: HaiderText.small,
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
        );
      },
    );
  }

  String _formatDateTime(DateTime date) {
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    return '${date.day}/${date.month}/${date.year} $hour:$minute';
  }

  void _showDetail(BuildContext context, BpReading reading) {
    final contract = reading.toContract();
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reading detail'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final entry in contract.entries)
              Padding(
                padding: const EdgeInsets.only(bottom: HaiderSpacing.s8),
                child: Text(
                  '${entry.key}: ${entry.value}',
                  style: HaiderText.body,
                ),
              ),
            const SizedBox(height: HaiderSpacing.s8),
            Text(
              reading.isEstimate
                  ? 'Heart rate — · SQI ${(reading.sqi * 100).round()}% (weak signal estimate)'
                  : 'Heart rate ${reading.heartRate.round()} bpm · SQI ${(reading.sqi * 100).round()}%',
              style: HaiderText.small,
            ),
          ],
        ),
        actions: [
          HaiderButton.ghost(
            label: 'Close',
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }
}
