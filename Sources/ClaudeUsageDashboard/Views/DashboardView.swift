import SwiftUI

struct DashboardView: View {
    @ObservedObject var usageService: UsageService
    @ObservedObject var urlMonitor: URLMonitor
    @ObservedObject var tokenMonitor: TokenMonitor
    @StateObject private var storageMonitor = StorageMonitor()
    @State private var showingSetup = false
    @State private var isRefreshing = false
    // Remembered across launches; closed by default so the projection column stays visible.
    @AppStorage("showingURLSidebar") private var showingURLSidebar = false
    // Width chosen by dragging the sidebar's left edge, remembered across launches.
    @AppStorage("urlSidebarWidth") private var urlSidebarWidth: Double = 260
    @State private var sidebarDragStartWidth: Double?

    private static let sidebarWidthRange: ClosedRange<Double> = 180...520

    private var isURLSidebarVisible: Bool {
        showingURLSidebar && !urlMonitor.urls.isEmpty
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // The header sits above everything at full window width so its buttons stay
            // on screen even when the KPI rows are wider than a small display.
            VStack(spacing: 0) {
                header
                    .padding(.top, 6)
                    .padding(.bottom, 6)
                HStack(spacing: 0) {
                    content
                        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
                        .clipped()
                    if isURLSidebarVisible {
                        urlSidebar
                            .transition(.move(edge: .trailing))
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
        .frame(width: urlSidebarWidth)
        .frame(maxHeight: .infinity)
        .background(Color.white.opacity(0.04))
        .overlay(alignment: .leading) { sidebarResizeHandle }
    }

    /// Thin strip on the sidebar's left edge: drag it to change the width (double-click resets it).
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
                    let start = sidebarDragStartWidth ?? urlSidebarWidth
                    sidebarDragStartWidth = start
                    let proposed = start - value.translation.width
                    urlSidebarWidth = min(max(proposed, Self.sidebarWidthRange.lowerBound), Self.sidebarWidthRange.upperBound)
                }
                .onEnded { _ in sidebarDragStartWidth = nil }
        )
        .onTapGesture(count: 2) { urlSidebarWidth = 260 }
        .help("Glisser pour ajuster la largeur · double-clic pour la réinitialiser")
    }

    @ViewBuilder
    private var content: some View {
        let hasData = usageService.snapshot.session != nil
            || usageService.snapshot.weekly != nil
            || usageService.snapshot.fable != nil

        ScrollView {
            VStack(spacing: 12) {
                if hasData {
                    VStack(spacing: 6) {
                        KPIHeaderRow(showingResetAndProjection: !isURLSidebarVisible)
                        VStack(spacing: 10) {
                            if let session = usageService.snapshot.session {
                                KPIRow(title: "Session", limit: session, showingResetAndProjection: !isURLSidebarVisible)
                            }
                            if let weekly = usageService.snapshot.weekly {
                                KPIRow(title: "Hebdo", limit: weekly, showingResetAndProjection: !isURLSidebarVisible)
                            }
                            if let fable = usageService.snapshot.fable {
                                KPIRow(title: "Fable", limit: fable, showingResetAndProjection: !isURLSidebarVisible)
                            }
                            TokenRow(snapshot: tokenMonitor.snapshot, showingResetAndProjection: !isURLSidebarVisible)
                            systemRows
                        }
                    }
                    .padding(.horizontal, 16)
                } else {
                    emptyState
                }
            }
            .padding(.bottom, 16)
        }
    }

    @ViewBuilder
    private var systemRows: some View {
        let compact = !isURLSidebarVisible
        if let cpu = storageMonitor.cpuPercent {
            SystemMetricRow(
                title: "CPU",
                subtitle: "\(ProcessInfo.processInfo.activeProcessorCount) cœurs",
                percent: cpu,
                thresholds: (60, 85),
                badgeIcon: "cpu.fill",
                badgeText: "\(Int((100 - cpu).rounded()))% libre",
                detailText: "moy. sur 2 s",
                helpText: "Part de tous les cœurs occupée sur les 2 dernières secondes",
                showingResetAndProjection: compact
            )
        }
        if let memory = storageMonitor.memory {
            SystemMetricRow(
                title: "RAM",
                subtitle: "mémoire vive",
                percent: memory.usedPercent,
                thresholds: (75, 90),
                badgeIcon: "memorychip.fill",
                badgeText: "\(MemorySnapshot.formatBytes(max(memory.totalBytes - memory.usedBytes, 0))) libres",
                detailText: "\(MemorySnapshot.formatBytes(memory.usedBytes)) / \(MemorySnapshot.formatBytes(memory.totalBytes))",
                helpText: "Mémoire utilisée (apps + système + compressée), comme le Moniteur d'activité",
                showingResetAndProjection: compact
            )
        }
        if let storage = storageMonitor.snapshot {
            SystemMetricRow(
                title: "Stockage",
                subtitle: "disque système",
                percent: storage.usedPercent,
                thresholds: (75, 90),
                badgeIcon: "internaldrive.fill",
                badgeText: "\(StorageSnapshot.formatBytes(storage.availableBytes)) libres",
                detailText: "\(StorageSnapshot.formatBytes(storage.usedBytes)) / \(StorageSnapshot.formatBytes(storage.totalBytes))",
                helpText: "\(StorageSnapshot.formatBytes(storage.availableBytes)) disponibles sur \(StorageSnapshot.formatBytes(storage.totalBytes))",
                showingResetAndProjection: compact
            )
        }
    }

