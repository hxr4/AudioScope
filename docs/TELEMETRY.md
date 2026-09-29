# AudioScope Telemetry Protocol v1

Copyright © 2026 Harinarayanan R. All rights reserved.

AudioScope accepts machine-readable playback telemetry from applications that know
more about their own audio than Core Audio can see — decoder format, internal mix
rate, resampling. Forge is the first producer. AudioScope never scrapes UI.

## Transport

| Item | Value |
| --- | --- |
| Socket | `~/Library/Application Support/AudioScope/telemetry.sock` |
| Type | Unix domain socket, `SOCK_STREAM` |
| Permissions | `0600`; connections from other user IDs are closed immediately |
| Framing | One JSON object per line, UTF-8, terminated by `\n` |
| Max line | 64 KiB; longer lines are discarded |
| Direction | Producer → AudioScope only |

AudioScope records the peer PID (`LOCAL_PEERPID`) so a producer can be matched to
its Core Audio process object even if it does not send `pid`.

Keep the connection open while media is active. When the connection closes, every
stream the producer reported is removed. If a producer goes quiet for 30 s while
reporting `playing`, AudioScope marks the stream state as unknown.

## Message types

| `type` | Meaning |
| --- | --- |
| `hello` | Optional. Announces `producer`, `version`, `pid`. |
| `telemetry` | Default when `type` is omitted. Upserts one stream. |
| `ended` | The stream identified by `stream` stopped and should be removed. |
| `bye` | Removes every stream from this producer. |

## Fields

All fields are optional except that a useful `telemetry` message needs at least one
of them. Numbers may be JSON numbers or numeric strings. Omit what you do not know;
AudioScope shows omitted values as UNKNOWN and never guesses them.

| Field | Type | Meaning |
| --- | --- | --- |
| `v` | int | Protocol version, `1` |
| `producer` | string | Producer name, default `forge` |
| `version` | string | Producer version |
| `pid` | int | Process that renders the audio |
| `stream` / `tabId` | string | Stable identifier for this stream, default `default` |
| `source` | string | Service, e.g. `youtube`, `soundcloud` |
| `url` | string | Page URL |
| `title`, `artist`, `album` | string | Metadata |
| `playbackState` | string | `playing`, `paused`, `stopped` |
| `position`, `duration` | seconds | Playback position and length |
| `codec` | string | Decoder codec, e.g. `opus`, `aac` |
| `container` | string | e.g. `webm`, `mp4` |
| `bitrate` | bits/s | Stream bitrate as known to the decoder |
| `sampleRate` / `codecRate` | Hz | Decoded stream sample rate |
| `mixRate` | Hz | Rate of the producer's internal mixer / output stream |
| `channels` | int | Decoded channel count |
| `bitDepth` | int | Decoded or output bit depth |
| `outputDevice` | string | Device name the producer believes it is using |
| `outputDeviceUID` | string | Core Audio device UID |
| `deviceRate` | Hz | Device rate as seen by the producer |
| `transport` | string | e.g. `usb` |
| `resampling` | object, bool or string | `{"from":48000,"to":44100,"stage":"decoder→mixer"}` |

Every field is shown with provenance `DIRECT` and source `Forge telemetry bridge`.
AudioScope cross-checks `deviceRate` against the HAL and flags disagreements.

## Example

```json
{"v":1,"type":"telemetry","producer":"forge","version":"1.2.0","stream":"tab-12","source":"youtube","url":"https://www.youtube.com/watch?v=…","codec":"opus","container":"webm","bitrate":515000,"sampleRate":48000,"mixRate":44100,"channels":2,"title":"Garaj Garaj","artist":"Ritwik · Shreya","playbackState":"playing","position":42.1,"duration":241.0}
```

## Quick test from a shell

```sh
(printf '%s\n' '{"v":1,"producer":"forge","stream":"test","source":"youtube","codec":"opus","sampleRate":48000,"mixRate":44100,"channels":2,"title":"Bridge test","playbackState":"playing"}'; sleep 30) \
  | nc -U "$HOME/Library/Application Support/AudioScope/telemetry.sock"
```

## Reference emitter (Swift)

```swift
import Foundation

final class AudioScopeEmitter {
    private var fd: Int32 = -1
    private let path = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/AudioScope/telemetry.sock").path

    func send(_ message: [String: Any]) {
        if fd < 0 { connect() }
        guard fd >= 0, var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(0x0A)
        let written = data.withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
        if written < 0 { close(fd); fd = -1 }
    }

    private func connect() {
        let s = socket(AF_UNIX, SOCK_STREAM, 0)
        guard s >= 0 else { return }
        var one: Int32 = 1
        setsockopt(s, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes.prefix(raw.count - 1))
            raw[min(bytes.count, raw.count - 1)] = 0
        }
        let ok = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(s, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) == 0
            }
        }
        if ok { fd = s } else { close(s) }
    }
}
```

Send from the browser process (not a renderer) so `LOCAL_PEERPID` matches the
process that Core Audio reports; if audio is rendered by a helper, include its
`pid` explicitly.
