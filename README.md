# PulseCheck — Phone-Sensor BP Estimation

Trend-monitoring blood-pressure estimation from camera PPG, fused
with on-device motion / light / proximity sensors and gated by a
Signal Quality Index. **Estimate only — not a diagnostic device.**

## What is real vs placeholder

| Part | Status |
|---|---|
| Rear-camera PPG capture (finger on lens + torch, mean Y-plane luminance per frame) | Real — `camera` package, `lib/services/ppg_capture.dart` |
| Accelerometer + gyroscope sampling (`sensors_plus`) | Real |
| Ambient light + proximity via Android `SensorManager` method/event channels (`MainActivity.kt` ↔ `lib/services/platform_sensors.dart`) | Real on Android; degrades gracefully (neutral SQI sub-score) where absent |
| SQI pipeline (motion / contact / light / periodicity, weights 0.35 / 0.20 / 0.15 / 0.30, gates ≥0.75 / 0.5–0.75 / <0.5) | Real, unit-tested |
| Feature extraction (peaks, rise time, dicrotic notch, pulse width, HR, HRV/SDNN) | Real, unit-tested on synthetic waveforms |
| Per-user bias layer (least-squares slope + offset from cuff pairs, stored on-device) | Real, unit-tested |
| Calibration flow, drift detection, recalibration prompts (21 days / drift threshold) | Real |
| Trend chart, sudden-change alert, history, settings | Real |
| **Population base model** | **PLACEHOLDER** — illustrative linear coefficients in `lib/core/model.dart`, fitted to no dataset. The pipeline runs end-to-end, but the numbers are not a validated model. A production model must be trained offline on public PPG/BP datasets and validated against AAMI/ISO 81060-2 before any accuracy claim. |
| Field validation (phase 8) | Not done — needs a small user group with cuff readings. |
| Simulated capture | On devices without a camera (VM, emulator) the capture screen offers "Simulate capture", which plays a synthetic PPG waveform through the identical pipeline. |

## Accuracy limits (read before using)

Research on camera-PPG BP estimation reports a mean systolic error of
roughly **5–10 mmHg** under good capture conditions. The AAMI/ISO
81060-2 standard requires mean error < 5 mmHg and SD < 8 mmHg —
phone-camera models generally fail this bar, especially at high BP.
This app is therefore a **trend and alert monitor**: it shows the
direction of change over days and flags sudden deviations; it never
adjusts medication dosing and never asserts a reading to a clinician
as a true BP value. Every reading screen says "estimate".

## How to run (Haider's PC)

```powershell
cd D:\My Projects\bp-estimation   # or wherever the project is pulled
flutter pub get
flutter run                        # phone must be connected
```

- Flutter SDK 3.35.2, Dart 3.9.0 (`pubspec.yaml` uses `sdk: ^3.9.0`).
- Grant camera permission when asked; the capture needs the rear
  camera + flash. First run: do the calibration flow (Settings →
  Calibration) with a validated cuff — 2–3 pairs — or estimates stay
  low-confidence by design.
- Build a release APK (after a clean, as always):
  `flutter build apk --release`

## Project layout

```text
lib/
  main.dart                  entry — Haider theme + splash
  app_state.dart             readings + calibration state (ChangeNotifier)
  core/
    palette.dart             PulseCheck palette (deep plum / violet / orange)
    reading.dart             BpReading, output contract, calibration pairs
    sqi.dart                 Signal Quality Index + gating
    features.dart            per-beat feature extraction + synthetic PPG
    model.dart               population model (PLACEHOLDER) + bias layer
    calibration.dart         calibration state, drift, recalibration rules
  services/
    ppg_capture.dart         camera PPG + full pipeline + simulated mode
    sensor_sampler.dart      synchronized accel/gyro/light/proximity sampling
    platform_sensors.dart    light/proximity method + event channels
    reading_store.dart       SharedPreferences persistence + trend helpers
  ui/
    widgets/                 beating_heart (living thing), waveform, trend chart
    screens/                 splash, home, capture, calibration, history, settings
android/app/src/main/kotlin/.../MainActivity.kt
  SensorManager light/proximity event channels
```

## Design

Built from the Haider design kit (`packages/haider_ui`): dark theme
by default, light theme available — same plum/violet/orange identity,
System / Light / Dark toggle in Settings (saved on the phone, applied
on launch). Plus Jakarta Sans, spacing scale 4/8/12/16/24/32/48, one
primary + one accent, surfaces + hairlines (no shadows/gradients). The
living thing is an app-made beating heart (`CustomPainter`) — idle at
60 bpm, live HR during capture, happy bounce on a good reading. See
`APP_BRIEF.md` for the research summary and screen list.

## Verification (VM, Flutter 3.35.2)

- `flutter analyze` — **No issues found**
- `flutter test` — **33/33 passed** (SQI scoring/gating, feature
  extraction on synthetic waveforms, bias-layer fit, reject-below-
  threshold, calibration/drift, pipeline contract, widget smoke test,
  light/dark theme contrast + switching + persistence)
- APK build was **not** attempted on the VM (Gradle daemon IPC is
  broken in this sandbox) — build on the PC.
- Screenshot loop (RECIPES.md §6) still open: check the screens on a
  real phone before calling the UI done.
