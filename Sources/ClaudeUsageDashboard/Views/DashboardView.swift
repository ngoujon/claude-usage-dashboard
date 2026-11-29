import SwiftUI

/// Card layout sized for a 960×540 screen: the three quotas on top, then Tokens,
/// Système and Health checks. The detailed health-check list slides over the cards.
struct DashboardView: View {
    @ObservedObject var usageService: UsageService
    @ObservedObject var urlMonitor: URLMonitor
    @ObservedObject var tokenMonitor: TokenMonitor
    @StateObject private var storageMonitor = StorageMonitor()
    @State private var showingSetup = false
    @State private var isRefreshing = false
    // Remembered across launches.
    @AppStorage("showingURLSidebar") private var showingURLSidebar = false
    // Width chosen by dragging the panel's left edge, remembered across launches.
    @AppStorage("urlSidebarWidth") private var urlSidebarWidth: Double = 260
    @State private var sidebarDragStartWidth: Double?

    private static let sidebarWidthRange: ClosedRange<Double> = 180...520

    private var isURLSidebarVisible: Bool {
        showingURLSidebar && !urlMonitor.urls.isEmpty
    }

    /// The stored width can predate the current range, so it is clamped every time it is read.
    private var sidebarWidth: Double {
        min(max(urlSidebarWidth, Self.sidebarWidthRange.lowerBound), Self.sidebarWidthRange.upperBound)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 0) {
                header
                    .padding(.top, 6)
                    .padding(.bottom, 8)
                ZStack {
                    content
                    if isURLSidebarVisible {
                        sidebarOverlay
                    }
                }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: showingURLSidebar)
        .onReceive(NotificationCenter.default.publisher(for: .showSetupSheet)) { _ in
            showingSetup = true
        }
        .onAppear {
            if usageService.snapshot.errorState == .needsConfig {
                showingSetup = true
            }
        }
        .sheet(isPresented: $showingSetup) {
            SetupSheetView(usageService: usageService, isPresented: $showingSetup)
        }
    }

    // MARK: - Cards

    private var quotas: [(title: String, limit: LimitDisplay)] {
        let snapshot = usageService.snapshot
        return [("Session", snapshot.session), ("Hebdo", snapshot.weekly), ("Fable", snapshot.fable)]
            .compactMap { item in item.1.map { (item.0, $0) } }
    }

    private var siteEntries: [SiteEntry] {
        urlMonitor.urls.map { SiteEntry(url: $0, name: urlMonitor.displayName(for: $0), status: urlMonitor.statuses[$0]) }
    }

    private var content: some View {
        GeometryReader { proxy in
            // Scrolls only as a fallback when the window is smaller than the cards need.
            ScrollView {
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        if quotas.isEmpty {
                            emptyState
                        } else {
                            ForEach(quotas, id: \.title) { quota in
                                QuotaCard(title: quota.title, limit: quota.limit)
                            }
                        }
                    }
                    .frame(maxHeight: .infinity)

                    HStack(spacing: 10) {
                        TokensCard(snapshot: tokenMonitor.snapshot)
                        SystemCard(
                            cpuPercent: storageMonitor.cpuPercent,
                            memory: storageMonitor.memory,
                            storage: storageMonitor.snapshot
                        )
                        SitesCard(sites: siteEntries) {
                            showingURLSidebar.toggle()
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
                .frame(minHeight: proxy.size.height)
            }
        }
    }

    private var emptyState: some View {
        DashboardCard {
            VStack(spacing: 16) {
                Text("Aucune donnée pour l'instant")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                Button("Configurer") { showingSetup = true }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: - Health-check panel

    /// The detailed list slides over the cards instead of squeezing them.
    private var sidebarOverlay: some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.5)
                .contentShape(Rectangle())
                .onTapGesture { showingURLSidebar = false }
            urlSidebar
                .shadow(color: .black.opacity(0.6), radius: 16, x: -4)
            // Esc closes the panel.
            Button("") { showingURLSidebar = false }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .frame(width: 0, height: 0)
        }
        .transition(.opacity.combined(with: .move(edge: .trailing)))
    }

    private var urlSidebar: some View {
        let downCount = urlMonitor.urls.filter { urlMonitor.statuses[$0]?.isDown == true }.count

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(downCount == 0 ? .green : .red)
                Text("Health checks")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                if downCount > 0 {
                    Text("\(downCount)")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.red)
                        .clipShape(Capsule())
                }
                Button {
                    showingURLSidebar = false
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(7)
                        .background(Color.white.opacity(0.08))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
                .help("Fermer (Échap)")
            }
            .padding(16)

            Divider().background(Color.white.opacity(0.1))

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(urlMonitor.urls, id: \.self) { url in
                        URLStatusRow(url: url, name: urlMonitor.displayName(for: url), status: urlMonitor.statuses[url])
                        Divider().background(Color.white.opacity(0.06))
                    }
                }
                .padding(.vertical, 4)
            }
        }
        .frame(width: sidebarWidth)
        .frame(maxHeight: .infinity)
        .background(Color(white: 0.08))
        .overlay(alignment: .leading) { sidebarResizeHandle }
    }

    /// Thin strip on the panel's left edge: drag it to change the width (double-click resets it).
    private var sidebarResizeHandle: some View {
        ZStack {
            Color.clear.frame(width: 8).contentShape(Rectangle())
            Rectangle()
                .frame(width: sidebarDragStartWidth == nil ? 1 : 2)
                .foregroundStyle(Color.white.opacity(sidebarDragStartWidth == nil ? 0.08 : 0.3))
        }
        .frame(maxHeight: .infinity)
        .offset(x: -4)
        .onHover { inside in
            if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { value in
                    let start = sidebarDragStartWidth ?? sidebarWidth
                    sidebarDragStartWidth = start
                    let proposed = start - value.translation.width
                    urlSidebarWidth = min(max(proposed, Self.sidebarWidthRange.lowerBound), Self.sidebarWidthRange.upperBound)
                }
                .onEnded { _ in sidebarDragStartWidth = nil }
        )
        .onTapGesture(count: 2) { urlSidebarWidth = 260 }
        .help("Glisser pour ajuster la largeur · double-clic pour la réinitialiser")
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 16) {
            statusLine
                .font(.system(size: 21, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)

            Spacer(minLength: 8)

            refreshButton
                .fixedSize()
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }

    private func triggerRefresh() {
        guard !isRefreshing else { return }
        isRefreshing = true
        storageMonitor.refresh()
        Task {
            async let usage: Void = usageService.refresh()
            async let urls: Void = urlMonitor.checkAll()
            async let tokens: Void = tokenMonitor.refresh()
            _ = await (usage, urls, tokens)
            isRefreshing = false
        }
    }

    private var refreshButton: some View {
        Button {
            triggerRefresh()
        } label: {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: 18, weight: .semibold))
                .rotationEffect(.degrees(isRefreshing ? 360 : 0))
                .animation(isRefreshing ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default, value: isRefreshing)
                .foregroundStyle(.white)
                .padding(10)
                .background(Color.white.opacity(0.08))
                .clipShape(Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.space, modifiers: [])
        .help("Rafraîchir maintenant (barre d'espace)")
    }

    @ViewBuilder
    private var statusLine: some View {
        switch usageService.snapshot.errorState {
        case .unauthorized:
            Label("Session expirée — reconfigure la commande cURL", systemImage: "lock.fill")
                .foregroundStyle(.orange)
        case .networkError:
            Label("Erreur réseau — nouvelle tentative dans quelques secondes", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        case .needsConfig, .none:
            if let last = usageService.snapshot.lastUpdated {
                Text("Mis à jour à \(last.formatted(date: .omitted, time: .standard))")
                    .foregroundStyle(.gray)
            }
        }
    }
}

