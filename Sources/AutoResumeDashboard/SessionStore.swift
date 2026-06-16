import Foundation
import SwiftUI

struct EnrolledSession: Identifiable, Codable, Hashable {
    var id: String
    var tab_marker: String
    var keystroke_enabled: Bool
    var keystroke_text: String
    var keystroke_interval_min: Int?
    var cap_resume_enabled: Bool
    var cap_resume_message: String
    var notes: String?

    var intervalMin: Int {
        get { keystroke_interval_min ?? 10 }
        set { keystroke_interval_min = newValue }
    }

    static func defaultFor(marker: String) -> EnrolledSession {
        let cleaned = marker
            .lowercased()
            .replacingOccurrences(of: " ", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }
        let slug = cleaned.drop(while: { $0 == "-" })
        let finalSlug = slug.isEmpty
            ? "session-\(Int(Date().timeIntervalSince1970))"
            : String(slug)
        return EnrolledSession(
            id: finalSlug,
            tab_marker: marker,
            keystroke_enabled: true,
            keystroke_text: "continue",
            keystroke_interval_min: 10,
            cap_resume_enabled: false,
            cap_resume_message: "resume previous task",
            notes: nil
        )
    }
}

private struct ConfigFile: Codable {
    var schema_version: Int
    var sessions: [EnrolledSession]
}

@MainActor
final class SessionStore: ObservableObject {
    @Published var sessions: [EnrolledSession] = []
    @Published var globalStop: Bool = false
    @Published var engineLoaded: Bool = false   // true if launchd has the keystroke job registered
    @Published var capDaemonLoaded: Bool = false
    @Published var lastInstallError: String? = nil

    static let configURL: URL = URL(fileURLWithPath:
        NSString(string: "~/.claude/auto_resume_sessions.json").expandingTildeInPath)
    static let globalStopURL: URL = URL(fileURLWithPath:
        NSString(string: "~/.claude/STOP_AUTO_RESUME").expandingTildeInPath)

    private var lastConfigMtime: Date?

    func load() {
        // Skip the decode + republish if the file hasn't changed since last load.
        // Cuts steady-state CPU by avoiding spurious SwiftUI redraws every tick.
        let mtime = (try? FileManager.default.attributesOfItem(atPath: Self.configURL.path)[.modificationDate] as? Date) ?? nil
        if let m = mtime, m == lastConfigMtime, !sessions.isEmpty {
            // Still refresh the global STOP state since that's a different file.
            self.globalStop = FileManager.default.fileExists(atPath: Self.globalStopURL.path)
            return
        }
        if let data = try? Data(contentsOf: Self.configURL),
           let cfg = try? JSONDecoder().decode(ConfigFile.self, from: data) {
            self.sessions = cfg.sessions
            self.lastConfigMtime = mtime
        }
        self.globalStop = FileManager.default.fileExists(atPath: Self.globalStopURL.path)
    }

    func save() {
        let cfg = ConfigFile(schema_version: 1, sessions: sessions)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(cfg) else { return }
        let tmp = Self.configURL.appendingPathExtension("tmp")
        do {
            try data.write(to: tmp, options: .atomic)
            _ = try? FileManager.default.replaceItemAt(Self.configURL, withItemAt: tmp)
        } catch {
            NSLog("SessionStore.save error: \(error)")
        }
    }

    /// Auto-enroll any Claude Terminal tab not already in `sessions`.
    /// Match by stripped marker (idle/busy glyph removed) so the entry is stable
    /// across spinner transitions and Terminal restarts (custom title persists).
    /// Returns the count of newly added sessions.
    @discardableResult
    func autoSyncFromTabs(_ tabs: [TerminalTab]) -> Int {
        let existing = Set(sessions.map { $0.tab_marker })
        var added = 0
        for tab in tabs where tab.isClaude {
            let marker = tab.bestMarker
            guard !marker.isEmpty, !existing.contains(marker) else { continue }
            sessions.append(EnrolledSession.defaultFor(marker: marker))
            added += 1
        }
        if added > 0 { save() }
        return added
    }

    /// Live status per session: matched to a current Claude tab? frontmost?
    func liveStatus(forMarker marker: String, in tabs: [TerminalTab]) -> (online: Bool, frontmost: Bool) {
        if let t = tabs.first(where: { $0.isClaude && $0.bestMarker == marker }) {
            return (true, t.isFrontmost)
        }
        return (false, false)
    }

    func upsert(_ s: EnrolledSession) {
        if let idx = sessions.firstIndex(where: { $0.id == s.id }) {
            sessions[idx] = s
        } else {
            sessions.append(s)
        }
        save()
    }

    func remove(id: String) {
        sessions.removeAll { $0.id == id }
        save()
    }

    func toggleKeystroke(id: String) {
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[idx].keystroke_enabled.toggle()
        save()
        applyPerSessionSentinel(id: id, enabled: sessions[idx].keystroke_enabled, kind: .keystroke)
    }

    func toggleCapResume(id: String) {
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[idx].cap_resume_enabled.toggle()
        save()
        applyPerSessionSentinel(id: id, enabled: sessions[idx].cap_resume_enabled, kind: .cap)
        // Trigger immediate reconcile so cap_resume_multi.sh picks up the change.
        runReconcile()
    }

    enum SentinelKind { case keystroke, cap }

    private func sentinelURL(id: String, kind: SentinelKind) -> URL {
        let base = NSString(string: "~/.claude").expandingTildeInPath
        let prefix = kind == .keystroke ? "STOP_AUTO_RESUME" : "STOP_CAP_RESUME"
        return URL(fileURLWithPath: "\(base)/\(prefix).\(id)")
    }

