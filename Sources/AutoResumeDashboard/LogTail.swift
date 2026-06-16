import Foundation
import SwiftUI

@MainActor
final class LogTail: ObservableObject {
    struct State {
        var lastFire: [String: Date] = [:]
        var lastResult: [String: String] = [:]
        var sparkBuckets: [String: [Int]] = [:]
        var recentEvents: [(time: Date, id: String, result: String)] = []
    }

    // ONE @Published struct -> one SwiftUI invalidation per refresh, not four.
    @Published var state = State()

    var lastFire: [String: Date] { state.lastFire }
    var lastResult: [String: String] { state.lastResult }
    var recentEvents: [(time: Date, id: String, result: String)] { state.recentEvents }
    func sparklineBucketsCached(for id: String) -> [Int] {
        state.sparkBuckets[id] ?? Array(repeating: 0, count: 7)
    }

    static let keystrokeLog = URL(fileURLWithPath:
        NSString(string: "~/.claude/logs/auto_resume_life_os.log").expandingTildeInPath)
    static let capResumeLog = URL(fileURLWithPath:
        NSString(string: "~/.claude/logs/cap_resume_multi.log").expandingTildeInPath)

    private var lastMtime: [URL: Date] = [:]

    private let dateFmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    func refresh() {
        // mtime guard: skip the whole parse if no log changed.
        var anyChanged = false
        for url in [Self.keystrokeLog, Self.capResumeLog] {
            let m = (try? FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date) ?? nil
            if m != lastMtime[url] {
                anyChanged = true
                lastMtime[url] = m
            }
        }
        guard anyChanged || state.lastFire.isEmpty else { return }

        var fire: [String: Date] = [:]
        var result: [String: String] = [:]
        var history: [String: [Date]] = [:]
        var events: [(time: Date, id: String, result: String)] = []

        for url in [Self.keystrokeLog, Self.capResumeLog] {
            guard let data = try? Data(contentsOf: url),
                  let s = String(data: data, encoding: .utf8) else { continue }
            let lines = s.split(separator: "\n").suffix(800)
            for line in lines {
                let str = String(line)
                guard let id = Self.extractField(line: str, key: "[id="),
                      let dt = parseDate(in: str) else { continue }
                let isTyped = str.contains("result=TYPED") || str.contains("fire_resume -> TYPED")
                if isTyped {
                    if fire[id].map({ dt > $0 }) ?? true { fire[id] = dt }
                    var list = history[id] ?? []
                    list.append(dt)
                    history[id] = list
                }
                if let r = Self.extractAfter(line: str, key: "result=") {
                    result[id] = r
                    events.append((dt, id, r))
                } else if str.contains("fire_resume -> ") {
                    if let r = Self.extractAfter(line: str, key: "fire_resume -> ") {
                        result[id] = r
                        events.append((dt, id, r))
                    }
                } else if str.contains("interval gate:") {
                    events.append((dt, id, "gated"))
                }
            }
        }

        // Cap each session's history to last 50 fires, then pre-bucketize.
        var sparks: [String: [Int]] = [:]
        for (id, dates) in history {
            let recent = Array(dates.sorted().suffix(50))
            history[id] = recent
            sparks[id] = Self.bucketize(recent, buckets: 7, hours: 24)
        }
        events.sort { $0.time > $1.time }

        // ONE assignment -> ONE SwiftUI invalidation.
        var s = State()
        s.lastFire = fire
        s.lastResult = result
        s.sparkBuckets = sparks
        s.recentEvents = Array(events.prefix(12))
        self.state = s
    }

    private static func bucketize(_ fires: [Date], buckets: Int, hours: Double) -> [Int] {
        let now = Date()
        let span = hours * 3600
        let bucketSize = span / Double(buckets)
        var counts = Array(repeating: 0, count: buckets)
        for f in fires {
            let age = now.timeIntervalSince(f)
            guard age >= 0, age <= span else { continue }
            let idx = buckets - 1 - Int(age / bucketSize)
            if idx >= 0 && idx < buckets { counts[idx] += 1 }
        }
        return counts
    }

    private func parseDate(in line: String) -> Date? {
        guard let openIdx = line.firstIndex(of: "["),
              let closeIdx = line.firstIndex(of: "]"),
              openIdx < closeIdx else { return nil }
        let inside = line[line.index(after: openIdx)..<closeIdx]
        return dateFmt.date(from: String(inside))
    }

    private static func extractField(line: String, key: String) -> String? {
        guard let r = line.range(of: key) else { return nil }
        let tail = line[r.upperBound...]
        guard let end = tail.firstIndex(of: "]") else { return nil }
        return String(tail[..<end])
    }

    private static func extractAfter(line: String, key: String) -> String? {
        guard let r = line.range(of: key) else { return nil }
        return String(line[r.upperBound...])
    }
}