    private var header: some View {
        HStack(spacing: 16) {
            statusLine
                .font(.system(size: 21, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)

            Spacer(minLength: 8)

            if !urlMonitor.urls.isEmpty {
                urlSidebarToggle
                    .fixedSize()
            }

            refreshButton
                .fixedSize()
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }

    private var urlSidebarToggle: some View {
        let downCount = urlMonitor.urls.filter { urlMonitor.statuses[$0]?.isDown == true }.count

        return Button {
            showingURLSidebar.toggle()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "waveform.path.ecg")
                Text("\(urlMonitor.urls.count)")
                    .font(.system(size: 15, weight: .bold))
            }
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background((downCount == 0 ? Color.green : Color.red).opacity(0.2))
            .clipShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(showingURLSidebar ? "Masquer les health checks" : "Afficher les health checks")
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

    private var emptyState: some View {
        VStack(spacing: 16) {
            Text("Aucune donnée pour l'instant")
                .foregroundStyle(.white)
            Button("Configurer") { showingSetup = true }
        }
        .padding(.top, 60)
    }
}

private enum KPIColumn {
    static let title: CGFloat = 100
    static let usage: CGFloat = 80 + 8 + 110
    static let rhythm: CGFloat = 150
    static let reset: CGFloat = 230
    static let projection: CGFloat = 85
    static let pause: CGFloat = 90
}

private struct KPIHeaderRow: View {
    let showingResetAndProjection: Bool

    var body: some View {
        HStack(spacing: 16) {
            Text("").frame(width: KPIColumn.title, alignment: .leading)
            Text("Utilisation").frame(width: KPIColumn.usage, alignment: .center)
            Text("Rythme").frame(width: KPIColumn.rhythm, alignment: .center)
            if showingResetAndProjection {
                Text("Reset").frame(width: KPIColumn.reset, alignment: .center)
                Text("Projection").frame(width: KPIColumn.projection, alignment: .center)
                Text("Pause").frame(width: KPIColumn.pause, alignment: .center)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white.opacity(0.4))
        .textCase(.uppercase)
        .padding(.horizontal, 16)
    }
}

private struct KPIRow: View {
    let title: String
    let limit: LimitDisplay
    let showingResetAndProjection: Bool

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

    private var rhythmIcon: String {
        guard let pace = limit.pace else { return "questionmark.circle.fill" }
        if pace.delta > PaceCalculator.paceTolerance { return "arrow.up.circle.fill" }
        if pace.delta < -PaceCalculator.paceTolerance { return "arrow.down.circle.fill" }
        return "arrow.right.circle.fill"
    }

    private let progressBarWidth: CGFloat = 110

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
        HStack(spacing: 16) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.gray)
                .lineLimit(1)
                .frame(width: KPIColumn.title, alignment: .leading)

            HStack(spacing: 8) {
                Text(limit.formattedPercent)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 80, alignment: .leading)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.1))
                        .frame(width: progressBarWidth)
                    Capsule()
                        .fill(color)
                        .frame(width: progressBarWidth * min(limit.percent / 100, 1))
                }
                .frame(width: progressBarWidth, height: 8)
            }
            .frame(width: KPIColumn.usage, alignment: .leading)

            HStack(spacing: 5) {
                Image(systemName: rhythmIcon)
                Text(rhythmText)
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(color.opacity(0.15))
            .clipShape(Capsule())
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(width: KPIColumn.rhythm, alignment: .leading)

            if showingResetAndProjection {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    VStack(alignment: .center, spacing: 2) {
                        Text(PaceCalculator.formatCountdown(limit.resetsAt, now: context.date))
                            .font(.system(size: 24, weight: .bold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text(PaceCalculator.formatAbsoluteReset(limit.resetsAt))
                            .font(.system(size: 16, weight: .medium))
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(1)
                    }
                }
                .frame(width: KPIColumn.reset, alignment: .center)

                Text(projectionText)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .frame(width: KPIColumn.projection, alignment: .leading)

                Text(pauseText)
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundStyle(pauseText == "N/A" ? .white.opacity(0.4) : .white)
                    .lineLimit(1)
                    .frame(width: KPIColumn.pause, alignment: .leading)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}


/// Live token footprint of the Claude Code sessions currently running on this machine.
private struct TokenRow: View {
    let snapshot: TokenUsageSnapshot
    let showingResetAndProjection: Bool

    private var isIdle: Bool { snapshot.activeCount == 0 }

    private var sessionsText: String {
        switch snapshot.activeCount {
        case 0: return "aucune session"
        case 1: return "1 session"
        default: return "\(snapshot.activeCount) sessions"
        }
    }

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Tokens")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.gray)
                Text(sessionsText)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(isIdle ? 0.3 : 0.5))
            }
            .lineLimit(1)
            .frame(width: KPIColumn.title, alignment: .leading)

            tokenFigure(
                icon: "arrow.down",
                tint: .blue,
                text: TokenMonitor.formatRate(snapshot.inputRate),
                caption: "in · moy. 60 s"
            )
            .frame(width: KPIColumn.usage, alignment: .leading)

            tokenFigure(
                icon: "arrow.up",
                tint: .purple,
                text: TokenMonitor.formatRate(snapshot.outputRate),
                caption: "out · moy. 60 s"
            )
            .frame(width: KPIColumn.rhythm, alignment: .leading)

            if showingResetAndProjection {
                topSessionDetail
                    .frame(width: KPIColumn.reset, alignment: .center)
                Spacer().frame(width: KPIColumn.projection)
                Spacer().frame(width: KPIColumn.pause)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func tokenFigure(icon: String, tint: Color, text: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(isIdle ? Color.white.opacity(0.25) : tint)
                Text(isIdle ? "—" : text)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(isIdle ? .white.opacity(0.35) : .white)
            }
            Text(caption)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(0.4))
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private var topSessionDetail: some View {
        if let top = snapshot.topSession {
            VStack(spacing: 2) {
                Text("↓ \(TokenMonitor.formatTokens(snapshot.contextTokens)) · ↑ \(TokenMonitor.formatTokens(snapshot.outputTokens))")
                    .font(.system(size: 16, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
                Text("cumul · \(top.project)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.45))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .help("Cumul contexte envoyé et tokens générés par les sessions actives — la plus active : \(top.project)")
        } else {
            Text("—")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(.white.opacity(0.3))
        }
    }
}

/// One machine metric (CPU, RAM, disk): a percentage, a gauge, a badge and a detail line.
private struct SystemMetricRow: View {
    let title: String
    let subtitle: String
    let percent: Double
    /// Gauge turns orange from the first value, red from the second.
    let thresholds: (warning: Double, critical: Double)
    let badgeIcon: String
    let badgeText: String
    let detailText: String
    let helpText: String
    let showingResetAndProjection: Bool

    private let progressBarWidth: CGFloat = 110

    private var color: Color {
        if percent >= thresholds.critical { return .red }
        if percent >= thresholds.warning { return .orange }
        return .green
    }

    var body: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.gray)
                Text(subtitle)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.5))
            }
            .lineLimit(1)
            .frame(width: KPIColumn.title, alignment: .leading)

            HStack(spacing: 8) {
                Text("\(Int(percent.rounded()))%")
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: 80, alignment: .leading)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.1))
                        .frame(width: progressBarWidth)
                    Capsule()
                        .fill(color)
                        .frame(width: progressBarWidth * min(max(percent, 0) / 100, 1))
                }
                .frame(width: progressBarWidth, height: 8)
                .animation(.easeOut(duration: 0.3), value: percent)
            }
            .frame(width: KPIColumn.usage, alignment: .leading)

            HStack(spacing: 5) {
                Image(systemName: badgeIcon)
                Text(badgeText)
            }
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(color)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(color.opacity(0.15))
            .clipShape(Capsule())
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .frame(width: KPIColumn.rhythm, alignment: .leading)

            if showingResetAndProjection {
                Text(detailText)
                    .font(.system(size: 16, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .frame(width: KPIColumn.reset, alignment: .center)
                Spacer().frame(width: KPIColumn.projection)
                Spacer().frame(width: KPIColumn.pause)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .help(helpText)
    }
}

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

                        Text(Self.relativeText(since: lastCheck, now: context.date))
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

    private static func relativeText(since date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 60 { return "il y a \(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "il y a \(minutes) min" }
        let hours = minutes / 60
        return "il y a \(hours) h"
    }

    private func downSinceHelpText(now: Date) -> String {
        guard status?.isDown == true else { return "En ligne" }
        guard let downSince = status?.downSince else { return "Hors ligne" }
        return "Hors ligne depuis \(Self.durationText(since: downSince, now: now))"
    }

    private static func durationText(since date: Date, now: Date) -> String {
        let seconds = Int(now.timeIntervalSince(date))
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
}
