// Copyright © 2026 Harinarayanan R. All rights reserved.

import Darwin
import Foundation
import Observation

struct TelemetryMessage {
    var type: String
    var producer: String
    var producerVersion: String?
    var pid: pid_t?
    var stream: String
    var source: String?
    var url: String?
    var title: String?
    var artist: String?
    var album: String?
    var playbackState: String?
    var position: Double?
    var duration: Double?
    var codec: String?
    var container: String?
    var bitrate: Double?
    var sampleRate: Double?
    var mixRate: Double?
    var channels: Int?
    var bitDepth: Int?
    var outputDevice: String?
    var outputDeviceUID: String?
    var deviceRate: Double?
    var transport: String?
    var resampling: String?

    init?(json: [String: Any], peerPID: pid_t?) {
        func string(_ key: String) -> String? {
            if let s = json[key] as? String, !s.isEmpty { return s }
            if let n = json[key] as? NSNumber { return n.stringValue }
            return nil
        }
        func number(_ key: String) -> Double? {
            if let n = json[key] as? NSNumber { return n.doubleValue }
            if let s = json[key] as? String { return Double(s) }
            return nil
        }
        type = string("type") ?? "telemetry"
        producer = string("producer") ?? "forge"
        producerVersion = string("version")
        pid = number("pid").map { pid_t($0) } ?? peerPID
        stream = string("stream") ?? string("tabId") ?? "default"
        source = string("source")
        url = string("url")
        title = string("title")
        artist = string("artist")
        album = string("album")
        playbackState = string("playbackState") ?? string("state")
        position = number("position")
        duration = number("duration")
        codec = string("codec")
        container = string("container")
        bitrate = number("bitrate")
        sampleRate = number("sampleRate") ?? number("codecRate")
        mixRate = number("mixRate")
        channels = number("channels").map { Int($0) }
        bitDepth = number("bitDepth").map { Int($0) }
        outputDevice = string("outputDevice")
        outputDeviceUID = string("outputDeviceUID")
        deviceRate = number("deviceRate")
        transport = string("transport")
        if let r = json["resampling"] as? [String: Any] {
            let from = (r["from"] as? NSNumber)?.doubleValue
            let to = (r["to"] as? NSNumber)?.doubleValue
            let stage = r["stage"] as? String
            var text = ""
            if let from, let to { text = Fmt.rateTransition(from, to) }
            if let stage { text += text.isEmpty ? stage : " (\(stage))" }
            resampling = text.isEmpty ? nil : text
        } else if let flag = json["resampling"] as? Bool {
            resampling = flag ? "reported" : "none reported"
        } else {
            resampling = string("resampling")
        }
    }
}

@Observable
final class TelemetryBridge {
    struct Producer: Identifiable, Hashable {
        let id: Int32
        var name: String
        var version: String?
        var pid: pid_t?
        var connectedAt: Date
        var lastMessage: Date?
        var messages: Int
    }

    enum State: Equatable {
        case stopped
        case listening
        case failed(String)
    }

    private(set) var state: State = .stopped
    private(set) var producers: [Producer] = []
    private(set) var rejectedLines = 0

    @ObservationIgnored var onMessage: ((TelemetryMessage) -> Void)?
    @ObservationIgnored var onDisconnect: ((Producer) -> Void)?
    @ObservationIgnored var onEvent: ((EventDraft) -> Void)?

    @ObservationIgnored private let queue = DispatchQueue(label: "in.hariforreal.audioscope.telemetry")
    @ObservationIgnored private var listenFD: Int32 = -1
    @ObservationIgnored private var acceptSource: DispatchSourceRead?
    @ObservationIgnored private var clients: [Int32: Client] = [:]
    @ObservationIgnored private let maxLine = 64 * 1024

    private static let solLocal: Int32 = 0
    private static let localPeerPID: Int32 = 0x002

    private final class Client {
        let fd: Int32
        let source: DispatchSourceRead
        let pid: pid_t?
        var buffer = Data()
        init(fd: Int32, source: DispatchSourceRead, pid: pid_t?) {
            self.fd = fd
            self.source = source
            self.pid = pid
        }
    }

