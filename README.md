# PulseCheck — Phone-Sensor Blood-Pressure Estimation

PulseCheck estimates blood pressure from a phone camera, using the
photoplethysmography (PPG) signal from a fingertip placed on the rear
camera lens with the flash on. On-device motion, light, and proximity
sensors score every capture before it is allowed to reach the model,
so a bad reading is withheld instead of shown as a number.

**Estimate only. This app is a trend and alert monitor, not a
diagnostic device.** It does not measure blood pressure, it does not
replace a validated cuff device, and its readings must never be used
to adjust medication or presented to a clinician as true blood
pressure values. Every reading screen in the app states "estimate".

## What it does

- Measures pulse from camera PPG: fingertip on the rear camera lens,
  torch on, mean frame luminance sampled at roughly 30 Hz over a
  20-second window.
- Estimates systolic and diastolic blood pressure from the PPG
  waveform, per user, after cuff calibration.
- Shows direction of change over days (14-day trend chart) and flags
  sudden deviations (a change of more than 15 mmHg against the 7-day
  median).
- Works with the sensors a phone actually has. No dedicated heart-rate,
  SpO2, or blood-pressure sensor is required — or present — on the
  target device (Tecno Camon 30 LOEWE, verified via CPU-Z: the sensor
  list contains accelerometer, gyroscope, magnetometer, ambient light,
  and proximity only).
- Light and dark themes (System / Light / Dark toggle in Settings,
  persisted on device, WCAG AA contrast in both themes).

## What it does not do

- It does not measure blood pressure directly. No phone sensor
  measures blood pressure; the number is an estimate derived from
  the PPG waveform.
- It does not measure blood sugar. Blood glucose has no phone-measurable
  signal; sugar tracking is out of scope for this app.
- It does not diagnose, treat, or monitor any condition, and it is not
  a medical device.

## How it works

Pipeline: capture → signal-quality gate → feature extraction →
two-layer model → confidence-gated output.

### 1. Signal capture

The rear camera records the fingertip PPG signal while the
accelerometer, gyroscope, ambient-light, and proximity sensors are
sampled in sync with the same window. On devices without a camera
(VM, emulator) the capture screen offers a simulated capture, which
plays a synthetic PPG waveform through the identical pipeline.

### 2. Signal Quality Index (SQI)

Every capture window is scored before it reaches the model, using
four sub-scores normalized to 0–1:

| Component | Signal | Weight |
|---|---|---|
| Motion | Inverse accelerometer + gyroscope variance | 0.35 |
| Contact | Proximity-sensor stability (finger coverage) | 0.20 |
| Light stability | Inverse ambient-light variance | 0.15 |
| Waveform periodicity | Autocorrelation of the PPG trace, plausible heart rate 40–180 bpm | 0.30 |

Gating rule:

- SQI ≥ 0.75 — reading accepted, shown with high confidence.
- 0.50 ≤ SQI < 0.75 — reading accepted, shown with a low-confidence flag.
- SQI < 0.5 — reading rejected. The UI shows a retry instruction
  ("Signal unstable — hold still and try again") and returns no number.

Missing sensors fall back to a neutral sub-score of 0.5 and are
reported as such.

### 3. Feature extraction

Per heartbeat cycle: systolic peak amplitude and timing, rise time
(foot-to-peak interval), dicrotic notch position and depth, pulse
width at half-amplitude, heart rate, and heart-rate variability
(SDNN), plus the SQI sub-scores. Beat-regularity gates prevent noise
from being scored as a pulse.

### 4. Two-layer model

1. **Population base model** — a linear regression from waveform
   features to a generic blood-pressure estimate.
2. **Per-user bias layer** — a least-squares slope + offset fitted from
   the user's own cuff-calibration pairs. This layer absorbs the
   finger, skin, and anatomy differences a population model cannot
   capture. Calibration data and the fitted correction are stored
   per user, on device only, and are never shared across users.

