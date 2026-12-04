# BP Estimation — APP_BRIEF.md

## 0. Research summary (Rule 10 — DESIGN.md)

Category: blood-pressure / heart-rate tracking apps. Sources read
2026-12-04 (store listings / roundups, not copied):

- solveit.dev — "10 Best Blood Pressure & Heart Rate Apps (2026)"
  <https://solveit.dev/blog/best-blood-pressure-and-heart-rate-apps> —
  top pick combines BP tracking with camera-based pulse; SmartBP logs
  BP + pulse + weight over time; InPulse measures HR by fingertip over
  the camera and journals BP/SpO2 manually; Instant Heart Rate uses
  camera + flash for pulse in seconds.
- wellthify.in — "Best Apps for High Blood Pressure (2026)"
  <https://wellthify.in/hypertension/apps-for-high-blood-pressure/> —
  Samsung Health Monitor is the only mainstream FDA-cleared PPG BP app
  (Galaxy Watch only, PPG + mandatory cuff calibration); Withings /
  Qardio / OMRON connect pair a validated cuff over Bluetooth and show
  trends; no mainstream Apple Watch BP clearance as of mid-2026.
- appaloma.com — "Heart rate monitor apps in 2026"
  <https://www.appaloma.com/research/heart-rate-camera-monitor> —
  93 camera-pulse apps; the shared pattern is camera pulse + vitals
  journal (BP log, sugar log, reminders, PDF for the doctor); the
  one-star reviews of all twelve leaders share one word, repeated
  378 times: "blood pressure" — users are angry when BP is presented
  as a real measurement and it is wrong.
- cardilog.app — "Best Free Blood Pressure Apps 2026"
  <https://www.cardilog.app/blog/best-blood-pressure-apps> — "Most
  fingertip apps are not reliable. Face-scan apps that are calibrated
  against a cuff, and recalibrated from time to time, can come close.
  A validated upper-arm cuff remains the measurement for any reading
  you or your doctor will act on."

What is common in 3+ apps (adopt): one-tap camera pulse capture,
BP/pulse journal, trend charts over days/weeks, reminders,
calibration against a cuff, PDF/doctor sharing.

What we deliberately do NOT adopt: presenting a camera BP number as a
measurement. The 1-star-review pattern above is the lesson — our
differentiator is honesty: SQI-gated capture (bad signal = retry, never
a number), "estimate" on every reading screen, per-user calibration
with drift/recalibration prompts, and trend-first UI.

Nothing copied: no logo, mascot, layout, copy or brand colours from
any of these apps.

## 1. App ka kaam — 1 line

Camera PPG se pulse measure karo, usi signal se BP ka trend estimate
dikhao — cuff calibration ke saath, aur kharab signal par number ki
jagah dobara try karne ko kaho.

## 2. Personality — 3 lafz

Calm, honest, bharosemand.

## 3. Palette (HaiderApp ke 4 apps se alag)

- Dark background: `#171022` (deep plum — health, calm, raat jaisa)
- Primary: `#C084FC` (soft violet — dil ki dhadkan, 4.5+ on bg)
- Accent: `#FB923C` (warm orange — alert / energy, 4.5+ on bg)
- Status colours: kit standard (`#4ADE80` / `#FBBF24` / `#FB7185`).

## 4. Zinda cheez (Rule 9)

Apni banai hui: **dhadakta dil** — `CustomPainter` heart that beats.
Splash aur capture screen par ek hi zinda cheez: idle mein halki
dhadkan, capture ke waqt live pulse rate par dhadakta hai, reading
milne par ek khushi wali bounce, signal kharab ho to slow/waiting.
Work screens (dashboard, history, calibration) par koi zinda cheez
nahi — kaam hi hero hai. Koi starter Rive file copy nahi ki.

## 5. Screens ki list

| Screen | Hero / Work | Ek kaam | Ek primary button |
|---|---|---|---|
| Splash | Hero | App khulna, ready hona | (koi button nahi — auto) |
| Home / dashboard | Work | Latest estimate + trend + alert | "Measure now" |
| Capture | Hero | Ungli camera par, pulse + BP estimate | "Start measurement" / retry |
| Calibration | Work | Cuff readings jorna (2–3 pairs) | "Save calibration" |
| History | Work | Saari readings, confidence ke saath | (row tap = detail) |
| Settings / About | Work | Accuracy limits, credits, data clear | "Clear my data" (danger) |

## 6. Hero number

Home screen: **latest systolic estimate** (40 sp, tabular) — hamesha
"estimate" label aur confidence badge ke saath.