    static var socketURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("AudioScope", isDirectory: true).appendingPathComponent("telemetry.sock")
    }

    var socketPath: String { Self.socketURL.path }

    func start() {
        guard state != .listening else { return }
        do {
            try FileManager.default.createDirectory(at: Self.socketURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try listen()
            state = .listening
            onEvent?(EventDraft(kind: .bridge, tag: .bridge, title: "Telemetry bridge listening", detail: socketPath, confidence: .direct))
        } catch {
            state = .failed(String(describing: error))
            onEvent?(EventDraft(kind: .bridge, tag: .bridge, title: "Telemetry bridge failed", detail: String(describing: error), confidence: .direct))
        }
    }

    private struct SocketError: Error, CustomStringConvertible {
        let call: String
        let code: Int32
        var description: String { "\(call) failed: \(String(cString: strerror(code)))" }
    }

    private func listen() throws {
        let path = socketPath
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw SocketError(call: "socket", code: errno) }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard bytes.count < capacity else {
            Darwin.close(fd)
            throw SocketError(call: "socket path length", code: ENAMETOOLONG)
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            let code = errno
            Darwin.close(fd)
            throw SocketError(call: "bind", code: code)
        }
        chmod(path, 0o600)
        guard Darwin.listen(fd, 8) == 0 else {
            let code = errno
            Darwin.close(fd)
            throw SocketError(call: "listen", code: code)
        }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listenFD = fd
        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptPending() }
        source.resume()
        acceptSource = source
    }

    private func acceptPending() {
        while true {
            let fd = Darwin.accept(listenFD, nil, nil)
            guard fd >= 0 else { return }
            var uid: uid_t = 0
            var gid: gid_t = 0
            guard getpeereid(fd, &uid, &gid) == 0, uid == getuid() else {
                Darwin.close(fd)
                continue
            }
            var peer: pid_t = 0
            var length = socklen_t(MemoryLayout<pid_t>.size)
            let pid: pid_t? = getsockopt(fd, Self.solLocal, Self.localPeerPID, &peer, &length) == 0 && peer > 0 ? peer : nil
            var one: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            let client = Client(fd: fd, source: source, pid: pid)
            clients[fd] = client
            source.setEventHandler { [weak self] in self?.readAvailable(fd) }
            source.setCancelHandler { Darwin.close(fd) }
            source.resume()
            let producer = Producer(id: fd, name: "connecting", version: nil, pid: pid, connectedAt: Date(), lastMessage: nil, messages: 0)
            DispatchQueue.main.async {
                self.producers.append(producer)
            }
        }
    }

    private func readAvailable(_ fd: Int32) {
        guard let client = clients[fd] else { return }
        var chunk = [UInt8](repeating: 0, count: 8192)
        while true {
            let n = Darwin.read(fd, &chunk, chunk.count)
            if n > 0 {
                client.buffer.append(chunk, count: n)
                if client.buffer.count > maxLine * 4 {
                    disconnect(fd)
                    return
                }
                continue
            }
            if n == 0 {
                drainLines(client)
                disconnect(fd)
                return
            }
            if errno == EAGAIN || errno == EWOULDBLOCK { break }
            disconnect(fd)
            return
        }
        drainLines(client)
    }

    private func drainLines(_ client: Client) {
        while let newline = client.buffer.firstIndex(of: 0x0A) {
            let line = client.buffer.subdata(in: client.buffer.startIndex..<newline)
            client.buffer.removeSubrange(client.buffer.startIndex...newline)
            guard !line.isEmpty else { continue }
            guard line.count <= maxLine,
                  let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  let message = TelemetryMessage(json: object, peerPID: client.pid) else {
                DispatchQueue.main.async { self.rejectedLines += 1 }
                continue
            }
            let fd = client.fd
            DispatchQueue.main.async {
                if let index = self.producers.firstIndex(where: { $0.id == fd }) {
                    let firstNamed = self.producers[index].name == "connecting"
                    self.producers[index].name = message.producer
                    if let version = message.producerVersion { self.producers[index].version = version }
                    if let pid = message.pid { self.producers[index].pid = pid }
                    self.producers[index].lastMessage = Date()
                    self.producers[index].messages += 1
                    if firstNamed {
                        let p = self.producers[index]
                        self.onEvent?(EventDraft(kind: .bridge, tag: .bridge, title: "\(p.name) connected to telemetry bridge", detail: [p.version.map { "v\($0)" }, p.pid.map { "PID \($0)" }].compactMap { $0 }.joined(separator: " · "), confidence: .direct))
                    }
                }
                self.onMessage?(message)
            }
        }
    }

    private func disconnect(_ fd: Int32) {
        guard let client = clients.removeValue(forKey: fd) else { return }
        client.source.cancel()
        DispatchQueue.main.async {
            guard let index = self.producers.firstIndex(where: { $0.id == fd }) else { return }
            let producer = self.producers.remove(at: index)
            if producer.name != "connecting" {
                self.onEvent?(EventDraft(kind: .bridge, tag: .bridge, title: "\(producer.name) disconnected from telemetry bridge", detail: "\(producer.messages) messages", confidence: .direct))
            }
            self.onDisconnect?(producer)
        }
    }
}