// MARK: - Building blocks

/// Rounded tile every block of the dashboard sits in.
private struct DashboardCard<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color.white.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

private struct CardTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.gray)
            .lineLimit(1)
    }
}

/// Small uppercase caption above a figure (same style as the former column headers).
private struct FieldLabel: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.white.opacity(0.4))
            .textCase(.uppercase)
            .lineLimit(1)
    }
}

/// Horizontal gauge: the track is a faint step of the fill's own color, and an optional
/// white tick marks a reference point (where usage should be at this point of the period).
private struct Meter: View {
    let percent: Double
    let color: Color
    var marker: Double?
    var height: CGFloat = 10

    private static func fraction(_ value: Double) -> CGFloat {
        CGFloat(min(max(value, 0), 100) / 100)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.2))
                Capsule()
                    .fill(color)
                    .frame(width: percent > 0 ? max(width * Self.fraction(percent), height) : 0)
                if let marker {
                    RoundedRectangle(cornerRadius: 1)
                        .fill(Color.white.opacity(0.9))
                        .frame(width: 3, height: height + 8)
                        .offset(x: min(max(width * Self.fraction(marker) - 1.5, 0), width - 3))
                }
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.3), value: percent)
    }
}

// MARK: - Quota card

private struct QuotaCard: View {
    let title: String
    let limit: LimitDisplay

