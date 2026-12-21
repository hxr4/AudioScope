# AudioScope

Follow audio from a macOS app through Core Audio to the output device. Inspect a single process, trace sample rates and check the evidence behind each reading.

[Build and run](#build-and-run) · [Screens](#screens) · [How readings are labeled](#provenance)

## Where did the sample rate change?

![Signal-path test fixture with a 44.1 kHz source, unknown app rate, 48 kHz mix and 48 kHz DAC](docs/signal-path.svg)

In this [test fixture](Tests/AudioScopeTests/SignalPathTests.swift), the source and mix disagree. Can we blame the app? Its rate is missing, so AudioScope leaves both adjacent steps **unknown**.

- **What we know** — the mix and DAC both report 48 kHz. That tells us the rate stayed the same across that step. The samples themselves could still have changed.
- **What would settle it** — a reading from the same stream at the app boundary. A 44.1 kHz reading would put the change between the app and mix. A 48 kHz reading would put it earlier.

Run `swift test --filter SignalPathTests` on macOS with Xcode to check these rules.

Copyright © 2026 Harinarayanan R. All rights reserved. See [LICENSE](LICENSE).

## Requirements

- macOS 14.2 or later (Core Audio process taps), Apple Silicon
- Swift 5.10+ toolchain (Xcode or Command Line Tools)

## Build and run

```sh
scripts/bundle.sh --open
```

This builds a release binary with SwiftPM, assembles `build/AudioScope.app`, signs it
ad hoc with the entitlements in `Resources/`, and launches it. Set `SIGN_IDENTITY` to a
stable certificate name to stop macOS re-asking for permissions after every rebuild.

`swift test` runs the DSP, musical-analysis, evidence and signal-path tests (requires Xcode for XCTest).
`AUDIOSCOPE_HARDWARE_TESTS=1 swift test --filter HardwareRateTests` additionally switches the
default output through 44.1, 48 and 96 kHz where supported, checks each HAL read-back and
restores the original rate.

On first launch macOS asks for:

| Permission | Why |
| --- | --- |
| Screen & System Audio Recording (audio only) | The process tap that feeds the analyser |
| Automation → Music / Spotify / Safari / Brave | Now Playing queries; each is asked only when that app is running |

## Screens

| Screen | Contents |
| --- | --- |
| Dashboard | Signal path with rates per stage, live spectrum, levels and loudness, spectrogram, 1/3 octave, goniometer, device and clock, music summary, now playing, clients, events, observability |
| Trace | The signature view: SOURCE → DECODER → APPLICATION MIX → CORE AUDIO → OUTPUT DEVICE → TRANSPORT → DAC → ANALOG, with per-field provenance, transformations and the transparency checklist |
| Device | Audio MIDI-style inspector and verified control of sample rate, physical format and default output, showing requested and applied values with HAL read-back |
| Signal | Linear FFT, log spectrum, octave, 1/3 octave, spectrogram, goniometer and waveform from one averaged spectrum, with full metering |
| Music | Performance timeline (F0, vibrato, level, register, events), observed range, pitch distribution, vibrato, measurements, events, harmonics, formants, per-stem workspaces and the evidence inspector |
| Sources | Every now-playing provider, every Core Audio client, the Forge telemetry bridge |
| Sessions | Recorded sessions with summaries, a loudness/peak timeline and the event timeline |
| Event Log | Filterable log of observed events |

A menu bar item shows the device rate and depth, the traced source and any flagged
transformation.

## Provenance

Every value carries a source, method, timestamp and one of five confidence levels,
shown as a tag and explained on hover:

| Tag | Meaning |
| --- | --- |
| MEASURED | Read directly from Core Audio, the driver, or the source application |
| DERIVED | Calculated from captured PCM or from direct values |
| INFERRED | Deduced by correlating observations; evidence, not proof |
| UNKNOWN | Could not be observed reliably |
| NOT OBSERVABLE | Outside anything software on the Mac can see |

Musical-analysis values additionally carry an evidence record: algorithm, input, time
window, valid frames, thresholds, the factors behind the score and the limitations. A score
is shown only when it was calculated; otherwise the value reads LOW EVIDENCE, INSUFFICIENT
DATA or NOT OBSERVABLE. See [docs/EVIDENCE.md](docs/EVIDENCE.md).

A rate conversion is reported only when both rates describe the same stream on the
same path. Bit-perfect playback is never claimed; the Trace view lists the necessary
preconditions and marks the verdict as not verifiable.

## Architecture

```
Sources/ASRing            lock-free SPSC float ring (C11 atomics) between the I/O block and the analyser
Sources/AudioScope
  App/                    entry point, AppModel wiring
  CoreAudio/              HAL property access, device snapshots, listeners, verified control, process clients
  Capture/                process tap + private aggregate device, capture controller
  DSP/                    FFT, log and linear grids, octave bands, levels, true peak, BS.1770 loudness, spectrogram, bandwidth
  MusicalAnalysis/        stem separation, YIN pitch, notes and vibrato, harmonics, formants, vocal analysis, stem character, occupancy
  NowPlaying/             Music, Spotify, Safari/Brave probes, telemetry bridge, hub
  Pipeline/               stage/transformation model and the evidence rules that build it
  Sessions/               event log, session recording and history
  Models/                 provenance, formats, events, now playing, analysis snapshots
  UI/                     SwiftUI screens and components
```

Real-time path: the tap's I/O block copies samples into the ring without locking or
allocating. A 30 Hz timer on a dedicated queue drains the ring, runs every analyser
with vDSP, renders the spectrogram image and publishes one snapshot to the main
thread. Device, stream and process state is event-driven through HAL property
listeners; Music and Spotify through their distributed notifications.

## Scope decisions

Kept, and extended where it made the tool more honest or more useful:

- Latency (device + safety offset + stream), clock source, hog mode, data source and jack state in the inspector
- Per-process taps: any Core Audio client can be analysed on its own from Sources or the Signal toolbar
- ITU-R BS.1770-4 momentary, short-term, integrated loudness and EBU loudness range; 4× oversampled true peak
- Overs above 0 dBFS in the float mix (they clip at integer conversion) separated from flat-topped runs baked into the source
- Content-bandwidth estimation, used only as INFERRED evidence of upsampled or lossy-encoded material
- Producer/HAL consistency check for bridge telemetry
- Transparency preconditions instead of a bit-perfect verdict

Deliberately left out:

- Waterfall view and separate spectrum-bar view: they duplicate the spectrogram and octave bands
- Separate peak-to-RMS metric: identical to crest factor
- Per-source live level bars for every client: each would need its own tap and aggregate device; one client at a time can be analysed instead
- Per-client stream formats: Core Audio does not expose them, so none are shown
- MediaRemote: restricted to entitled Apple processes since macOS 15.4
- Album artwork: technical data stays the focus
- Automatic device-rate switching to match the source: format changes stay deliberate
- Hog-mode control and volume control: observation tool, not a player
- AI features and decorative animation
- Singer ratings, quality scores, genre, training or sex/gender labels: acoustic measurements describe a recording, not a person

## Telemetry bridge

Producers such as Forge push newline-delimited JSON over a same-user Unix socket.
The protocol and a reference Swift emitter are in [docs/TELEMETRY.md](docs/TELEMETRY.md).
