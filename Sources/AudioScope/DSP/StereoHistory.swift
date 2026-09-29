// Copyright © 2026 Harinarayanan R. All rights reserved.

import Foundation

final class StereoHistory {
    let capacity: Int
    private var left: [Float]
    private var right: [Float]
    private var writeIndex = 0
    private(set) var filled = 0

    init(capacity: Int) {
        self.capacity = capacity
        left = [Float](repeating: 0, count: capacity)
        right = [Float](repeating: 0, count: capacity)
    }

    func append(_ l: UnsafePointer<Float>, _ r: UnsafePointer<Float>, _ count: Int) {
        var offset = 0
        var remaining = count
        if remaining > capacity {
            offset = remaining - capacity
            remaining = capacity
        }
        while remaining > 0 {
            let chunk = min(remaining, capacity - writeIndex)
            let index = writeIndex
            left.withUnsafeMutableBufferPointer { $0.baseAddress!.advanced(by: index).update(from: l.advanced(by: offset), count: chunk) }
            right.withUnsafeMutableBufferPointer { $0.baseAddress!.advanced(by: index).update(from: r.advanced(by: offset), count: chunk) }
            writeIndex = (writeIndex + chunk) % capacity
            offset += chunk
            remaining -= chunk
        }
        filled = min(capacity, filled + count)
    }

    func latest(_ count: Int, left dl: UnsafeMutablePointer<Float>, right dr: UnsafeMutablePointer<Float>) {
        let n = min(count, capacity)
        let start = (writeIndex - n + capacity) % capacity
        let first = min(n, capacity - start)
        left.withUnsafeBufferPointer { src in
            dl.update(from: src.baseAddress!.advanced(by: start), count: first)
            if n > first { dl.advanced(by: first).update(from: src.baseAddress!, count: n - first) }
        }
        right.withUnsafeBufferPointer { src in
            dr.update(from: src.baseAddress!.advanced(by: start), count: first)
            if n > first { dr.advanced(by: first).update(from: src.baseAddress!, count: n - first) }
        }
    }

    func reset() {
        for i in 0..<capacity {
            left[i] = 0
            right[i] = 0
        }
        writeIndex = 0
        filled = 0
    }
}