    private var color: Color {
        guard let pace = limit.pace else { return .blue }
        if pace.delta > PaceCalculator.paceTolerance { return .red }
        if pace.delta < -PaceCalculator.paceTolerance { return .green }
        return .blue
    }

    private var rhythmText: String {
        guard let pace = limit.pace else { return "Rythme inconnu" }
        if pace.delta > PaceCalculator.paceTolerance {
            return "En avance de \(Int(pace.delta.rounded()))pts"
        } else if pace.delta < -PaceCalculator.paceTolerance {
            return "En retard de \(Int(abs(pace.delta).rounded()))pts"
        }
        return "Dans le rythme"
    }

    /// Shorter badge used only when the card is too narrow for the full sentence.
    private var compactRhythmText: String {
        guard let pace = limit.pace else { return "?" }
        if pace.delta > PaceCalculator.paceTolerance { return "+\(Int(pace.delta.rounded()))pts" }
        if pace.delta < -PaceCalculator.paceTolerance { return "−\(Int(abs(pace.delta).rounded()))pts" }
        return "OK"
    }

    private var rhythmIcon: String {
        guard let pace = limit.pace else { return "questionmark.circle.fill" }
        if pace.delta > PaceCalculator.paceTolerance { return "arrow.up.circle.fill" }
        if pace.delta < -PaceCalculator.paceTolerance { return "arrow.down.circle.fill" }
        return "arrow.right.circle.fill"
    }

    /// Where usage will land at reset at the current pace (same figure as "Projection").
    private var projectedPercent: Double? {
        limit.pace?.projectedPercent
    }

    private var projectionText: String {
        guard let pace = limit.pace else { return "—" }
        return pace.projectedPercent < 999 ? "\(Int(pace.projectedPercent.rounded()))%" : ">999%"
    }

    /// Only meaningful while ahead of pace (projection > 100%, i.e. pauseNeeded > 0); "N/A" otherwise.
    private var pauseText: String {
        guard let pace = limit.pace, pace.pauseNeeded > 0 else { return "N/A" }
        return PaceCalculator.formatDuration(pace.pauseNeeded)
    }

