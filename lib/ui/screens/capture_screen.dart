/// Capture screen (hero screen — one living thing: the beating
/// heart, at the live heart rate while measuring).
///
/// One job: finger on the rear camera + flash for 20 seconds, hold
/// still. The live waveform, progress and heart rate are shown while
/// measuring. A finger on the lens always yields a number: a weak
/// window yields a weak-signal estimate, labelled as such — only a
/// window with no finger on the lens shows a retry prompt instead
/// of a number (2026-12-05).
library;

import 'package:flutter/material.dart';
import 'package:haider_ui/haider_ui.dart';

import 'package:share_plus/share_plus.dart';

import '../../app_state.dart';
import '../../core/ppg_signal.dart';
import '../../core/reading.dart';
import '../../services/ppg_capture.dart';
import '../../services/trace_export.dart';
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
  List<double> _rednessTrace = [];
  double? _liveHeartRate;
  double? _livePulseStrength;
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
      _rednessTrace = [];
      _liveHeartRate = null;
      _livePulseStrength = null;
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
      onLivePulseStrength: (strength) {
        if (!mounted) return;
        setState(() => _livePulseStrength = strength);
      },
      onLiveRedness: (redness) {
        if (!mounted) return;
        setState(() {
          _rednessTrace.add(redness);
          if (_rednessTrace.length > 300) _rednessTrace.removeAt(0);
        });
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
          'Keep your finger still on the lens for the best reading — a weak signal still shows an estimate.',
          style: HaiderText.body,
        ),
      ],
    );
  }

  /// Live monitor (2026-12-04): the raw numbers behind the waveform,
  /// updated every frame. The waveform above is auto-scaled to its
  /// own min–max, so a flat trace still *looks* wavy — these numbers
  /// are the truth: mean red-channel level, signal range, and whether
  /// a lit fingertip is actually detected. Mean < 10 is darkness (torch
  /// off / finger not over the flash); the capture aborts early on
  /// that instead of wasting 20 seconds.
  Widget _liveMonitor() {
    if (_trace.isEmpty) {
      return const Text(
        'Waiting for camera frames…',
        style: HaiderText.small,
      );
    }
    // The numbers come from the RECENT frames only (see
    // liveLightStats): the old badge averaged the whole rolling
    // trace, including the warm-up and any frames from before the
    // finger was placed, so it could say "No finger detected" for
    // seconds after the fingertip was already on the lens. The
    // badge, the status line and the numbers all read the same
    // recent window, so they can never disagree with each other.
    final light = liveLightStats(_trace, _rednessTrace);
    final mean = light.mean;
    final range = light.range;
    final state = luminanceState(mean, range);
    // The badge is about PRESENCE, not variation: a hard-pressed
    // finger is on the lens but gives a flat trace, and the old
    // badge called that "No finger detected" (phone bug,
    // 2026-12-04 19:19 PKT). And presence is light AND colour:
    // a TV screen is lit too, and the mean-only badge called it
    // a finger (phone bug, 2026-12-04 19:44 PKT). A real fingertip
    // backlit by the flash is red; a bright screen is not.
    final redness = light.redness;
    final isOk = fingerPresent(mean, redness);
    // The status line must agree with the badge: when the frame
    // is lit but not red, the finger is not on the lens at all —
    // say so, instead of the luminance line's "hold still".
    final statusLabel = !isOk && mean >= noLightMeanThreshold
        ? 'No fingertip on the lens — cover the lens and flash with your fingertip, not a bright screen'
        : luminanceStatusLabel(state);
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
          statusLabel,
          style: HaiderText.small,
        ),
        // Live pulse strength (2026-12-04): the same 0–1
        // autocorrelation the extractor gates on at 0.25, shown
        // every second once 4 s of data exists. A lit window can
        // still carry no pulse at all (finger pressed too hard, or
        // flash not on the finger) — this line shows that while
        // measuring, so pressure can be eased before the 20 s are
        // wasted instead of after.
        if (_livePulseStrength != null) ...[
          const SizedBox(height: HaiderSpacing.s4),
          Text(
            _pulseStrengthLabel(_livePulseStrength!),
            style: HaiderText.small,
          ),
        ],
      ],
    );
  }

  /// Plain-language live pulse strength.
  String _pulseStrengthLabel(double strength) {
    final pct = (strength * 100).round();
    if (strength >= 0.25) return 'Pulse signal $pct% — pulse found, hold still';
    if (strength >= 0.10) {
      return 'Pulse signal $pct% — pulse is weak, press more gently';
    }
    return 'Pulse signal $pct% — no pulse visible yet, press more gently and cover the flash too';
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
                    label: reading.isEstimate
                        ? 'Weak signal estimate'
                        : reading.lowConfidence
                            ? 'Low confidence'
                            : 'High confidence',
                    kind: reading.isEstimate || reading.lowConfidence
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
                    // No beats were found, so no heart rate was
                    // measured — the stored 72 is the neutral prior,
                    // never show it as a measured rate.
                    child: reading.isEstimate
                        ? const HaiderStat(
                            label: 'Heart rate',
                            value: '—',
                          )
                        : HaiderStat(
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
        if (reading.isEstimate)
          Text(
            reading.isPopulationAverage
                ? 'Weak signal — no pulse was found in this capture, so this is the population average, not a measurement of your blood pressure. Press more gently next time and keep the fingertip still.'
                : 'Weak signal — the pulse was too irregular to measure reliably, so this is a rough estimate from the weak signal, not a solid reading. Press more gently next time and keep the fingertip still.',
            style: HaiderText.body,
          ),
        if (reading.isEstimate) const SizedBox(height: HaiderSpacing.s16),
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

  /// Shares the raw capture trace as a CSV so Luna can see the
  /// actual waveform (drift? noise? a real pulse buried in it?)
  /// instead of guessing from one SQI number.
  Future<void> _shareTrace() async {
    final window = _service.lastWindow;
    final sqi = _service.lastSqi;
    if (window == null || sqi == null) {
      HaiderToast.show(context, 'No trace to share yet',
          kind: HaiderStatusKind.warning);
      return;
    }
    final path = await saveTraceCsv(window, sqi);
    if (!mounted) return;
    if (path == null) {
      HaiderToast.show(context, 'Could not save the trace',
          kind: HaiderStatusKind.danger);
      return;
    }
    await Share.shareXFiles(
      [XFile(path)],
      text: 'PulseCheck trace — rejected capture, '
          'SQI ${(sqi.combined * 100).round()}%',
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
        const SizedBox(height: HaiderSpacing.s24),
        HaiderButton.secondary(
          label: 'Share trace for diagnosis',
          onPressed: _shareTrace,
        ),
      ],
    );
  }
}
