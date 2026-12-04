/// Calibration screen (work screen).
///
/// One job: pair 2–3 validated cuff readings with phone captures so
/// the per-user bias layer can be fitted. Shows the current
/// calibration status, age, drift/recalibration state, and the saved
/// pairs. Calibration data stays on this device, per user.
library;

import 'package:flutter/material.dart';
import 'package:haider_ui/haider_ui.dart';

import '../../app_state.dart';
import '../../core/calibration.dart';
import '../../core/reading.dart';
import '../../services/ppg_capture.dart';

class CalibrationScreen extends StatefulWidget {
  const CalibrationScreen({super.key, required this.state});

  final AppState state;

  @override
  State<CalibrationScreen> createState() => _CalibrationScreenState();
}

class _CalibrationScreenState extends State<CalibrationScreen> {
  final _sysController = TextEditingController();
  final _diaController = TextEditingController();
  String? _sysError;
  String? _diaError;
  bool _capturing = false;
  double _progress = 0;

  @override
  void dispose() {
    _sysController.dispose();
    _diaController.dispose();
    super.dispose();
  }

  Future<void> _pairWithCapture() async {
    final sys = double.tryParse(_sysController.text.trim());
    final dia = double.tryParse(_diaController.text.trim());
    setState(() {
      _sysError = sys == null || sys < 70 || sys > 220
          ? 'Enter a cuff systolic between 70 and 220'
          : null;
      _diaError = dia == null || dia < 40 || dia > 140
          ? 'Enter a cuff diastolic between 40 and 140'
          : null;
    });
    if (sys == null || dia == null || _sysError != null || _diaError != null) {
      return;
    }
    setState(() => _capturing = true);
    final service = PpgCaptureService(
      calibration: widget.state.calibration,
    );
    final cameraReady = await service.canUseCamera &&
        await service.openCamera();
    final result = await service.captureForCalibration(
      simulate: !cameraReady,
      onProgress: (progress, _) {
        if (mounted) setState(() => _progress = progress);
      },
    );
    await service.dispose();
    if (!mounted) return;
    setState(() => _capturing = false);
    if (result == null) {
      HaiderToast.show(
        context,
        'Signal was not good enough to pair — try again, hold still.',
        kind: HaiderStatusKind.warning,
      );
      return;
    }
    await widget.state.addCalibrationPair(
      CalibrationPair(
        timestamp: DateTime.now(),
        cuffSystolic: sys,
        cuffDiastolic: dia,
        modelSystolic: result.base.systolic,
        modelDiastolic: result.base.diastolic,
      ),
      result.features,
    );
    _sysController.clear();
    _diaController.clear();
    if (!mounted) return;
    HaiderToast.show(
      context,
      'Pair saved — ${widget.state.calibration.pairs.length} of 3',
      kind: HaiderStatusKind.success,
    );
  }

  @override
  Widget build(BuildContext context) {
    final calibration = widget.state.calibration;
    // On this screen there is no fresh capture to compare drift
    // against, so only the 21-day age rule applies here.
    final needsRecalibration = calibration.isCalibrated &&
        calibration.calibrationAgeDays() >=
            DriftDetector.maxCalibrationAgeDays;
    return ListenableBuilder(
      listenable: widget.state,
      builder: (context, _) {
        final cal = widget.state.calibration;
        return Scaffold(
          appBar: AppBar(title: const Text('Calibration')),
          body: ListView(
            padding: const EdgeInsets.all(HaiderSpacing.s16),
            children: [
              HaiderCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        HaiderBadge(
                          label: cal.isCalibrated
                              ? 'Calibrated'
                              : 'Not calibrated',
                          kind: cal.isCalibrated
                              ? HaiderStatusKind.success
                              : HaiderStatusKind.warning,
                        ),
                        if (needsRecalibration) ...[
                          const SizedBox(width: HaiderSpacing.s8),
                          const HaiderBadge(
                            label: 'Recalibration due',
                            kind: HaiderStatusKind.warning,
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: HaiderSpacing.s12),
                    Text(
                      cal.isCalibrated
                          ? '${cal.pairs.length} cuff pairs · calibrated ${cal.calibrationAgeDays()} days ago'
                          : 'Estimates currently use the population model only and are less accurate.',
                      style: HaiderText.body,
                    ),
                    const SizedBox(height: HaiderSpacing.s8),
                    const Text(
                      'Calibration is fitted to you alone and stored only on this phone. Recalibrate every 2–3 weeks, or sooner if your readings drift.',
                      style: HaiderText.small,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: HaiderSpacing.s24),
              const Text(
                'Add a cuff pair',
                style: HaiderText.section,
              ),
              const SizedBox(height: HaiderSpacing.s12),
              const Text(
                'Take a cuff reading, type it below, then take a phone capture right away. Do this 2–3 times.',
                style: HaiderText.body,
              ),
              const SizedBox(height: HaiderSpacing.s16),
              HaiderTextField(
                label: 'Cuff systolic (mmHg)',
                hint: 'e.g. 128',
                controller: _sysController,
                keyboardType: TextInputType.number,
                errorText: _sysError,
              ),
              const SizedBox(height: HaiderSpacing.s16),
              HaiderTextField(
                label: 'Cuff diastolic (mmHg)',
                hint: 'e.g. 82',
                controller: _diaController,
                keyboardType: TextInputType.number,
                errorText: _diaError,
              ),
              const SizedBox(height: HaiderSpacing.s16),
              if (_capturing) ...[
                LinearProgressIndicator(value: _progress),
                const SizedBox(height: HaiderSpacing.s8),
                const Text(
                  'Capturing — finger on the camera, hold still…',
                  style: HaiderText.small,
                ),
                const SizedBox(height: HaiderSpacing.s16),
              ],
              HaiderButton(
                label: 'Pair with a phone capture',
                loading: _capturing,
                onPressed: _capturing ? null : _pairWithCapture,
              ),
              const SizedBox(height: HaiderSpacing.s24),
              if (cal.pairs.isNotEmpty) ...[
                const Text('Saved pairs', style: HaiderText.section),
                const SizedBox(height: HaiderSpacing.s12),
                HaiderListGroup(
                  children: [
                    for (final pair in cal.pairs)
                      HaiderListRow(
                        title:
                            'Cuff ${pair.cuffSystolic.round()} / ${pair.cuffDiastolic.round()}',
                        subtitle:
                            'Phone model said ${pair.modelSystolic.round()} / ${pair.modelDiastolic.round()}',
                        trailingText: _formatDate(pair.timestamp),
                      ),
                  ],
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  String _formatDate(DateTime date) =>
      '${date.day}/${date.month}/${date.year}';
}