    var body: some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    CardTitle(title)
                    Spacer(minLength: 4)
                    ViewThatFits(in: .horizontal) {
                        rhythmBadge(rhythmText)
                        rhythmBadge(compactRhythmText)
                    }
                }

                HStack(alignment: .lastTextBaseline, spacing: 8) {
                    Text(limit.formattedPercent)
                        .font(.system(size: 48, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .minimumScaleFactor(0.6)
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 0) {
                        FieldLabel("Projection")
                        Text(projectionText)
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .minimumScaleFactor(0.6)
                    }
                }
                .lineLimit(1)
                .padding(.top, 2)

                Meter(percent: limit.percent, color: color, marker: projectedPercent)
                    .padding(.top, 6)
                    .help("Trait blanc : où tu arriveras au reset si tu continues au même rythme (Projection).")

                // Legend for the white tick, so it doesn't need a tooltip to be understood.
                if let projectedPercent {
                    HStack(spacing: 5) {
                        Spacer(minLength: 0)
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Color.white.opacity(0.9))
                            .frame(width: 3, height: 11)
                        Text(projectedPercent > 100 ? "projection au reset : au-delà de 100%" : "projection au reset")
                            .font(.system(size: 12, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                    .padding(.top, 6)
                }

                Spacer(minLength: 12)

                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 1) {
                        FieldLabel("Reset")
                        TimelineView(.periodic(from: .now, by: 1)) { context in
                            Text(PaceCalculator.formatCountdown(limit.resetsAt, now: context.date))
                                .font(.system(size: 24, weight: .bold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                    Spacer(minLength: 4)
                    VStack(alignment: .trailing, spacing: 1) {
                        FieldLabel("Pause")
                        Text(pauseText)
                            .font(.system(size: 20, weight: .semibold, design: .rounded))
                            .foregroundStyle(pauseText == "N/A" ? .white.opacity(0.4) : .orange)
                            .lineLimit(1)
                    }
                }

                Text(PaceCalculator.formatAbsoluteReset(limit.resetsAt))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .truncationMode(.tail)
                    .padding(.top, 2)
            }
        }
    }

    private func rhythmBadge(_ text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: rhythmIcon)
            Text(text)
        }
        .font(.system(size: 14, weight: .semibold))
        .foregroundStyle(color)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(color.opacity(0.15))
        .clipShape(Capsule())
        .lineLimit(1)
        .fixedSize()
    }
}

// MARK: - Tokens card

/// Live token footprint of the Claude Code sessions currently running on this machine.
private struct TokensCard: View {
    let snapshot: TokenUsageSnapshot

    private var isIdle: Bool { snapshot.activeCount == 0 }

    private var sessionsText: String {
        switch snapshot.activeCount {
        case 0: return "aucune session"
        case 1: return "1 session"
        default: return "\(snapshot.activeCount) sessions"
        }
    }

    var body: some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    CardTitle("Tokens")
                    Spacer(minLength: 4)
                    Text(sessionsText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(isIdle ? 0.3 : 0.5))
                        .lineLimit(1)
                }

                rateLine(icon: "arrow.down", tint: .blue, text: TokenMonitor.formatRate(snapshot.inputRate), caption: "in · moy. 60 s")
                rateLine(icon: "arrow.up", tint: .purple, text: TokenMonitor.formatRate(snapshot.outputRate), caption: "out · moy. 60 s")

                Spacer(minLength: 0)
                cumulLine
            }
        }
    }

    private func rateLine(icon: String, tint: Color, text: String, caption: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(isIdle ? Color.white.opacity(0.25) : tint)
            Text(isIdle ? "—" : text)
                .font(.system(size: 26, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(isIdle ? .white.opacity(0.35) : .white)
                .minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            Text(caption)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.4))
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private var cumulLine: some View {
        if let top = snapshot.topSession {
            VStack(alignment: .leading, spacing: 1) {
                Text("cumul ↓ \(TokenMonitor.formatTokens(snapshot.contextTokens)) · ↑ \(TokenMonitor.formatTokens(snapshot.outputTokens))")
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.5))
                Text(top.project)
                    .foregroundStyle(.white.opacity(0.4))
                    .truncationMode(.middle)
            }
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .help("Cumul contexte envoyé et tokens générés par les sessions actives — la plus active : \(top.project)")
        } else {
            Text("cumul —")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.3))
        }
    }
}

// MARK: - System card

