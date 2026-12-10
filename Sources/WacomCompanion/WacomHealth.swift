import AppKit
import Foundation

/// Bulgu (2026-11-30): Erişilebilirlik listesi değiştiğinde Wacom_IOManager kendini kapatıyor; launchd yeniden
/// başlatıyor ama WacomTabletDriver yeni süreçle XPC bağlantısını kurmuyor → tablet veri gönderiyor, kalem olayı yok.
/// Çözüm: sürücü servisini (`com.wacom.wacomtablet`) launchd üzerinden yeniden başlatmak.
final class WacomHealth {
    private(set) var ioManagerPID: pid_t?
    private(set) var driverPID: pid_t?

    /// IOManager, sürücüden SONRA yeniden başladıysa bağlantı kopmuş olabilir.
    var ioManagerRestartedAfterDriver: Bool {
        guard let io = ioManagerPID, let drv = driverPID,
              let ioStart = Self.startTime(io), let drvStart = Self.startTime(drv) else { return false }
        return ioStart > drvStart.addingTimeInterval(5)
    }

    func refresh() {
        ioManagerPID = Self.pid(matching: "Wacom_IOManager.app/Contents/MacOS/Wacom_IOManager")
        driverPID = NSRunningApplication.runningApplications(withBundleIdentifier: "com.wacom.wacomtablet").first?.processIdentifier
    }

    /// `launchctl kickstart -k gui/<uid>/com.wacom.wacomtablet` — Wacom'un kendi launchd servisi.
    func restartDriver(completion: @escaping (Bool, String) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/bin/launchctl")
            p.arguments = ["kickstart", "-k", "gui/\(getuid())/com.wacom.wacomtablet"]
            let pipe = Pipe(); p.standardError = pipe; p.standardOutput = pipe
            do { try p.run(); p.waitUntilExit() } catch {
                DispatchQueue.main.async { completion(false, error.localizedDescription) }; return
            }
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            // Sürücünün yeniden ayağa kalkmasını bekle.
            var ok = false
            for _ in 0..<40 {
                Thread.sleep(forTimeInterval: 0.25)
                if !NSRunningApplication.runningApplications(withBundleIdentifier: "com.wacom.wacomtablet").isEmpty { ok = true; break }
            }
            DispatchQueue.main.async { completion(p.terminationStatus == 0 && ok, out.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
    }

    // MARK: Süreç bilgisi (libproc)

    static func pid(matching pathSuffix: String) -> pid_t? {
        var pids = [pid_t](repeating: 0, count: 4096)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard n > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: 4096)
        for pid in pids.prefix(Int(n)) where pid > 0 {
            if proc_pidpath(pid, &buf, UInt32(buf.count)) > 0, String(cString: buf).hasSuffix(pathSuffix) { return pid }
        }
        return nil
    }

    static func startTime(_ pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let r = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
        guard r == MemoryLayout<proc_bsdinfo>.size else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1e6)
    }
}
