// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

enum Confidence: String, Codable, CaseIterable, Hashable {
    case direct
    case derived
    case inferred
    case unknown
    case notObservable

    var label: String {
        switch self {
        case .direct: return "MEASURED"
        case .derived: return "DERIVED"
        case .inferred: return "INFERRED"
        case .unknown: return "UNKNOWN"
        case .notObservable: return "NOT OBSERVABLE"
        }
    }

    var short: String {
        switch self {
        case .direct: return "MEASURED"
        case .derived: return "DERIVED"
        case .inferred: return "INFERRED"
        case .unknown: return "UNKNOWN"
        case .notObservable: return "N/OBS"
        }
    }

    var meaning: String {
        switch self {
        case .direct: return "Read directly from Core Audio, the device driver, or the source application."
        case .derived: return "Calculated from captured PCM, or computed from directly reported values."
        case .inferred: return "Deduced by correlating several observations. Evidence, not proof."
        case .unknown: return "Could not be observed reliably."
        case .notObservable: return "Outside anything software on this Mac can observe."
        }
    }
}

struct Provenance: Codable, Hashable {
    var source: String
    var method: String
    var confidence: Confidence
    var timestamp: Date

    init(source: String, method: String, confidence: Confidence, timestamp: Date = Date()) {
        self.source = source
        self.method = method
        self.confidence = confidence
        self.timestamp = timestamp
    }

    static let coreAudio = "Core Audio HAL"
    static let capture = "Process tap PCM"

    static func direct(_ source: String, _ method: String) -> Provenance {
        Provenance(source: source, method: method, confidence: .direct)
    }

    static func derived(_ source: String, _ method: String) -> Provenance {
        Provenance(source: source, method: method, confidence: .derived)
    }

    static func inferred(_ source: String, _ method: String) -> Provenance {
        Provenance(source: source, method: method, confidence: .inferred)
    }

    static func unknown(_ reason: String) -> Provenance {
        Provenance(source: "none", method: reason, confidence: .unknown)
    }

    static func notObservable(_ reason: String) -> Provenance {
        Provenance(source: "none", method: reason, confidence: .notObservable)
    }

    static func hal(_ property: String) -> Provenance {
        .direct(coreAudio, property)
    }

    var tooltip: String {
        let time = Fmt.clock(timestamp)
        return "\(confidence.label)\nsource: \(source)\nmethod: \(method)\nobserved: \(time)\n\n\(confidence.meaning)"
    }
}

struct Observed<Value> {
    var value: Value?
    var provenance: Provenance

    init(_ value: Value?, _ provenance: Provenance) {
        self.value = value
        self.provenance = provenance
    }

    static func unknown(_ reason: String) -> Observed<Value> {
        Observed(nil, .unknown(reason))
    }

    var confidence: Confidence {
        if value == nil {
            return provenance.confidence == .notObservable ? .notObservable : .unknown
        }
        return provenance.confidence
    }

    func map<T>(_ transform: (Value) -> T?) -> Observed<T> {
        Observed<T>(value.flatMap(transform), provenance)
    }
}

extension Observed: Equatable where Value: Equatable {}
extension Observed: Hashable where Value: Hashable {}

enum Emphasis: Hashable {
    case normal
    case good
    case warning
    case error
    case muted
}

struct Field: Identifiable, Hashable {
    let id: String
    let label: String
    let value: String
    let provenance: Provenance
    let emphasis: Emphasis

    init(_ label: String, _ value: String?, _ provenance: Provenance, emphasis: Emphasis = .normal) {
        self.id = label
        self.label = label
        if let value, !value.isEmpty {
            self.value = value
            self.provenance = provenance
            self.emphasis = emphasis
        } else {
            self.value = provenance.confidence == .notObservable ? "not observable" : "unknown"
            var p = provenance
            if p.confidence != .notObservable {
                p.confidence = .unknown
            }
            self.provenance = p
            self.emphasis = .muted
        }
    }

    init<T>(_ label: String, _ observed: Observed<T>, emphasis: Emphasis = .normal, format: (T) -> String?) {
        self.init(label, observed.value.flatMap(format), observed.provenance, emphasis: emphasis)
    }

    var confidence: Confidence { provenance.confidence }
}
