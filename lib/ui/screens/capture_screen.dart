/// Capture screen (hero screen — one living thing: the beating
/// heart, at the live heart rate while measuring).
///
/// One job: finger on the rear camera + flash for 20 seconds, hold
/// still. The live waveform, progress and heart rate are shown while
/// measuring. A low-SQI window produces a retry prompt, never a number.
library;

import 'package:flutter/material.dart';
import 'package:haider_ui/haider_ui.dart';

import 'dart:math' as math;

import '../../app_state.dart';
import '../../core/ppg_signal.dart';
import '../../core/reading.dart';
import '../../services/ppg_capture.dart';
import '../widgets/beating_heart.dart';
import '../widgets/waveform_view.dart';

enum _Phase { idle, capturing, done, rejected, noCamera }

class CaptureScreen extends StatefulWidget {
  const CaptureScreen({super.key, required this.state});

  final AppState state;

  @override
  State<CaptureScreen> createState() => _CaptureScreenState();
}

class _CaptureScreenState extends State<CaptureScreen> {
  late final PpgCaptureService _service;
  _Phase _phase = _Phase.idle;
  double _progress = 0;
  List<double> _trace = [];
  double? _liveHeartRate;
  BpReading? _reading;
  String _rejectMessage = '';
  String? _rejectDiagnostics;
  ActivityState _activityState = ActivityState.resting;
  bool _cameraReady = false;
  bool _checkingCamera = true;

  @override
  void initState() {
    super.initState();
    _service = PpgCaptureService(calibration: widget.state.calibration);
    _prepareCamera();
  }

  Future<void> _prepareCamera() async {
    final canUse = await _service.canUseCamera;
    if (!mounted) return;
    if (canUse) {
      _cameraReady = await _service.openCamera();
    }
    setState(() => _checkingCamera = false);
  }

  @override
  void dispose() {
    _service.dispose();
    super.dispose();
  }

  Future<void> _start({required bool simulate}) async {
    setState(() {
      _phase = _Phase.capturing;
      _progress = 0;
      _trace = [];
      _liveHeartRate = null;
    });
    final outcome = await _service.capture(
      simulate: simulate,
      activityState: _activityState,
      onProgress: (progress, trace) {
        if (!mounted) return;
        setState(() {
          _progress = progress;
          _trace = trace;
        });
      },
      onLiveHeartRate: (bpm) {
        if (!mounted) return;
        setState(() => _liveHeartRate = bpm);
      },
    );
    if (!mounted) return;
    if (outcome.isReading) {
      setState(() {
        _reading = outcome.reading;
        _phase = _Phase.done;
      });
    } else {
      setState(() {
        _rejectMessage =
            outcome.rejected?.retryInstruction ?? 'Try again.';
        _rejectDiagnostics = outcome.rejected?.diagnostics;
        _phase = _Phase.rejected;
      });
    }
  }

