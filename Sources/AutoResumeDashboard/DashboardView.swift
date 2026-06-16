import SwiftUI

// MARK: - Tokens

private extension Color {
    static let opSurface = Color(red: 0.039, green: 0.039, blue: 0.047)
    static let opRaised  = Color(red: 0.075, green: 0.075, blue: 0.086)
    static let opRaised2 = Color(red: 0.102, green: 0.102, blue: 0.122)
    static let opBorder  = Color(red: 0.141, green: 0.141, blue: 0.161)
    static let opBorderStrong = Color(red: 0.204, green: 0.204, blue: 0.235)
    static let opText    = Color(red: 0.910, green: 0.902, blue: 0.890)
    static let opMuted   = Color(red: 0.541, green: 0.525, blue: 0.502)
    static let opDim     = Color(red: 0.333, green: 0.318, blue: 0.286)
    static let opAccent  = Color(red: 0.290, green: 0.871, blue: 0.502)
    static let opAccentDim = Color(red: 0.122, green: 0.420, blue: 0.247)
    static let opWarn    = Color(red: 0.980, green: 0.800, blue: 0.082)
}

private enum F {
    static func d(_ size: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: size, weight: w) }
    static func m(_ size: CGFloat, _ w: Font.Weight = .regular) -> Font { .system(size: size, weight: w, design: .monospaced) }
}

enum SessionFilter: String, CaseIterable { case all = "All", live = "Live", offline = "Offline", keystroke = "Keystroke on", capWindow = "Cap on", recent = "Recently fired" }

struct DashboardView: View {
    @EnvironmentObject var store: SessionStore
    @EnvironmentObject var enumerator: TerminalEnumerator
    @EnvironmentObject var logs: LogTail
    @Environment(\.scenePhase) private var scenePhase

    @State private var refreshTimer: Timer?
    @State private var expanded: Set<String> = []
    @State private var keystrokeBuffer: [String: String] = [:]
    @State private var capMessageBuffer: [String: String] = [:]
    @State private var showAddSheet = false
    @State private var newMarker = ""
    @State private var searchText = ""
    @State private var filter: SessionFilter = .all

    // Cached derived state, updated ONLY in refreshAll() / after toggles.
    // Avoids per-render O(N²) liveStatus calls and 6× count loops.
    @State private var liveMarkers: Set<String> = []
    @State private var frontMarker: String? = nil
    @State private var filterCounts: [SessionFilter: Int] = [:]
    @State private var lastFireRelativeCache: String = ", "
    @State private var lastFireSubCache: String = "no fires logged"

    private let timeFmt: DateFormatter = { let f = DateFormatter(); f.dateFormat = "HH:mm:ss"; return f }()

    // MARK: body
    var body: some View {
        VStack(spacing: 0) {
            if !store.engineLoaded {
                engineOfflineBanner
            }
            header
            ruler
            HStack(spacing: 0) {
                gridPane
                    .frame(maxWidth: .infinity)
                    .background(Color.opSurface)
                Rectangle().fill(Color.opBorder).frame(width: 1)
                rail
                    .frame(width: 280)
                    .background(Color.opSurface)
            }
            ruler
            footer
        }
        .background(Color.opSurface)
        .foregroundStyle(Color.opText)
        .onAppear { initialBurst(); startTimer() }
        .onDisappear { stopTimer() }
        .onChange(of: scenePhase) { p in
            if p == .active { refreshAll(); startTimer() } else { stopTimer() }
        }
        .sheet(isPresented: $showAddSheet) { addSessionSheet }
    }

    private var ruler: some View { Rectangle().fill(Color.opBorder).frame(height: 1) }

