# AudioScope

Native macOS audio observability. AudioScope shows what can actually be observed
about audio between the source application, Core Audio and the output device, and
says plainly what cannot.

> What is happening to my audio? — not what anyone believes is happening to it.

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

`swift test` runs the DSP and parser tests (requires Xcode for XCTest).

On first launch macOS asks for:

| Permission | Why |
| --- | --- |
| Screen & System Audio Recording (audio only) | The process tap that feeds the analyser |
| Automation → Music / Spotify / Safari / Brave | Now Playing queries; each is asked only when that app is running |

## Screens

| Screen | Contents |
| --- | --- |
| Dashboard | Now playing, active Core Audio clients, levels and loudness, device summary, observability matrix, path strip, spectrum, recent events |
| Trace | The signature view: SOURCE → DECODER → APPLICATION MIX → CORE AUDIO → OUTPUT DEVICE → TRANSPORT → DAC → ANALOG, with per-field provenance, transformations and the transparency checklist |
| Device | Audio MIDI-style inspector and verified control of sample rate, physical format and default output |
| Signal | FFT, spectrogram, waveform, octave bands, goniometer and correlation, with full metering |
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
| DIRECT | Reported by Core Audio, the driver, or the source application |
| DERIVED | Calculated from captured PCM or from direct values |
| INFERRED | Deduced by correlating observations; evidence, not proof |
| UNKNOWN | Could not be observed reliably |
| NOT OBSERVABLE | Outside anything software on the Mac can see |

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
  DSP/                    FFT, log grid, octave bands, levels, true peak, BS.1770 loudness, spectrogram, bandwidth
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

## Telemetry bridge

Producers such as Forge push newline-delimited JSON over a same-user Unix socket.
The protocol and a reference Swift emitter are in [docs/TELEMETRY.md](docs/TELEMETRY.md).