    private func applyPerSessionSentinel(id: String, enabled: Bool, kind: SentinelKind) {
        let url = sentinelURL(id: id, kind: kind)
        if enabled {
            try? FileManager.default.removeItem(at: url)
        } else {
            FileManager.default.createFile(atPath: url.path, contents: nil)
        }
    }

    func updateKeystrokeText(id: String, text: String) {
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[idx].keystroke_text = text
        save()
    }

    func updateCapResumeMessage(id: String, text: String) {
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[idx].cap_resume_message = text
        save()
    }

    func updateInterval(id: String, minutes: Int) {
        guard let idx = sessions.firstIndex(where: { $0.id == id }) else { return }
        sessions[idx].intervalMin = max(10, minutes)
        save()
    }

    func setAllKeystroke(enabled: Bool) {
        for i in sessions.indices { sessions[i].keystroke_enabled = enabled }
        save()
        for s in sessions { applyPerSessionSentinel(id: s.id, enabled: enabled, kind: .keystroke) }
    }

    func setAllCapResume(enabled: Bool) {
        for i in sessions.indices { sessions[i].cap_resume_enabled = enabled }
        save()
        for s in sessions { applyPerSessionSentinel(id: s.id, enabled: enabled, kind: .cap) }
        runReconcile()
    }

    // MARK: Engine state (launchd jobs that actually do the keystroke work)

    static let keystrokeLabel = "com.autoresume.keystroke"
    static let capLabel       = "com.autoresume.cap"
    static let keystrokePlist = NSString(string: "~/Library/LaunchAgents/com.autoresume.keystroke.plist").expandingTildeInPath
    static let capPlist       = NSString(string: "~/Library/LaunchAgents/com.autoresume.cap.plist").expandingTildeInPath

    /// Runs `launchctl list` and updates `engineLoaded` / `capDaemonLoaded`.
    /// Cheap (one short subprocess), call on launch + after install.
    func checkEngineStatus() {
        let p = Process()
        p.launchPath = "/bin/launchctl"
        p.arguments = ["list"]
        let pipe = Pipe(); p.standardOutput = pipe; p.standardError = Pipe()
        do {
            try p.run(); p.waitUntilExit()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            self.engineLoaded    = out.contains(Self.keystrokeLabel)
            self.capDaemonLoaded = out.contains(Self.capLabel)
        } catch {
            self.engineLoaded = false
            self.capDaemonLoaded = false
        }
    }

    /// One-shot install: `launchctl load -w` both plists. Then re-checks status.
    @discardableResult
    func installEngine() -> Bool {
        var anyFailure = false
        for plist in [Self.keystrokePlist, Self.capPlist] {
            guard FileManager.default.fileExists(atPath: plist) else {
                lastInstallError = "Missing plist: \(plist)"
                anyFailure = true
                continue
            }
            let p = Process()
            p.launchPath = "/bin/launchctl"
            p.arguments = ["load", "-w", plist]
            let err = Pipe(); p.standardError = err; p.standardOutput = Pipe()
            do {
                try p.run(); p.waitUntilExit()
                // Exit 0 = success. Non-zero often = already loaded, which is fine.
                // Either way, checkEngineStatus() below is the source of truth.
            } catch {
                lastInstallError = "Spawn failed for \(plist): \(error)"
                anyFailure = true
            }
        }
        checkEngineStatus()
        if engineLoaded && capDaemonLoaded { lastInstallError = nil; return true }
        if !anyFailure { lastInstallError = "launchctl returned but jobs aren't listed, try restart" }
        return false
    }

    func toggleGlobalStop() {
        let url = Self.globalStopURL
        if globalStop {
            try? FileManager.default.removeItem(at: url)
            globalStop = false
            // Resuming was misleading when every session had keystroke_enabled=false
            // (STOP gone but engine still skipped every entry). Re-enable any session
            // that's still off so "Resume all" actually resumes everything.
            var changed = false
            for i in sessions.indices {
                if !sessions[i].keystroke_enabled { sessions[i].keystroke_enabled = true; changed = true }
            }
            if changed { save() }
            // Also clear any lingering per-session STOP files.
            for s in sessions {
                let su = sentinelURL(id: s.id, kind: .keystroke)
                try? FileManager.default.removeItem(at: su)
                let cu = sentinelURL(id: s.id, kind: .cap)
                try? FileManager.default.removeItem(at: cu)
            }
        } else {
            FileManager.default.createFile(atPath: url.path, contents: nil)
            globalStop = true
        }
    }

    func runReconcile() {
        // Guard: cap_resume_multi.sh is currently disabled due to a runaway-spawn
        // design flaw (per-session daemons polling ccusage Node → FD exhaustion
        // crashed the Mac on 14-JUN-2026). If the plist isn't installed, don't
        // bother invoking the script, that prevents accidental respawn.
        let plistPath = NSString(string: Self.capPlist).expandingTildeInPath
        guard FileManager.default.fileExists(atPath: plistPath) else { return }
        // Reap on background queue to avoid zombie children.
        DispatchQueue.global(qos: .utility).async {
            let task = Process()
            task.launchPath = "/bin/bash"
            task.arguments = [
                NSString(string: "~/.claude/scripts/cap_resume_multi.sh").expandingTildeInPath,
                "--reconcile"
            ]
            do {
                try task.run()
                task.waitUntilExit()
            } catch { /* script missing - ignore */ }
        }
    }
}