    // MARK: Engine offline banner
    /// Red strip shown across the top when launchd isn't running the keystroke job.
    /// Without launchd, every toggle in the app is a no-op.
    private var engineOfflineBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.opWarn)
            VStack(alignment: .leading, spacing: 1) {
                Text("Auto-resume engine is OFFLINE")
                    .font(F.d(12, .semibold))
                    .foregroundStyle(Color.opText)
                Text(store.lastInstallError
                     ?? "launchd isn't running the keystroke job. Toggles below have no effect until installed.")
                    .font(F.d(10))
                    .foregroundStyle(Color.opMuted)
                    .lineLimit(2)
            }
            Spacer()
            Button {
                _ = store.installEngine()
            } label: {
                Text("Install").font(F.d(11, .semibold))
                    .foregroundStyle(Color.opSurface)
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Color.opWarn)
            }
            .buttonStyle(.plain)
            .help("Run `launchctl load -w` to register the keystroke + cap-resume jobs")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(Color.opWarn.opacity(0.08))
        .overlay(Rectangle().fill(Color.opWarn).frame(height: 2), alignment: .bottom)
    }

    // MARK: header
    private var header: some View {
        let live = filterCounts[.live] ?? 0
        let keyOn = filterCounts[.keystroke] ?? 0
        let capOn = filterCounts[.capWindow] ?? 0
        let avgInt = store.sessions.isEmpty ? 0 : store.sessions.map(\.intervalMin).reduce(0, +) / max(1, store.sessions.count)
        let lastFireRel = lastFireRelativeCache
        let stopped = store.globalStop
        return VStack(spacing: 12) {
            HStack(spacing: 14) {
                HStack(spacing: 10) {
                    Circle().fill(stopped ? Color.opMuted : Color.opAccent).frame(width: 9, height: 9)
                        .overlay(Circle().stroke(stopped ? Color.clear : Color.opAccent.opacity(0.25), lineWidth: 6))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Auto-Resume Dashboard").font(F.d(14, .semibold))
                        Text("\(live) live · auto-detect every 60s · scanned \(timeFmt.string(from: enumerator.lastRefresh == .distantPast ? Date() : enumerator.lastRefresh))")
                            .font(F.m(10)).foregroundStyle(Color.opMuted)
                    }
                }
                Spacer()
                TextField("Search sessions…", text: $searchText)
                    .textFieldStyle(.plain)
                    .font(F.m(12))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: 240)
                    .background(Color.opRaised)
                    .overlay(Rectangle().stroke(Color.opBorder, lineWidth: 1))
                pillButton(stopped ? "Resume all" : "Stop all", accent: stopped) { store.toggleGlobalStop() }
                pillButton("+ Add session", accent: false) { newMarker = ""; showAddSheet = true }
                Button { refreshAll() } label: {
                    Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(.plain).foregroundStyle(Color.opMuted)
                .help("Re-scan Terminal tabs")
            }
            HStack(spacing: 8) {
                metric(big: "\(live)", sub: "of \(store.sessions.count) tracked", label: "Live now", liveValue: true)
                metric(big: "\(keyOn)", sub: "of \(store.sessions.count) sessions", label: "Keystroke on")
                metric(big: "\(capOn)", sub: "of \(store.sessions.count) sessions", label: "Cap-window on")
                metric(big: "\(avgInt)", sub: "minutes", label: "Avg cadence")
                metric(big: lastFireRel, sub: lastFireSubCache, label: "Last fire", small: true)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func pillButton(_ title: String, accent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(F.d(11, .medium))
                .foregroundStyle(accent ? Color.opAccent : Color.opText)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .overlay(Rectangle().stroke(accent ? Color.opAccentDim : Color.opBorderStrong, lineWidth: 1))
        }.buttonStyle(.plain)
    }

    private func metric(big: String, sub: String, label: String, liveValue: Bool = false, small: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(big)
                .font(F.m(small ? 18 : 24, .semibold))
                .monospacedDigit()
                .foregroundStyle(liveValue ? Color.opAccent : Color.opText)
                .lineLimit(1)
            Text(sub).font(F.m(10)).foregroundStyle(Color.opMuted)
            Text(label.uppercased()).font(F.d(9, .semibold))
                .tracking(0.6)
                .foregroundStyle(Color.opMuted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color.opRaised)
        .overlay(Rectangle().stroke(Color.opBorder, lineWidth: 1))
    }

    // MARK: grid pane
    private var gridPane: some View {
        VStack(alignment: .leading, spacing: 12) {
            filterBar
            if filteredSessions.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVGrid(
                        columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                        spacing: 8
                    ) { ForEach(filteredSessions) { sessionCard($0) } }
                }
            }
        }
        .padding(14)
    }

    private var filterBar: some View {
        HStack(spacing: 6) {
            ForEach(SessionFilter.allCases, id: \.self) { f in
                Button { filter = f } label: {
                    HStack(spacing: 4) {
                        Text(f.rawValue).font(F.m(10))
                        Text("\(filterCounts[f] ?? 0)").font(F.m(10)).foregroundStyle(Color.opDim)
                    }
                    .foregroundStyle(filter == f ? Color.opText : Color.opMuted)
                    .padding(.horizontal, 10).padding(.vertical, 3)
                    .background(filter == f ? Color.opRaised2 : Color.opRaised)
                    .overlay(Capsule().stroke(filter == f ? Color.opBorderStrong : Color.opBorder, lineWidth: 1))
                    .clipShape(Capsule())
                }.buttonStyle(.plain)
            }
            Spacer()
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Text(searchText.isEmpty ? "No Claude sessions yet" : "No matches")
                .font(F.d(13, .medium)).foregroundStyle(Color.opMuted)
            Text(searchText.isEmpty
                 ? "Open a Terminal tab and run \"claude\", appears within 30 s."
                 : "Try a different search or filter.")
                .font(F.d(11)).foregroundStyle(Color.opDim)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).padding()
    }

    // MARK: session card
    private func sessionCard(_ s: EnrolledSession) -> some View {
        let online = liveMarkers.contains(s.tab_marker)
        let isFront = frontMarker == s.tab_marker
        let isOpen = expanded.contains(s.id)
        let last = logs.lastFire[s.id]
        let buckets = logs.sparklineBucketsCached(for: s.id)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                statusChip(online: online, frontmost: isFront)
                Text(s.tab_marker.isEmpty ? s.id : s.tab_marker)
                    .font(F.d(12, .medium))
                    .foregroundStyle(online ? Color.opText : Color.opMuted)
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                jumpBtn(marker: s.tab_marker, online: online)
                Button {
                    if isOpen { expanded.remove(s.id) } else { expanded.insert(s.id) }
                } label: {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.opMuted)
                        .frame(width: 16, height: 16)
                }.buttonStyle(.plain)
            }
            HStack(spacing: 12) {
                inlineToggle("Keystroke", on: s.keystroke_enabled) { store.toggleKeystroke(id: s.id) }
                inlineToggle("Cap", on: s.cap_resume_enabled) { store.toggleCapResume(id: s.id) }
                intervalStepper(s)
                Spacer()
                Text(last.map { "▶ \(timeFmt.string(from: $0))" } ?? ", ")
                    .font(F.m(10)).monospacedDigit()
                    .foregroundStyle(last == nil ? Color.opDim : (recentlyFired(last) ? Color.opAccent : Color.opMuted))
            }
            sparkline(buckets: buckets)
            if isOpen { editor(for: s) }
        }
        .padding(10)
        .background(Color.opRaised)
        .overlay(
            HStack(spacing: 0) {
                Rectangle().fill(online ? Color.opAccent : Color.clear).frame(width: 2)
                Rectangle().stroke(Color.opBorder, lineWidth: 1)
            }
        )
        .opacity(online ? 1.0 : 0.7)
    }

    private func statusChip(online: Bool, frontmost: Bool) -> some View {
        let label: String; let tint: Color
        if frontmost { label = "● Front"; tint = Color.opAccent }
        else if online { label = "● Live"; tint = Color.opAccent }
        else { label = "○ Idle"; tint = Color.opDim }
        return Text(label).font(F.m(9, .bold)).tracking(0.6)
            .foregroundStyle(tint)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .overlay(Rectangle().stroke(tint.opacity(frontmost ? 1 : 0.5), lineWidth: 1))
    }

    private func jumpBtn(marker: String, online: Bool) -> some View {
        Button { jumpToTab(marker: marker) } label: {
            Image(systemName: "arrow.up.right.square.fill")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(online ? Color.opAccent : Color.opDim)
                .frame(width: 20, height: 20)
        }
        .buttonStyle(.plain)
        .onHover { hov in if hov { NSCursor.pointingHand.push() } else { NSCursor.pop() } }
        .help(online ? "Jump to this Terminal tab" : "Tab not currently open")
    }

    private func inlineToggle(_ label: String, on: Bool, toggle: @escaping () -> Void) -> some View {
        Button(action: toggle) {
            HStack(spacing: 4) {
                Circle().fill(on ? Color.opAccent : Color.opDim)
                    .frame(width: 8, height: 8)
                    .overlay(on ? Circle().stroke(Color.opAccent.opacity(0.25), lineWidth: 3) : nil)
                Text(label).font(F.d(10)).foregroundStyle(on ? Color.opText : Color.opMuted)
            }
        }.buttonStyle(.plain)
    }

    private func intervalStepper(_ s: EnrolledSession) -> some View {
        HStack(spacing: 3) {
            Text("Every").font(F.d(10)).foregroundStyle(Color.opMuted)
            Button { store.updateInterval(id: s.id, minutes: max(10, s.intervalMin - 5)) } label: {
                Text("−").font(F.m(11)).foregroundStyle(Color.opText)
                    .frame(width: 16, height: 16)
                    .background(Color.opRaised2)
                    .overlay(Rectangle().stroke(Color.opBorderStrong, lineWidth: 1))
            }.buttonStyle(.plain).disabled(s.intervalMin <= 10)
            Text("\(s.intervalMin)m").font(F.m(10, .semibold)).monospacedDigit()
                .foregroundStyle(Color.opText).frame(minWidth: 26)
            Button { store.updateInterval(id: s.id, minutes: min(120, s.intervalMin + 5)) } label: {
                Text("+").font(F.m(11)).foregroundStyle(Color.opText)
                    .frame(width: 16, height: 16)
                    .background(Color.opRaised2)
                    .overlay(Rectangle().stroke(Color.opBorderStrong, lineWidth: 1))
            }.buttonStyle(.plain).disabled(s.intervalMin >= 120)
        }
    }

    private func sparkline(buckets: [Int]) -> some View {
        let maxV = max(buckets.max() ?? 1, 1)
        return HStack(spacing: 1) {
            ForEach(Array(buckets.enumerated()), id: \.offset) { _, v in
                let h = max(2, CGFloat(v) / CGFloat(maxV) * 14)
                Rectangle()
                    .fill(v > 0 ? Color.opAccent : Color.opDim.opacity(0.6))
                    .frame(width: 3, height: h)
            }
            Spacer()
        }
        .frame(height: 14)
    }

    private func editor(for s: EnrolledSession) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ruler.padding(.vertical, 2)
            field("Keystroke text",
                  buffer: keystrokeBuffer[s.id] ?? s.keystroke_text,
                  set: { keystrokeBuffer[s.id] = $0 },
                  commit: {
                      if let v = keystrokeBuffer[s.id], v != s.keystroke_text {
                          store.updateKeystrokeText(id: s.id, text: v)
                      }
                  })
            field("Cap-window message",
                  buffer: capMessageBuffer[s.id] ?? s.cap_resume_message,
                  set: { capMessageBuffer[s.id] = $0 },
                  commit: {
                      if let v = capMessageBuffer[s.id], v != s.cap_resume_message {
                          store.updateCapResumeMessage(id: s.id, text: v)
                      }
                  })
            HStack {
                Text("Marker: \(s.tab_marker)")
                    .font(F.m(9)).foregroundStyle(Color.opDim)
                    .lineLimit(1).truncationMode(.middle)
                Spacer()
                Button { store.remove(id: s.id); expanded.remove(s.id) } label: {
                    Text("Remove").font(F.d(10, .medium)).foregroundStyle(Color.opWarn)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .overlay(Rectangle().stroke(Color.opWarn.opacity(0.5), lineWidth: 1))
                }.buttonStyle(.plain)
            }
        }
    }

    private func field(_ label: String, buffer: String, set: @escaping (String) -> Void, commit: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(F.d(10)).foregroundStyle(Color.opMuted)
            TextField("", text: Binding(get: { buffer }, set: set), onCommit: commit)
                .textFieldStyle(.plain).font(F.m(11)).foregroundStyle(Color.opText)
                .padding(.horizontal, 6).padding(.vertical, 4)
                .background(Color.opSurface)
                .overlay(Rectangle().stroke(Color.opBorder, lineWidth: 1))
        }
    }

    // MARK: rail
    private var rail: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text("RECENT FIRES").font(F.d(9, .semibold)).tracking(0.8).foregroundStyle(Color.opMuted)
                ForEach(Array(logs.recentEvents.enumerated()), id: \.offset) { _, ev in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(timeFmt.string(from: ev.time)).font(F.m(10)).foregroundStyle(Color.opMuted)
                        Text(ev.id).font(F.m(10)).foregroundStyle(Color.opText)
                            .lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text(eventResultText(ev.result)).font(F.m(9, .semibold))
                            .foregroundStyle(eventResultColor(ev.result))
                    }
                    .padding(.vertical, 4)
                    .overlay(Rectangle().fill(Color.opBorder).frame(height: 1), alignment: .bottom)
                }
                if logs.recentEvents.isEmpty {
                    Text("No fires logged yet").font(F.m(10)).foregroundStyle(Color.opDim)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("BULK CONTROLS").font(F.d(9, .semibold)).tracking(0.8).foregroundStyle(Color.opMuted)
                bulkRow("All keystroke",
                        on: !store.sessions.isEmpty && store.sessions.allSatisfy { $0.keystroke_enabled }) {
                    store.setAllKeystroke(enabled: $0)
                }
                bulkRow("All cap-window",
                        on: !store.sessions.isEmpty && store.sessions.allSatisfy { $0.cap_resume_enabled }) {
                    store.setAllCapResume(enabled: $0)
                }
                HStack {
                    Text("Global stop").font(F.m(10)).foregroundStyle(Color.opMuted)
                    Spacer()
                    Toggle("", isOn: Binding(get: { store.globalStop }, set: { _ in store.toggleGlobalStop() }))
                        .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                }
            }
        }
        .padding(14)
    }

    private func bulkRow(_ label: String, on: Bool, set: @escaping (Bool) -> Void) -> some View {
        HStack {
            Text(label).font(F.m(10)).foregroundStyle(Color.opMuted)
            Spacer()
            Toggle("", isOn: Binding(get: { on }, set: set))
                .toggleStyle(.switch).controlSize(.mini).labelsHidden()
                .disabled(store.sessions.isEmpty)
        }
    }

    private func eventResultText(_ r: String) -> String {
        if r.hasPrefix("TYPED") { return "▶ TYPED" }
        if r.contains("BUSY") { return "⊘ BUSY" }
        if r.contains("NO_MATCH") { return "⚠ MISS" }
        if r == "gated" { return "⊘ gated" }
        return r.prefix(10).description
    }
    private func eventResultColor(_ r: String) -> Color {
        if r.hasPrefix("TYPED") { return Color.opAccent }
        if r.contains("NO_MATCH") { return Color.opWarn }
        return Color.opMuted
    }

    // MARK: footer
    private var footer: some View {
        HStack {
            Text("Auto-Resume Dashboard · macOS 13+").font(F.m(10)).foregroundStyle(Color.opDim)
            Spacer()
            Text("\(store.sessions.count) sessions · \(logs.recentEvents.filter { $0.result.hasPrefix("TYPED") }.count) fires logged")
                .font(F.m(10)).foregroundStyle(Color.opDim)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
    }

    // MARK: add sheet
    private var addSessionSheet: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add session manually").font(F.d(14, .semibold))
            Text("Type the part of the Terminal tab title to match. Auto-detection covers Claude tabs already.")
                .font(F.d(11)).foregroundStyle(Color.opMuted).fixedSize(horizontal: false, vertical: true)
            TextField("e.g. my-tab-title", text: $newMarker)
                .textFieldStyle(.roundedBorder).onSubmit(addSession)
            HStack {
                Spacer()
                Button("Cancel") { showAddSheet = false }
                Button("Add") { addSession() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(newMarker.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20).frame(width: 420)
        .background(Color.opSurface).foregroundStyle(Color.opText)
    }

    private func addSession() {
        let t = newMarker.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return }
        store.upsert(EnrolledSession.defaultFor(marker: t))
        newMarker = ""; showAddSheet = false
    }

    // MARK: derived

    private var filteredSessions: [EnrolledSession] {
        var arr = store.sessions
        if !searchText.isEmpty {
            let q = searchText.lowercased()
            arr = arr.filter { $0.tab_marker.lowercased().contains(q) || $0.id.lowercased().contains(q) }
        }
        switch filter {
        case .all: break
        case .live:    arr = arr.filter { liveMarkers.contains($0.tab_marker) }
        case .offline: arr = arr.filter { !liveMarkers.contains($0.tab_marker) }
        case .keystroke: arr = arr.filter { $0.keystroke_enabled }
        case .capWindow: arr = arr.filter { $0.cap_resume_enabled }
        case .recent:
            let cutoff = Date().addingTimeInterval(-3600)
            let fire = logs.lastFire
            arr = arr.filter { (fire[$0.id] ?? .distantPast) > cutoff }
        }
        return arr
    }

    private var mostRecentFireRelative: String {
        guard let mostRecent = logs.lastFire.values.max() else { return ", " }
        let dt = Date().timeIntervalSince(mostRecent)
        if dt < 60 { return "just now" }
        if dt < 3600 { return "\(Int(dt/60))m ago" }
        if dt < 86400 { return "\(Int(dt/3600))h ago" }
        return "\(Int(dt/86400))d ago"
    }
    private var mostRecentFireSub: String {
        guard let entry = logs.lastFire.max(by: { $0.value < $1.value }) else { return "no fires logged" }
        return entry.key.prefix(28).description
    }
    private func recentlyFired(_ d: Date?) -> Bool {
        guard let d else { return false }; return Date().timeIntervalSince(d) < 1800
    }

    // MARK: plumbing
    private func startTimer() {
        stopTimer()
        refreshTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in refreshAll() }
        }
    }
    private func initialBurst() {
        refreshAll()
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { Task { @MainActor in refreshAll() } }
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) { Task { @MainActor in refreshAll() } }
    }
    private func stopTimer() { refreshTimer?.invalidate(); refreshTimer = nil }

    @MainActor private func refreshAll() {
        store.load()
        store.checkEngineStatus()       // banner appears/disappears as launchd state changes
        logs.refresh()
        enumerator.refresh { [store, enumerator] in
            let added = store.autoSyncFromTabs(enumerator.tabs)
            if added > 0 { NSLog("AutoResume: auto-enrolled \(added)") }
            recomputeDerived()
        }
        // Also recompute now in case the enumerator already had data cached.
        recomputeDerived()
    }

    /// Heavy-O(N) work pulled OUT of the render path. Called from refresh +
    /// after toggle actions, never re-runs on idle SwiftUI invalidations.
    @MainActor private func recomputeDerived() {
        let markers = Set(enumerator.tabs.filter(\.isClaude).map(\.bestMarker))
        self.liveMarkers = markers
        self.frontMarker = enumerator.tabs.first(where: { $0.isClaude && $0.isFrontmost })?.bestMarker
        let cutoff = Date().addingTimeInterval(-3600)
        let lastFire = logs.lastFire
        var counts: [SessionFilter: Int] = [:]
        counts[.all] = store.sessions.count
        var live = 0, off = 0, key = 0, cap = 0, rec = 0
        for s in store.sessions {
            if markers.contains(s.tab_marker) { live += 1 } else { off += 1 }
            if s.keystroke_enabled { key += 1 }
            if s.cap_resume_enabled { cap += 1 }
            if (lastFire[s.id] ?? .distantPast) > cutoff { rec += 1 }
        }
        counts[.live] = live; counts[.offline] = off
        counts[.keystroke] = key; counts[.capWindow] = cap; counts[.recent] = rec
        self.filterCounts = counts
        if let mostRecent = lastFire.values.max() {
            let dt = Date().timeIntervalSince(mostRecent)
            if dt < 60 { lastFireRelativeCache = "just now" }
            else if dt < 3600 { lastFireRelativeCache = "\(Int(dt/60))m ago" }
            else if dt < 86400 { lastFireRelativeCache = "\(Int(dt/3600))h ago" }
            else { lastFireRelativeCache = "\(Int(dt/86400))d ago" }
            if let entry = lastFire.max(by: { $0.value < $1.value }) {
                lastFireSubCache = String(entry.key.prefix(28))
            }
        } else {
            lastFireRelativeCache = ", "
            lastFireSubCache = "no fires logged"
        }
    }

    private func jumpToTab(marker: String) {
        guard !marker.isEmpty else { return }
        let escaped = marker.replacingOccurrences(of: "\"", with: "\\\"")
        let script = """
        tell application "Terminal"
          activate
          repeat with w in windows
            repeat with t in tabs of w
              try
                set ttl to (custom title of t) as string
              on error
                set ttl to ""
              end try
              if ttl contains "\(escaped)" then
                set index of w to 1
                set selected tab of w to t
                return "OK"
              end if
            end repeat
          end repeat
          return "NO_MATCH"
        end tell
        """
        // Run + reap on a background queue to avoid zombie processes.
        // Without this, repeated jump-to-tab clicks accumulate un-reaped children.
        DispatchQueue.global(qos: .userInitiated).async {
            let task = Process()
            task.launchPath = "/usr/bin/osascript"
            task.arguments = ["-e", script]
            do {
                try task.run()
                task.waitUntilExit()
            } catch { /* osascript missing - ignore */ }
        }
    }
}