Output contract for every accepted reading:

```json
{
  "systolic": 128,
  "diastolic": 82,
  "confidence": 0.81,
  "sqi": 0.86,
  "state": "resting",
  "calibration_age_days": 9
}
```

`state` is `resting` or `post_activity`, from the activity sensors.
When SQI is below the reject threshold, no systolic/diastolic value
is returned at all — only a retry instruction.

## Calibration

1. **Onboarding** — the user takes 2–3 readings with a validated cuff
   device, each immediately followed by a phone capture under good SQI.
2. **Bias fit** — the per-user correction is fitted so the model output
   matches the cuff readings for this user.
3. **Active use** — readings run through the calibrated model, each
   carrying an estimate and a confidence interval.
4. **Drift detection** — the app tracks pulse-shape and heart-rate
   variability features over time. A significant shift (illness,
   medication change, weight change, or time elapsed since calibration)
   lowers the confidence score automatically.
5. **Recalibration prompt** — when drift crosses a threshold, or 21 days
   have passed since calibration, the app asks for a fresh 2–3 reading
   cuff calibration before showing high-confidence numbers again.

Without calibration, confidence is capped by design and estimates stay
low-confidence.

## Accuracy and limitations

Research on camera-PPG blood-pressure estimation reports a mean
systolic error of roughly **5–10 mmHg** under good capture conditions
(steady phone, stable lighting, correct finger placement). The
AAMI/ISO 81060-2 validation standard requires a mean error under
5 mmHg and a standard deviation under 8 mmHg across a representative
population; phone-camera models generally fail this bar, especially at
the high-blood-pressure end of the range, where error grows fastest.

Consequences for this system:

- Within-user **relative** error is smaller than absolute error, so
  trends over days are more trustworthy than any single reading.
- Accuracy depends on per-user calibration and degrades as calibration
  ages; recalibration is enforced, not optional.
- Motion, finger pressure, skin tone, temperature, and changing light
  all degrade the estimate. The SQI gate exists to reject those
  captures rather than report them.

**Current model status: placeholder.** The population base-model
coefficients in `lib/core/model.dart` are illustrative linear
coefficients fitted to no dataset. The pipeline runs end to end, but
the numbers are not a validated model. Before any accuracy claim, the
base model must be trained offline on public PPG/blood-pressure
datasets and validated against AAMI/ISO 81060-2. Field validation
against cuff readings on a small user group has not been done yet.
See `DATASETS.md` for candidate datasets.

## Project structure

```text
lib/
  main.dart                  entry point, theme + splash
  app_state.dart             readings + calibration state
  core/
    palette.dart             PulseCheck palette (deep plum / violet / orange)
    theme.dart               light + dark themes (Haider design kit)
    reading.dart             BpReading, output contract, calibration pairs
    ppg_signal.dart          real-phone PPG preprocessing (Butterworth
                             high-pass filtfilt) + rejection diagnostics
    sqi.dart                 Signal Quality Index + gating
    features.dart            per-beat feature extraction + synthetic PPG
    model.dart               population model (PLACEHOLDER) + bias layer
    calibration.dart         calibration state, drift, recalibration rules
  services/
    ppg_capture.dart         camera PPG + full pipeline + simulated mode
    sensor_sampler.dart      synchronized accel/gyro/light/proximity sampling
    platform_sensors.dart    light/proximity method + event channels
    reading_store.dart       persistence + trend helpers
  ui/
    widgets/                 beating heart, waveform view, trend chart
    screens/                 splash, home, capture, calibration, history, settings
android/app/src/main/kotlin/.../MainActivity.kt
  SensorManager light/proximity event channels
test/                        SQI, features, model, pipeline, calibration,
                             theme, widget tests
APP_BRIEF.md                 design research summary and screen list
DATASETS.md                  candidate public PPG/BP datasets for phase 4
```

## Tech stack

