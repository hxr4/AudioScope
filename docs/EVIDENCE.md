# Evidence model

Copyright © 2026 Harinarayanan R. All rights reserved.

Every musical-analysis value in AudioScope is published with an `Evidence` record. The
record states how the value was obtained and how much material supports it. It never
states how "good" a recording or a performance is.

## Provenance

| Label | Meaning |
| --- | --- |
| MEASURED | Read directly from Core Audio, a driver or the source application |
| DERIVED | Calculated from captured PCM |
| INFERRED | Depends on a model or rule that can be wrong: estimated stems, register indicators, profiles, masking |
| UNKNOWN | Not enough material, or the input could not be observed |
| NOT OBSERVABLE | Outside what the signal can reveal, for example formants above a 350 Hz median F0 |

## Score

A score exists only for DERIVED and INFERRED values, only when the sample count reaches the
stated minimum, and only when at least one factor was computed. It is the geometric mean of
the factors, each clamped to 0…1, so one weak factor pulls the score down.

| Grade | Score |
| --- | --- |
| STRONG | ≥ 0.75 |
| MODERATE | ≥ 0.50 |
| LOW EVIDENCE | < 0.50 |
| INSUFFICIENT DATA | below the minimum sample count, or no factors |

Factors in use:

| Factor | Mapping |
| --- | --- |
| Valid frames | 1 − exp(−n / target) |
| Voiced coverage | voiced share / 0.30 |
| Pitch confidence | (mean YIN confidence − 0.70) / 0.30 |
| Harmonic clarity | (median HNR − 3 dB) / 17 dB |
| Stem mask clarity | Σ m²P / Σ mP over all hops (energy-weighted soft-mask value) |
| Temporal coverage | observed seconds / target seconds |
| Consistency | 1 − |first half − second half| / scale |
| Threshold margin | 0.5 + (value / threshold − 1) |

The regression test `EvidenceTests` fails if any path produces a score without calculated
factors or with too few samples.

## Observed range

| State | Rule |
| --- | --- |
| DETECTED | 0.5th and 99.5th percentile of voiced frames |
| SUSTAINED | lowest and highest note held ≥ 0.3 s with mean confidence ≥ 0.85 |
| CONFIRMED | a sustained note repeated within ±1 semitone in ≥ 2 notes, or one note held ≥ 1 s with confidence ≥ 0.9 |

The range describes the recording, not the singer.

## Vibrato

Measured per note of ≥ 0.5 s on the F0 contour with its 170 ms moving average removed:
rate 3–9 Hz by autocorrelation, regularity ≥ 0.45, depth (√2 × RMS) ≥ 15 cents. Notes with
mean confidence below 0.85 or any frame-to-frame jump above one semitone are rejected and
counted. The live window covers the last 4 s and reports NO VOICED MATERIAL, NO NOTE ≥ 0.5 s,
PITCH TRACKING UNSTABLE, NOT DETECTED or DETECTED; the track aggregate is kept separately.

## Harmonics

Each harmonic is measured at k·F0 and expressed in dB relative to the fundamental of the
same frame, then averaged in dB. Richness is the power of H2–H8 relative to F0, decay is the
regression slope in dB per harmonic, odd/even is the power ratio of odd to even harmonics
above F0, density counts harmonics within 20 dB of the strongest.

## Events

Evaluated after 15 s of voiced audio on notes of ≥ 150 ms with confidence ≥ 0.85.

| Event | Threshold |
| --- | --- |
| RAPID PITCH TRANSITION | ≥ 3 semitones within 60 ms |
| LARGE PITCH INTERVAL | ≥ 7 semitones within 250 ms |
| SUSTAINED HIGH / LOW NOTE | held ≥ 1 s at or beyond P90 / P10 |
| EXTREME PITCH EXCURSION | span ≥ 12 semitones between notes starting within 1 s |
| HIGH VIBRATO | validated vibrato above 7 Hz or ±100 cents |
| LARGE DYNAMIC INCREASE / DECREASE | ≥ 12 dB within 0.5 s, ≥ 80 % voiced across the span and its smoothing window, louder side ≥ −45 dBFS, new level held within 6 dB for 0.5 s |
| REGISTER TRANSITION | dominant indicator changes between notes ≥ 0.3 s (INFERRED) |

Each event records time, duration, pitch before and after, interval, rate, peak level,
threshold and evidence.

## Stems

Stems come from DSP separation (harmonic/percussive median filtering with centre
extraction) and are labelled ESTIMATED STEM · DSP separation · Confidence limited. A
separator registered through `StemSeparatorRegistry` reports its kind, model and version,
which the Music screen shows in place of the DSP label.
