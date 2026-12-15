import AppKit
import Combine
import Darwin

/// Que app tiene la persona adelante, y de que app depende un proceso.
enum FrontApp {
    /// Identificador de la app en primer plano, ahora y cada vez que cambia.
    static var changes: AnyPublisher<String?, Never> {
        NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .map { ($0.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier }
            .prepend(NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
            .removeDuplicates()
            .eraseToAnyPublisher()
    }

    /// App con ventanas que abrio el proceso, por ejemplo la terminal donde corre un asistente.
    static func owner(of pid: Int32) -> String? {
        var next = pid
        // Un limite, por si los procesos cambian mientras se leen.
        for _ in 0..<20 where next > 1 {
            if let app = NSRunningApplication(processIdentifier: next), app.activationPolicy == .regular { return app.bundleIdentifier }
            guard let up = parent(of: next), up != next else { return nil }
            next = up
        }
        return nil
    }

    static func parent(of pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var query = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&query, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}