/// CPU, RAM and startup disk as a list of meters with aligned figures.
private struct SystemCard: View {
    let cpuPercent: Double?
    let memory: MemorySnapshot?
    let storage: StorageSnapshot?

    var body: some View {
        DashboardCard {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    CardTitle("Système")
                    Spacer(minLength: 4)
                    Text("\(ProcessInfo.processInfo.activeProcessorCount) cœurs")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.5))
                        .lineLimit(1)
                }

                meterRow(
                    "CPU", percent: cpuPercent, thresholds: (60, 85),
                    help: "Part de tous les cœurs occupée sur les 2 dernières secondes"
                )
                meterRow(
                    "RAM", percent: memory?.usedPercent, thresholds: (75, 90),
                    help: memory.map {
                        "Mémoire utilisée : \(MemorySnapshot.formatBytes($0.usedBytes)) sur \(MemorySnapshot.formatBytes($0.totalBytes)) (apps + système + compressée)"
                    } ?? "Mémoire vive"
                )
                meterRow(
                    "Disque", percent: storage?.usedPercent, thresholds: (75, 90),
                    help: storage.map {
                        "Disque système : \(StorageSnapshot.formatBytes($0.usedBytes)) utilisés sur \(StorageSnapshot.formatBytes($0.totalBytes))"
                    } ?? "Disque système"
                )

                Spacer(minLength: 0)
                Text(detailText)
                    .font(.system(size: 13, weight: .medium))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.5))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private var detailText: String {
        var parts: [String] = []
        if let memory {
            parts.append("RAM \(MemorySnapshot.formatBytes(memory.usedBytes)) / \(MemorySnapshot.formatBytes(memory.totalBytes))")
        }
        if let storage {
            parts.append("\(StorageSnapshot.formatBytes(storage.availableBytes)) libres")
        }
        return parts.isEmpty ? "—" : parts.joined(separator: " · ")
    }

    private func meterRow(_ label: String, percent: Double?, thresholds: (warning: Double, critical: Double), help: String) -> some View {
        let color: Color = {
            guard let percent else { return .gray }
            if percent >= thresholds.critical { return .red }
            if percent >= thresholds.warning { return .orange }
            return .green
        }()

        return HStack(spacing: 10) {
            Text(label)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.gray)
                .frame(width: 54, alignment: .leading)
            Meter(percent: percent ?? 0, color: color, height: 8)
            Text(percent.map { "\(Int($0.rounded()))%" } ?? "—")
                .font(.system(size: 18, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white)
                .frame(width: 48, alignment: .trailing)
        }
        .lineLimit(1)
        .help(help)
    }
}

// MARK: - Health-check summary card

private struct SiteEntry: Identifiable {
    let url: String
    let name: String
    let status: MonitoredURLStatus?

    var id: String { url }
}

/// At-a-glance status of every monitored site; a click opens the detailed list.
private struct SitesCard: View {
    let sites: [SiteEntry]
    let openList: () -> Void

    private var downSites: [SiteEntry] { sites.filter { $0.status?.isDown == true } }
    private var upCount: Int { sites.filter { $0.status?.isDown == false }.count }
    private var lastCheck: Date? { sites.compactMap { $0.status?.lastCheck }.max() }

