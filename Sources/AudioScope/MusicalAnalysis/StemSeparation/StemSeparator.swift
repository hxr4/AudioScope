// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

struct SeparationHop {
    var mixLeft: [Float]
    var mixRight: [Float]
    var stems: [StemKind: StereoBlock]
    var mixMidPower: [Float]
    var mixSidePower: [Float]
    var stemPower: [StemKind: [Float]]
    var stemMaskWeight: [StemKind: Double]
    var harmonicShare: Double
    var binWidth: Double
}

struct StereoBlock {
    var left: [Float]
    var right: [Float]

    var mid: [Float] {
        zip(left, right).map { ($0 + $1) * 0.5 }
    }
}

protocol StemSeparator: AnyObject {
    var name: String { get }
    var method: String { get }
    var kind: SeparatorKind { get }
    var model: String? { get }
    var modelVersion: String? { get }
    var stems: [StemKind] { get }
    var sampleRate: Double { get }
    var latencySeconds: Double { get }
    func process(left: UnsafePointer<Float>, right: UnsafePointer<Float>, count: Int, emit: (SeparationHop) -> Void)
    func reset()
}

enum StemSeparatorRegistry {
    typealias Factory = (Double) -> StemSeparator

    private(set) static var factories: [(name: String, make: Factory)] = [
        (name: "DSP estimate", make: { DSPStemSeparator(sampleRate: $0) })
    ]

    static func register(name: String, factory: @escaping Factory) {
        factories.insert((name: name, make: factory), at: 0)
    }

    static func makeDefault(sampleRate: Double) -> StemSeparator {
        factories[0].make(sampleRate)
    }
}