  Future<void> _saveReading() async {
    final reading = _reading;
    if (reading == null) return;
    await widget.state.addReading(reading);
    if (!mounted) return;
    HaiderToast.show(context, 'Reading saved', kind: HaiderStatusKind.success);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Measure')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(HaiderSpacing.s16),
          child: switch (_phase) {
            _Phase.idle => _idleBody(context),
            _Phase.capturing => _capturingBody(context),
            _Phase.done => _doneBody(context),
            _Phase.rejected => _rejectedBody(context),
            _Phase.noCamera => _idleBody(context),
          },
        ),
      ),
    );
  }

  Widget _idleBody(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: BeatingHeart(
            size: 120,
            beatsPerMinute: _liveHeartRate ?? 60,
          ),
        ),
        const SizedBox(height: HaiderSpacing.s24),
        const Text(
          'Place your fingertip gently on the rear camera lens.',
          style: HaiderText.title,
        ),
        const SizedBox(height: HaiderSpacing.s8),
        const Text(
          'The flash lights your finger so the camera can see your pulse. Hold the phone still for 20 seconds.',
          style: HaiderText.body,
        ),
        const SizedBox(height: HaiderSpacing.s8),
        const Text(
          'Before starting, check the flash on the back is actually lit — if it is off, the live light number during measurement will stay under 10 and the reading will fail.',
          style: HaiderText.body,
        ),
        const SizedBox(height: HaiderSpacing.s24),
        const Text('How are you right now?', style: HaiderText.section),
        const SizedBox(height: HaiderSpacing.s12),
        Wrap(
          spacing: HaiderSpacing.s8,
          children: [
            HaiderChoiceChip(
              label: 'Resting',
              selected: _activityState == ActivityState.resting,
              onSelected: (_) => setState(
                () => _activityState = ActivityState.resting,
              ),
            ),
            HaiderChoiceChip(
              label: 'After activity',
              selected: _activityState == ActivityState.postActivity,
              onSelected: (_) => setState(
                () => _activityState = ActivityState.postActivity,
              ),
            ),
          ],
        ),
        const Spacer(),
        if (_checkingCamera)
          const Center(child: CircularProgressIndicator())
        else if (!_cameraReady) ...[
          const Text(
            'Camera access is off or no camera was found. You can still run a simulated capture to see the full pipeline.',
            style: HaiderText.body,
          ),
          const SizedBox(height: HaiderSpacing.s12),
          HaiderButton.secondary(
            label: 'Allow camera access',
            onPressed: () async {
              await _service.requestCameraPermission();
              await _prepareCamera();
            },
          ),
        ],
        const SizedBox(height: HaiderSpacing.s16),
        HaiderButton(
          label: 'Start measurement',
          icon: Icons.favorite_rounded,
          onPressed: _cameraReady ? () => _start(simulate: false) : null,
        ),
        const SizedBox(height: HaiderSpacing.s12),
        HaiderButton.ghost(
          label: 'Simulate capture (no camera)',
          onPressed: () => _start(simulate: true),
        ),
        const SizedBox(height: HaiderSpacing.s8),
        const Text(
          'Estimate only — not a diagnostic device.',
          style: HaiderText.small,
          textAlign: TextAlign.center,
        ),
      ],
    );
  }

  Widget _capturingBody(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: BeatingHeart(
            size: 120,
            beatsPerMinute: _liveHeartRate ?? 72,
            mood: HeartMood.measuring,
          ),
        ),
        const SizedBox(height: HaiderSpacing.s24),
        LinearProgressIndicator(
          value: _progress,
          backgroundColor: context.haider.surfaceHigh,
          minHeight: 4,
        ),
        const SizedBox(height: HaiderSpacing.s8),
        Text(
          '${(_progress * 100).round()}% — hold still',
          style: HaiderText.small,
        ),
        const SizedBox(height: HaiderSpacing.s24),
        WaveformView(trace: _trace),
        const SizedBox(height: HaiderSpacing.s12),
        _liveMonitor(),
        const SizedBox(height: HaiderSpacing.s16),
        if (_liveHeartRate != null)
          HaiderStat(
            label: 'Heart rate (live)',
            value: '${_liveHeartRate!.round()} bpm',
            numeric: _liveHeartRate,
            format: (v) => '${v.round()} bpm',
          ),
        const Spacer(),
        const Text(
          'Keep your finger still on the lens. Moving or changing light will reject this reading.',
          style: HaiderText.body,
        ),
      ],
    );
  }

  /// Live monitor (2026-12-04): the raw numbers behind the waveform,
  /// updated every frame. The waveform above is auto-scaled to its
  /// own min–max, so a flat trace still *looks* wavy — these numbers
  /// are the truth: mean luminance, signal range, and whether a lit
  /// fingertip is actually detected. Mean < 10 is darkness (torch
  /// off / finger not over the flash); the capture aborts early on
  /// that instead of wasting 20 seconds.
  Widget _liveMonitor() {
    if (_trace.isEmpty) {
      return const Text(
        'Waiting for camera frames…',
        style: HaiderText.small,
      );
    }
    final mean =
        _trace.reduce((a, b) => a + b) / _trace.length;
    final range =
        _trace.reduce(math.max) - _trace.reduce(math.min);
    final state = luminanceState(mean, range);
    final isOk = state == LuminanceState.ok;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        HaiderBadge(
          label: isOk ? 'Finger detected' : 'No finger detected',
          kind: isOk
              ? HaiderStatusKind.success
              : HaiderStatusKind.warning,
          icon: isOk
              ? Icons.check_circle_rounded
              : Icons.warning_rounded,
        ),
        const SizedBox(height: HaiderSpacing.s8),
        Text(
          'Live light ${mean.toStringAsFixed(1)} · '
          'signal range ${range.toStringAsFixed(1)}',
          style: HaiderText.small,
        ),
        const SizedBox(height: HaiderSpacing.s4),
        Text(
          luminanceStatusLabel(state),
          style: HaiderText.small,
        ),
      ],
    );
  }

  Widget _doneBody(BuildContext context) {
    final reading = _reading!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: BeatingHeart(
            size: 120,
            beatsPerMinute: reading.heartRate,
            mood: HeartMood.happy,
          ),
        ),
        const SizedBox(height: HaiderSpacing.s24),
        HaiderCard(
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
                    label: reading.lowConfidence
                        ? 'Low confidence'
                        : 'High confidence',
                    kind: reading.lowConfidence
                        ? HaiderStatusKind.warning
                        : HaiderStatusKind.success,
                  ),
                ],
              ),
              const SizedBox(height: HaiderSpacing.s16),
              HaiderStat(
                label: 'Systolic estimate',
                value: '${reading.systolic.round()}',
                numeric: reading.systolic,
                format: (v) => v.round().toString(),
                hero: true,
              ),
              const SizedBox(height: HaiderSpacing.s16),
              Row(
                children: [
                  Expanded(
                    child: HaiderStat(
                      label: 'Diastolic estimate',
                      value: '${reading.diastolic.round()}',
                      numeric: reading.diastolic,
                      format: (v) => v.round().toString(),
                    ),
                  ),
                  Expanded(
                    child: HaiderStat(
                      label: 'Heart rate',
                      value: '${reading.heartRate.round()} bpm',
                      numeric: reading.heartRate,
                      format: (v) => '${v.round()} bpm',
                    ),
                  ),
                ],
              ),
              const SizedBox(height: HaiderSpacing.s12),
              Text(
                'Signal quality ${(reading.sqi * 100).round()}%  ·  '
                '${reading.state == ActivityState.resting ? 'Resting' : 'After activity'}',
                style: HaiderText.small,
              ),
            ],
          ),
        ),
        const SizedBox(height: HaiderSpacing.s16),
        const Text(
          'Estimate only — not a diagnostic device. Confirm with a cuff before acting on it.',
          style: HaiderText.body,
        ),
        const Spacer(),
        HaiderButton(
          label: 'Save reading',
          onPressed: _saveReading,
        ),
        const SizedBox(height: HaiderSpacing.s12),
        HaiderButton.ghost(
          label: 'Measure again',
          onPressed: () => setState(() => _phase = _Phase.idle),
        ),
      ],
    );
  }

  Widget _rejectedBody(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        HaiderErrorState(
          title: 'No reading this time',
          message: _rejectMessage,
          retryLabel: 'Try again',
          onRetry: () => setState(() => _phase = _Phase.idle),
        ),
        if (_rejectDiagnostics != null) ...[
          const SizedBox(height: HaiderSpacing.s16),
          SelectableText(
            _rejectDiagnostics!,
            style: HaiderText.small,
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }
}
