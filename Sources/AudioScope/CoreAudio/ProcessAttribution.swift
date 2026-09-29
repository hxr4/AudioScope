// Copyright © 2026 Harinarayanan R. All rights reserved.

import AppKit
import Darwin
import Foundation

enum ProcessAttribution {
    struct Owner: Hashable {
        let name: String
        let bundleID: String?
        let pid: pid_t
        let provenance: Provenance
    }

    private typealias ResponsibleFunction = @convention(c) (pid_t) -> pid_t

    private static let responsibleFunction: ResponsibleFunction? = {
        guard let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "responsibility_get_pid_responsible_for_pid") else { return nil }
        return unsafeBitCast(symbol, to: ResponsibleFunction.self)
    }()

    static func owner(of pid: pid_t, bundleID: String?) -> Owner {
        if let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular {
            return Owner(
                name: app.localizedName ?? bundleID ?? command(of: pid) ?? "PID \(pid)",
                bundleID: app.bundleIdentifier ?? bundleID,
                pid: pid,
                provenance: .direct("Core Audio process object", "kAudioProcessPropertyPID + NSRunningApplication")
            )
        }
        if let responsible = responsiblePID(of: pid), responsible != pid,
           let app = NSRunningApplication(processIdentifier: responsible), app.activationPolicy == .regular {
            return Owner(
                name: app.localizedName ?? "PID \(responsible)",
                bundleID: app.bundleIdentifier,
                pid: responsible,
                provenance: .inferred("Kernel responsibility attribution", "responsibility_get_pid_responsible_for_pid(\(pid)) → \(responsible)")
            )
        }
        var current = pid
        for _ in 0..<6 {
            guard let parent = parentPID(of: current), parent > 1 else { break }
            if let app = NSRunningApplication(processIdentifier: parent), app.activationPolicy == .regular {
                return Owner(
                    name: app.localizedName ?? "PID \(parent)",
                    bundleID: app.bundleIdentifier,
                    pid: parent,
                    provenance: .inferred("Process tree", "Parent chain of PID \(pid) reaches PID \(parent)")
                )
            }
            current = parent
        }
        let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? command(of: pid) ?? bundleID ?? "PID \(pid)"
        return Owner(name: name, bundleID: bundleID, pid: pid, provenance: .unknown("No owning application could be attributed"))
    }

    static func responsiblePID(of pid: pid_t) -> pid_t? {
        guard let responsibleFunction else { return nil }
        let result = responsibleFunction(pid)
        return result > 0 ? result : nil
    }

    static func parentPID(of pid: pid_t) -> pid_t? {
        guard let info = kinfo(pid) else { return nil }
        return info.kp_eproc.e_ppid
    }

    static func command(of pid: pid_t) -> String? {
        guard let info = kinfo(pid) else { return nil }
        let name = withUnsafeBytes(of: info.kp_proc.p_comm) { raw -> String in
            let bytes = raw.prefix { $0 != 0 }
            return String(decoding: bytes, as: UTF8.self)
        }
        return name.isEmpty ? nil : name
    }

    private static func kinfo(_ pid: pid_t) -> kinfo_proc? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        let result = sysctl(&mib, u_int(mib.count), &info, &size, nil, 0)
        guard result == 0, size > 0 else { return nil }
        return info
    }
}
