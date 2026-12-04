/// Settings / About (work screen): accuracy limits in plain words,
/// data controls, and credits.
library;

import 'package:flutter/material.dart';
import 'package:haider_ui/haider_ui.dart';

import '../../app_state.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.state});

  final AppState state;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(HaiderSpacing.s16),
        children: [
          const HaiderSection(
            title: 'Accuracy — please read',
            child: HaiderCard(
              child: Text(
                'PulseCheck estimates blood pressure from your phone camera. '
                'Research reports a mean systolic error of roughly 5–10 mmHg '
                'under good conditions, and phone-camera models generally do '
                'not meet the AAMI/ISO 81060-2 validation standard. Use this '
                'app to watch trends and spot sudden changes — never to '
                'adjust medication or as a value to give your doctor. '
                'A validated upper-arm cuff remains the measurement to act on.',
                style: HaiderText.body,
              ),
            ),
          ),
          const SizedBox(height: HaiderSpacing.s24),
          HaiderSection(
            title: 'Appearance',
            child: ListenableBuilder(
              listenable: state,
              builder: (context, _) => Wrap(
                spacing: HaiderSpacing.s8,
                runSpacing: HaiderSpacing.s8,
                children: [
                  for (final mode in ThemeMode.values)
                    HaiderChoiceChip(
                      label: switch (mode) {
                        ThemeMode.system => 'System',
                        ThemeMode.light => 'Light',
                        ThemeMode.dark => 'Dark',
                      },
                      selected: state.themeMode == mode,
                      onSelected: (_) => state.setThemeMode(mode),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: HaiderSpacing.s24),
          const HaiderSection(
            title: 'Your data',
            child: HaiderCard(
              child: Text(
                'Readings and calibration data are stored only on this phone. '
                'There is no account, no sync and no server.',
                style: HaiderText.body,
              ),
            ),
          ),
          const SizedBox(height: HaiderSpacing.s24),
          HaiderButton.danger(
            label: 'Clear my data',
            onPressed: () => _confirmClear(context),
          ),
          const SizedBox(height: HaiderSpacing.s24),
          const HaiderSection(
            title: 'About',
            child: HaiderCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('PulseCheck 1.0.0', style: HaiderText.body),
                  SizedBox(height: HaiderSpacing.s8),
                  Text(
                    'Estimate only — not a diagnostic device.',
                    style: HaiderText.small,
                  ),
                  SizedBox(height: HaiderSpacing.s8),
                  Text(
                    'Empty-state artwork: Impatient Placeholder by rockingelevator (CC BY 4.0), via the Haider design kit.',
                    style: HaiderText.small,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _confirmClear(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Clear all data?'),
        content: const Text(
          'This deletes every saved reading and your calibration. This cannot be undone.',
        ),
        actions: [
          HaiderButton.ghost(
            label: 'Cancel',
            onPressed: () => Navigator.of(context).pop(false),
          ),
          HaiderButton.danger(
            label: 'Delete everything',
            onPressed: () => Navigator.of(context).pop(true),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await state.clearAll();
      if (context.mounted) {
        HaiderToast.show(
          context,
          'All data cleared',
          kind: HaiderStatusKind.success,
        );
      }
    }
  }
}