- Flutter 3.35.2, Dart 3.9 (`sdk: ^3.9.0`)
- `camera` — rear-camera PPG capture
- `sensors_plus` — accelerometer + gyroscope
- `shared_preferences` — readings, calibration, theme persistence
- `permission_handler` — camera permission
- `haider_ui` 0.4.0 — Haider design kit, fetched as a Git dependency
  from `github.com/haiider820/haider-design-kit` (`packages/haider_ui`),
  pinned to commit `df4170ec285a27ce8f761bb3fa7b1c59cf8ee5d6`.
  No local kit clone is needed; `flutter pub get` fetches it.

## Getting started

```powershell
flutter pub get
flutter run
```

Grant camera permission when asked. First run: complete the
calibration flow (Settings → Calibration) with a validated cuff —
2–3 pairs — or estimates stay low-confidence by design. Release APK:
`flutter build apk --release` (clean the `build/app/intermediates`
folders first if the build reuses stale output).

## Verification

Run on the VM with Flutter 3.35.2:

- `flutter analyze` — no issues found.
- `flutter test` — 42/42 passed (SQI scoring/gating, feature extraction
  on synthetic waveforms, bias-layer fit, reject-below-threshold,
  calibration/drift, pipeline output contract, widget smoke test,
  light/dark theme contrast, switching, and persistence, plus the
  realistic-phone regression tests below).
- APK build was not attempted on the VM (Gradle daemon IPC is broken
  in this sandbox); build on a PC.
- Phone fix, 2026-12-04: the first real-phone capture always ended
  in "No clear pulse found" even with correct finger placement. Root
  cause was peak finding on the raw luminance trace — DC ~150 plus
  slow drift dwarfed the ~1–2 unit pulse, so the peak threshold was
  set by the drift. Fixed with a 0.5 Hz Butterworth high-pass
  (zero-phase filtfilt) before peak finding / SQI periodicity, a
  locked exposure + focus with −1 exposure offset after the torch
  comes on, a 2-second warm-up discarded before the 20-second
  window, and rejection diagnostics (frames/fps, luminance
  mean/range/std, SQI sub-scores) on the rejection screen. Covered
  by `test/realistic_ppg_test.dart`: a DC-150 + ±8 drift + ~2-unit
  pulse trace now yields ~72 bpm and a reading, while a saturated
  flat 255 trace is still rejected — with diagnostics attached.
- Live-monitor + contact fix, 2026-12-04: the next phone test
  (mean 1.8, range 0.2, SQI 53%) showed the camera seeing darkness
  — no light at all — and contact stuck at 30% because the
  proximity sensor is on the *front* of the phone and can never see
  a finger on the rear camera. Contact now comes from the camera
  trace itself on real scale (lit + moving = contact, dark = 0,
  saturated = 0.2), proximity only as a fallback for normalised
  traces. The capture screen now shows a live monitor during
  measurement (Finger detected badge, live light mean + signal
  range, plain-language status), and a dark window aborts early
  after ~5 seconds with "No light is reaching the camera — check
  the torch is on and your fingertip covers the lens AND the
  flash" instead of wasting 20 seconds. The waveform view is
  auto-scaled, so it is labelled as such — the live numbers next
  to it are the truth.
- Torch hardening, 2026-12-04: the next phone test still showed
  darkness (mean 4.8, range 2.1, 601 frames, old "No clear pulse"
  message) — which proves that test ran the OLD build, because the
  fix above aborts a dark window after ~150 frames with the
  "No light" message. Two suspects in the camera setup were also
  removed: the manual -1.0 exposure offset (it can only darken the
  frame; auto-exposure settles then locks instead) and a possible
  torch reset when the image stream starts (the torch is now
  re-asserted right after the stream starts). The live monitor
  also starts showing the light level during the 2 s warm-up now,
  so placement can be fixed in the first seconds instead of after
  a 20 s rejection.

## License

Private project. All rights reserved.