    var body: some View {
        Button(action: openList) {
            DashboardCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        CardTitle("Health checks")
                        Spacer(minLength: 4)
                        if !sites.isEmpty {
                            HStack(spacing: 3) {
                                Text("Liste")
                                Image(systemName: "chevron.right")
                            }
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                        }
                    }

                    summaryLine

                    if !sites.isEmpty {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 11, maximum: 11), spacing: 6)], alignment: .leading, spacing: 6) {
                            ForEach(sites) { site in
                                Circle()
                                    .fill(dotColor(site.status))
                                    .frame(width: 11, height: 11)
                                    .help(site.name)
                            }
                        }
                    }

                    Spacer(minLength: 0)
                    footerLine
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(sites.isEmpty)
        .help(sites.isEmpty ? "Aucun site surveillé" : "Afficher la liste des health checks")
    }

    @ViewBuilder
    private var summaryLine: some View {
        // Status = colored icon + plain text label, never color alone.
        Group {
            if sites.isEmpty {
                statusLabel("Aucun site surveillé", icon: "minus.circle", tint: .gray)
                    .opacity(0.6)
            } else if !downSites.isEmpty {
                statusLabel(downSites.count == 1 ? "1 site en panne" : "\(downSites.count) sites en panne", icon: "xmark.octagon.fill", tint: .red)
            } else if upCount < sites.count {
                statusLabel("Vérification…", icon: "clock", tint: .gray)
            } else {
                statusLabel("\(upCount)/\(sites.count) en ligne", icon: "checkmark.circle.fill", tint: .green)
            }
        }
        .font(.system(size: 20, weight: .semibold))
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }

    @ViewBuilder
    private var footerLine: some View {
        TimelineView(.periodic(from: .now, by: 5)) { context in
            Group {
                if let first = downSites.first {
                    let since = first.status?.downSince.map { " · depuis \(durationText(since: $0, now: context.date))" } ?? ""
                    let more = downSites.count > 1 ? " +\(downSites.count - 1)" : ""
                    Text("\(first.name)\(since)\(more)")
                        .foregroundStyle(.red.opacity(0.9))
                } else if let lastCheck {
                    Text("Vérifiés \(relativeTimeText(since: lastCheck, now: context.date))")
                        .foregroundStyle(.white.opacity(0.5))
                } else {
                    Text(" ")
                }
            }
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .truncationMode(.tail)
        }
    }

    private func statusLabel(_ text: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).foregroundStyle(.white)
        }
    }

    private func dotColor(_ status: MonitoredURLStatus?) -> Color {
        guard let status else { return .gray }
        return status.isDown ? .red : .green
    }
}

// MARK: - Health-check list row

private struct URLStatusRow: View {
    let url: String
    let name: String
    let status: MonitoredURLStatus?

    private var dotColor: Color {
        guard let status else { return .gray }
        return status.isDown ? .red : .green
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 15)) { context in
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: 8) {
                    Text(name)
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(name)

                    Spacer()

                    Circle()
                        .fill(dotColor)
                        .frame(width: 8, height: 8)
                        .help(downSinceHelpText(now: context.date))
                }

                Text(url)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(url)

                if let lastCheck = status?.lastCheck {
                    HStack(alignment: .top, spacing: 8) {
                        Text(lastCheck.formatted(date: .numeric, time: .standard))
                            .font(.system(size: 13))
                            .foregroundStyle(.white.opacity(0.45))
                            .lineLimit(1)

                        Spacer()

                        Text(relativeTimeText(since: lastCheck, now: context.date))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                } else {
                    Text("en attente…")
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.4))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func downSinceHelpText(now: Date) -> String {
        guard status?.isDown == true else { return "En ligne" }
        guard let downSince = status?.downSince else { return "Hors ligne" }
        return "Hors ligne depuis \(durationText(since: downSince, now: now))"
    }
}

// MARK: - Time formatting

private func relativeTimeText(since date: Date, now: Date) -> String {
    let seconds = max(Int(now.timeIntervalSince(date)), 0)
    if seconds < 60 { return "il y a \(seconds)s" }
    let minutes = seconds / 60
    if minutes < 60 { return "il y a \(minutes) min" }
    let hours = minutes / 60
    return "il y a \(hours) h"
}

private func durationText(since date: Date, now: Date) -> String {
    let seconds = max(Int(now.timeIntervalSince(date)), 0)
    if seconds < 60 { return "\(seconds) s" }
    let minutes = seconds / 60
    if minutes < 60 { return "\(minutes) min" }
    let hours = minutes / 60
    if hours < 24 { return "\(hours) h" }
    let days = hours / 24
    let remainingHours = hours % 24
    if remainingHours == 0 { return "\(days) j" }
    return "\(days) j \(remainingHours) h"
}
