# Phase 4 — population base model: public PPG/BP datasets

Research note prepared 2026-12-04 (15:40 PKT) for the BP Estimation app
(`~/workspace/bp-estimation`). The app's `lib/core/model.dart` currently uses
illustrative coefficients fitted to no dataset; this note lists the real
datasets that can train the population base model (plan §5, roadmap phase 4).

## Recommendation order

### 1. PPG-BP Database — Liang et al. 2018 (start here)
- **What:** 219 subjects, 657 fingertip PPG segments (3 × 2.1 s each, 1 kHz,
  infrared probe) + one Omron HEM-7201 upper-arm cuff reading per subject.
  Ages 20–89, includes normotension, prehypertension, stage I/II
  hypertension, diabetes, cerebral infarction.
- **Why first:** the only set with **cuff readings paired to fingertip PPG**
  — the same pairing the app's own calibration flow collects. No access
  agreement, licence **CC0 1.0**.
- **Get it:** Figshare, title "PPG-BP Database" (paper: Sci Data 2018,
  doi:10.1038/sdata.2018.20 — https://pmc.ncbi.nlm.nih.gov/articles/PMC5827692/).
- **Honest limits:** 2.1 s segments hold only ~2–3 beats, so per-beat features
  (rise time, dicrotic notch, pulse width) are extractable but window HRV is
  not; one BP value per subject, so it cannot validate continuous tracking.
  Infrared fingertip probe, not a phone camera — expect a domain gap to the
  app's camera PPG; treat fitted coefficients as a starting point and rely on
  the per-user bias layer.

### 2. PulseDB v2.0 (best benchmark, use for validation)
- **What:** 5,245,454 high-quality 10 s segments of ECG + PPG + arterial-line
  ABP from 5,361 subjects (MIMIC-III matched subset + VitalDB), with
  demographics and characteristic points. Ships fixed **calibration-based
  and calibration-free** train/test splits — exactly the app's two modes
  (with vs without cuff calibration).
- **Get it:** open download links (Box / Google Drive / OneDrive) in the
  GitHub README; comparison page: https://chatppg.com/research/topics/best-ppg-datasets-blood-pressure
- **Licence:** split by folder — MIMIC part ODbL 1.0, VitalDB part CC BY-NC-SA 4.0.
- **Why second, not first:** reference is invasive arterial-line ABP, not a
  cuff — great for benchmarking the waveform→BP mapping, less direct for
  the cuff-calibrated product path.

### 3. UCI Cuff-Less Blood Pressure Estimation (dataset 340, Kachuee 2015)
- **What:** PPG + ABP + ECG at 125 Hz, sourced from MIMIC-II. The classic
  small benchmark (422 citations).
- **Get it:** https://archive.ics.uci.edu/dataset/340/cuff+less+blood+pressure+estimation — licence CC BY 4.0, open.
- **Use:** quick sanity-check training set; small and old, do not rely on it alone.

### 4. VitalDB (scale, with a population caveat)
- **What:** 6,388 non-cardiac surgery cases, Seoul National University
  Hospital, PPG + ABP waveforms at 100 Hz (up to 12 waveform tracks per case).
- **Get it:** https://vitaldb.net/dataset/ — PhysioNet release CC BY 4.0,
  open; `vitaldb` Python package loads cases directly.
- **Caveat (from the Nature Sci Data paper):** intraoperative patients under
  anaesthesia, single institution, single race — algorithms trained only on
  this overfit to that population. Use as a second validation source, not
  the sole training set.

## Skip for now
- **MIMIC-III Waveform directly:** needs PhysioNet credentialed access
  (CITI training + approval). PulseDB already packages the matched subset,
  so there is no reason to go through credentialing for phase 4.

## How this maps to the app's features
- Rise time, dicrotic notch, pulse width, systolic peak: extractable from
  PPG-BP (1 kHz) and PulseDB (125 Hz) alike.
- HR / HRV over a window: needs the 10 s PulseDB segments; PPG-BP's 2.1 s
  windows are too short.
- SQI sub-scores (motion/contact/light/periodicity): none of these datasets
  carry phone motion/light/proximity channels — SQI weights must be tuned
  from the app's own on-device captures, not from public data.

## Suggested phase-4 sequence
1. Fit the population linear model on PPG-BP (cuff truth, closest to product).
2. Validate the same features on PulseDB's calibration-free split; report
   mean error / std vs the AAMI bar (mean < 5 mmHg, std < 8 mmHg).
3. Keep the per-user bias layer as the product's real accuracy mechanism —
   no public dataset replaces a user's own cuff pairs.
