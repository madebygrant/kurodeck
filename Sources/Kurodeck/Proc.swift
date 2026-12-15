import Darwin
import Foundation

// The BSD process table: parents and short names, no Accessibility needed.
enum Proc {
    // The short form works for other users' processes too, such as the
    // root-owned `login` a terminal puts between itself and the shell.
    static func info(_ pid: Int32) -> proc_bsdshortinfo? {
        var info = proc_bsdshortinfo()
        let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
        return proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size ? info : nil
    }

    static func parent(_ pid: Int32) -> Int32? {
        info(pid).map { Int32($0.pbsi_ppid) }.flatMap { $0 > 0 ? $0 : nil }
    }

    // When it started, to tell it from a later process given the same pid.
    static func started(_ pid: Int32) -> Double? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size {
            return Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1e6
        }
        // Not ours to read in full, but running.
        return alive(pid) ? 0 : nil
    }

    static func name(_ pid: Int32) -> String? {
        var buf = [CChar](repeating: 0, count: 256)
        let n = proc_name(pid, &buf, UInt32(buf.count))
        return n > 0 ? String(cString: buf) : nil
    }

    // kill(0) says EPERM for a live process we can't signal.
    static func alive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    // A hook runs as `sh -c …` under the agent, so the agent is the first
    // ancestor that isn't a shell.
    static let shells: Set<String> = ["sh", "bash", "zsh", "dash", "fish"]

    static func hookCaller() -> Int32? {
        var pid = getppid()
        for _ in 0..<8 {
            guard let name = name(pid), shells.contains(name) else { return pid > 1 ? pid : nil }
            guard let up = parent(pid) else { return nil }
            pid = up
        }
        return nil
    }
}
