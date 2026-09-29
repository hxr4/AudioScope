// Copyright © 2026 Harinarayanan R. All rights reserved.

import AppKit
import Foundation

struct ScriptFailure: Error, Hashable {
    let code: Int
    let message: String

    var isPermissionDenied: Bool { code == -1743 || code == -1744 }
    var mentionsJavaScript: Bool { message.localizedCaseInsensitiveContains("javascript") }

    var explanation: String {
        if isPermissionDenied {
            return "Automation permission denied (System Settings › Privacy & Security › Automation)"
        }
        return "\(message) (\(code))"
    }
}

final class ScriptRunner {
    static let shared = ScriptRunner()

    private let queue = DispatchQueue(label: "in.hariforreal.audioscope.applescript", qos: .utility)
    private var compiled: [String: NSAppleScript] = [:]

    static func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    func run(_ source: String, completion: @escaping (Result<NSAppleEventDescriptor, ScriptFailure>) -> Void) {
        queue.async {
            let script: NSAppleScript
            if let cached = self.compiled[source] {
                script = cached
            } else if let created = NSAppleScript(source: source) {
                self.compiled[source] = created
                script = created
            } else {
                DispatchQueue.main.async { completion(.failure(ScriptFailure(code: -1, message: "Script could not be created"))) }
                return
            }
            var error: NSDictionary?
            let result = script.executeAndReturnError(&error)
            let outcome: Result<NSAppleEventDescriptor, ScriptFailure>
            if let error {
                let code = (error[NSAppleScript.errorNumber] as? NSNumber)?.intValue ?? -1
                let message = (error[NSAppleScript.errorMessage] as? String) ?? "AppleScript error"
                outcome = .failure(ScriptFailure(code: code, message: message))
            } else {
                outcome = .success(result)
            }
            DispatchQueue.main.async { completion(outcome) }
        }
    }
}

extension NSAppleEventDescriptor {
    func strings() -> [String] {
        let count = numberOfItems
        guard count > 0 else { return [stringValue ?? ""] }
        return (1...count).map { atIndex($0)?.stringValue ?? "" }
    }
}

func parseNumber(_ text: String?) -> Double? {
    guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
    return Double(text.replacingOccurrences(of: ",", with: "."))
}
