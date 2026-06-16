import Foundation
import SwiftUI

struct TerminalTab: Identifiable, Hashable {
    let windowIndex: Int
    let tabIndex: Int
    let customTitle: String
    let name: String
    let tty: String
    let isFrontmost: Bool
    let isClaude: Bool

    var id: String { "\(windowIndex):\(tabIndex):\(tty)" }

    /// Title with leading Claude glyphs (✳ or braille spinners) and whitespace stripped.
    /// This is the stable marker that survives idle ↔ busy spinner transitions.
    var bestMarker: String {
        let raw = customTitle.isEmpty ? name : customTitle
        var s = Substring(raw)
        while let first = s.first, TerminalTab.isClaudeGlyph(first) || first.isWhitespace {
            s = s.dropFirst()
        }
        return String(s)
    }

    static func isClaudeGlyph(_ c: Character) -> Bool {
        if c == "✳" { return true }
        for scalar in c.unicodeScalars {
            if (0x2800...0x28FF).contains(scalar.value) { return true }
        }
        return false
    }

    static func titleSuggestsClaude(_ title: String) -> Bool {
        guard let first = title.first else { return false }
        return isClaudeGlyph(first)
    }
}

@MainActor
final class TerminalEnumerator: ObservableObject {
    @Published var tabs: [TerminalTab] = []
    @Published var lastRefresh: Date = .distantPast
    @Published var lastError: String?

    private let script = """
    tell application "System Events"
      try
        set frontApp to name of first application process whose frontmost is true
      on error
        set frontApp to ""
      end try
    end tell
    set out to ""
    tell application "Terminal"
      if not running then return ""
      set winIdx to 0
      repeat with w in windows
        set winIdx to winIdx + 1
        set tabIdx to 0
        repeat with t in tabs of w
          set tabIdx to tabIdx + 1
          try
            set ct to (custom title of t) as string
          on error
            set ct to ""
          end try
          try
            set nm to (name of t) as string
          on error
            set nm to ""
          end try
          try
            set tt to (tty of t) as string
          on error
            set tt to ""
          end try
          set isFront to "0"
          if frontApp is "Terminal" and frontmost of w is true and selected of t is true then
            set isFront to "1"
          end if
          set out to out & winIdx & "\\t" & tabIdx & "\\t" & isFront & "\\t" & ct & "\\t" & nm & "\\t" & tt & "\\n"
        end repeat
      end repeat
    end tell
    return out
    """

    func refresh(completion: (@MainActor () -> Void)? = nil) {
        let src = script
        Task.detached { [weak self] in
            let (out, err) = await Self.runAppleScript(src)
            await MainActor.run {
                guard let self else { return }
                if let err {
                    self.lastError = err
                } else {
                    self.tabs = Self.parse(out)
                    self.lastError = nil
                }
                self.lastRefresh = Date()
                completion?()
            }
        }
    }

    private static func parse(_ raw: String) -> [TerminalTab] {
        var out: [TerminalTab] = []
        for line in raw.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: "\t", maxSplits: 5, omittingEmptySubsequences: false)
            guard parts.count >= 6 else { continue }
            guard let w = Int(parts[0]), let t = Int(parts[1]) else { continue }
            let title = String(parts[3])
            let tty = String(parts[5])
            let claudeByTitle = TerminalTab.titleSuggestsClaude(title)
            let claudeByProc = claudeByTitle ? true : ttyHasClaude(tty)
            out.append(TerminalTab(
                windowIndex: w,
                tabIndex: t,
                customTitle: title,
                name: String(parts[4]),
                tty: tty,
                isFrontmost: parts[2] == "1",
                isClaude: claudeByTitle || claudeByProc
            ))
        }
        return out
    }

    /// Runs `ps -t <tty>` and returns true if any command line contains "claude".
    /// Strict-claude check used only when title doesn't already start with a Claude glyph.
    private static func ttyHasClaude(_ tty: String) -> Bool {
        guard !tty.isEmpty else { return false }
        // tty path looks like /dev/ttys003, ps wants the bare name "s003".
        let short = tty.replacingOccurrences(of: "/dev/tty", with: "")
        let p = Process()
        p.launchPath = "/bin/ps"
        p.arguments = ["-t", short, "-o", "command="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = Pipe()
        do {
            try p.run()
            p.waitUntilExit()
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            return out.lowercased().contains("claude")
        } catch {
            return false
        }
    }

    private static func runAppleScript(_ source: String) async -> (String, String?) {
        await withCheckedContinuation { (cont: CheckedContinuation<(String, String?), Never>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let task = Process()
                task.launchPath = "/usr/bin/osascript"
                task.arguments = ["-e", source]
                let outPipe = Pipe(), errPipe = Pipe()
                task.standardOutput = outPipe
                task.standardError = errPipe
                do {
                    try task.run()
                    task.waitUntilExit()
                    let out = String(data: outPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    let err = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                    if task.terminationStatus == 0 {
                        cont.resume(returning: (out, nil))
                    } else {
                        cont.resume(returning: ("", err.isEmpty ? "osascript exit \(task.terminationStatus)" : err))
                    }
                } catch {
                    cont.resume(returning: ("", error.localizedDescription))
                }
            }
        }
    }
}
