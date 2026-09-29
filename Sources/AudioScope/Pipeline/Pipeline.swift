// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

enum StageID: String, CaseIterable, Identifiable, Hashable {
    case source
    case decoder
    case application
    case coreAudio
    case device
    case transport
    case dac
    case analog

    var id: String { rawValue }

    var title: String {
        switch self {
        case .source: return "SOURCE"
        case .decoder: return "DECODER"
        case .application: return "APPLICATION MIX"
        case .coreAudio: return "CORE AUDIO"
        case .device: return "OUTPUT DEVICE"
        case .transport: return "TRANSPORT"
        case .dac: return "DAC"
        case .analog: return "ANALOG OUTPUT"
        }
    }
}

struct PipelineStage: Identifiable, Hashable {
    let id: StageID
    let name: String
    let summary: String
    let fields: [Field]
    let confidence: Confidence
}

enum Severity: Hashable {
    case info
    case attention
    case problem
}

struct Transformation: Identifiable, Hashable {
    let id: String
    let after: StageID
    let title: String
    let evidence: String
    let confidence: Confidence
    let severity: Severity
}

struct ChecklistItem: Identifiable, Hashable {
    enum Result: Hashable {
        case pass
        case fail
        case unknown
    }

    let id: String
    let label: String
    let result: Result
    let detail: String
    let confidence: Confidence
}

struct Pipeline {
    var stages: [PipelineStage]
    var transformations: [Transformation]
    var checklist: [ChecklistItem]
    var observability: [Field]
    var focus: NowPlayingItem?
    var client: AudioClient?

    func stage(_ id: StageID) -> PipelineStage? {
        stages.first { $0.id == id }
    }

    func transformations(after id: StageID) -> [Transformation] {
        transformations.filter { $0.after == id }
    }
}
