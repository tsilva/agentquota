import AppKit
import SwiftUI

struct MenuBarContentView: View {
    @ObservedObject var runtime: AgentQuotaRuntime
    let openSettings: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            header
            if let store = runtime.selectedStore {
                details(store)
            } else {
                overview
            }
            footer
        }
        .padding(20)
        .frame(width: 400)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 4) {
                    if let provider = runtime.selection {
                        ProviderIcon(provider: provider)
                    } else {
                        Image(systemName: "square.3.layers.3d")
                    }
                    Menu {
                        Picker("Provider", selection: $runtime.selection) {
                            Label("All providers", systemImage: "square.3.layers.3d")
                                .tag(QuotaProvider?.none)
                            ForEach(runtime.stores, id: \.provider) { store in
                                Label(menuLabel(store), systemImage: store.provider.symbol)
                                    .tag(Optional(store.provider))
                            }
                        }
                        .pickerStyle(.inline)
                    } label: {
                        Text(runtime.selection?.rawValue ?? "All providers")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.visible)
                    .controlSize(.large)
                    .fixedSize()
                    .help("Choose the quota shown in the menu bar")
                }
                .font(.title2.weight(.semibold))
                if let store = runtime.selectedStore {
                    HStack(spacing: 6) {
                        statusDot(store)
                        Text(statusText(store))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Spacer()
            Button(action: openSettings) {
                Image(systemName: "gearshape")
                    .font(.title3)
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.borderless)
            .help("Settings")
            .accessibilityLabel("Settings")
            .keyboardShortcut(",", modifiers: .command)
        }
    }

    private func menuLabel(_ store: QuotaStore) -> String {
        let value = store.snapshot == nil ? store.connectionState.label : store.menuBarText
        return "\(store.provider.rawValue)   \(value)" + (store.isSnapshotStale ? " (cached)" : "")
    }

    private func statusText(_ store: QuotaStore) -> String {
        let name = store.provider == .claude ? "Claude Code" : (store.snapshot?.planName ?? "Plan unavailable")
        let state = store.isSnapshotStale ? "Cached" :
            (store.provider == .claude && store.connectionState.isConnected ? "Reporting" : store.connectionState.label)
        return "\(name) · \(state)"
    }

    private func statusDot(_ store: QuotaStore) -> some View {
        let color: Color = store.isSnapshotStale || store.connectionState.recoveryMessage != nil
            ? .orange : (store.connectionState.isConnected ? .green : .secondary)
        return Circle().fill(color).frame(width: 7, height: 7)
    }

    @ViewBuilder
    private func details(_ store: QuotaStore) -> some View {
        if let snapshot = store.snapshot {
            ForEach(snapshot.windows, id: \.id) { window in
                if window.id != snapshot.windows.first?.id { Divider() }
                QuotaWindowView(window: window, now: store.currentDate,
                                color: Color(nsColor: store.provider.meterColor),
                                forecastDate: store.forecastDate)
            }
        } else if store.provider == .claude {
            if runtime.claudePoller.isChecking {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Checking Claude usage…")
                }
            } else if runtime.claudePoller.issue == nil {
                Text(runtime.claudePoller.directory == nil
                     ? "Choose a trusted Claude Code folder in Settings for automatic refreshes."
                     : "Turn on Check every minute in Claude Code settings to resume automatic checks.")
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else if store.connectionState.recoveryMessage == nil {
            HStack {
                ProgressView().controlSize(.small)
                Text(store.connectionState.label).foregroundStyle(.secondary)
            }
        }

        if store.provider == .claude, let issue = runtime.claudePoller.issue {
            Label(issue, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }

        if let message = store.connectionState.recoveryMessage {
            VStack(alignment: .leading, spacing: 12) {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Retry") { store.retry() }.buttonStyle(.borderedProminent)
            }
            .padding(12)
            .background(.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        } else if store.isSnapshotStale {
            Label(store.provider == .claude
                  ? "Forecast based on the last Claude Code report."
                  : "Showing cached quota from more than two minutes ago.",
                  systemImage: "clock")
                .font(.callout)
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var overview: some View {
        ForEach(runtime.stores, id: \.provider) { store in
            if store.provider != runtime.stores.first?.provider { Divider() }
            Button {
                runtime.selection = store.provider
            } label: {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        ProviderIcon(provider: store.provider)
                        Text(store.provider.rawValue)
                        statusDot(store)
                        Spacer()
                        if store.isSnapshotStale {
                            Text("Cached").font(.caption).foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right").font(.callout).foregroundStyle(.secondary)
                    }
                    .font(.title2.weight(.semibold))
                    if let snapshot = store.snapshot {
                        ForEach(snapshot.windows) { window in
                            VStack(spacing: 5) {
                                HStack {
                                    Text(window.durationLabel)
                                    Spacer()
                                    Text("\(window.remainingPercent)% remaining").monospacedDigit()
                                }
                                .font(.body.weight(.medium))
                                QuotaUsageBar(
                                    usedPercent: Double(100 - window.remainingPercent),
                                    projection: store.forecastDate.flatMap { window.usageProjection(relativeTo: $0) },
                                    color: Color(nsColor: store.provider.meterColor), compact: true
                                )
                            }
                        }
                    } else {
                        Text(store.connectionState == .waitingForClaude ? "Set up Claude Code" : store.connectionState.label)
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(statusText(store)) · \(store.lastUpdatedDescription)")
            .accessibilityHint("Show \(store.provider.rawValue) details")
        }
    }

    private var footer: some View {
        let refreshing = runtime.claudePoller.isChecking || runtime.stores.contains { $0.isRefreshing }
        let meter = runtime.meterStore
        return VStack(spacing: 12) {
            Divider()
            HStack(spacing: 8) {
                Button(action: runtime.refresh) {
                    Image(systemName: "arrow.clockwise")
                        .symbolEffect(.rotate.clockwise, options: .repeat(.continuous), isActive: refreshing)
                }
                .buttonStyle(.borderless)
                .help("Refresh quota")
                .accessibilityLabel("Refresh quota")
                Text(meter.lastUpdatedDescription)
                    .foregroundStyle(.secondary)
                    .font(.callout)
                    .help("Menu bar · \(meter.provider.rawValue)")
                    .accessibilityLabel("\(meter.provider.rawValue) · \(meter.lastUpdatedDescription)")
                Spacer()
            }
        }
    }
}

private struct QuotaWindowView: View {
    let window: QuotaWindow
    let now: Date
    let color: Color
    let forecastDate: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(window.durationLabel == "Quota window" ? "Quota window" : "\(window.durationLabel) quota")
                    .font(.headline)
                Spacer()
                Text("\(window.remainingPercent)% remaining")
                    .font(.headline)
                    .monospacedDigit()
            }

            ZStack(alignment: .bottomLeading) {
                QuotaUsageBar(
                    usedPercent: Double(100 - window.remainingPercent),
                    projection: projection, color: color
                )
                usageLegend
                    .padding(.trailing, 100)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(forecastSummary)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(forecastColor)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .help(forecastHelp)
            .accessibilityElement(children: .combine)

            Text(window.resetCountdown(relativeTo: now))
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .help(window.localResetDescription())
        }
    }

    private var forecast: QuotaExhaustionForecast {
        forecastDate.map { window.exhaustionForecast(relativeTo: $0) } ?? .unavailable
    }

    private var projection: QuotaUsageProjection? {
        forecastDate.flatMap { window.usageProjection(relativeTo: $0) }
    }

    private var usageLegend: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Image(systemName: "square.fill")
                    .foregroundStyle(color)
                    .accessibilityHidden(true)
                Text("Used so far")
            }
            if let projection {
                HStack(spacing: 5) {
                    Canvas { context, size in
                        drawQuotaForecast(in: CGRect(origin: .zero, size: size), color: color, context: context)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 3))
                    .frame(width: 13, height: 13)
                    .accessibilityHidden(true)
                    Text("Expected use")
                }
                .help("\(QuotaUsageProjection.percentDescription(projection.projectedUsedPercent - projection.usedPercent)) more expected before reset")
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .help("\(100 - window.remainingPercent)% used so far")
    }

    private var forecastSummary: String {
        guard let projection else { return forecast.title }
        if projection.overQuotaPercent > 0 {
            return "\(QuotaUsageProjection.percentDescription(projection.overQuotaPercent)) over quota by reset"
        }
        if case .unusedAtReset = forecast {
            return "\(QuotaUsageProjection.percentDescription(projection.unusedPercent)) unused at reset"
        }
        return "On track until reset"
    }

    private var forecastHelp: String {
        var text = "Based on average usage since this quota window began."
        if let projection {
            text += "\n\(QuotaUsageProjection.percentDescription(projection.projectedUsedPercent)) total usage expected by reset."
        }
        if let runOut = forecast.localRunOutDescription() {
            if case let .runsOut(at) = forecast, at > now {
                text += "\n\(forecast.statusDescription(relativeTo: now))"
            }
            text += "\nEstimated run-out: \(runOut)"
        }
        if let projection, projection.projectedUsedPercent > QuotaUsageBar.scaleMaximum {
            text += "\nThe bar continues beyond its visible 125% scale."
        }
        return text
    }

    private var forecastColor: Color {
        switch forecast {
        case .unusedAtReset:
            return .primary
        case .runsOut, .exhausted:
            return .red
        case .lastsUntilReset, .unavailable:
            return .secondary
        }
    }
}

/// Fixed scale leaves room for projected demand beyond the quota without
/// moving the 100% marker as the forecast changes.
private struct QuotaUsageBar: View {
    static let scaleMaximum = 125.0

    let usedPercent: Double
    let projection: QuotaUsageProjection?
    let color: Color
    var compact = false

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let limitX = width * 100 / Self.scaleMaximum
            let endpointX = width * min(projection?.projectedUsedPercent ?? usedPercent, Self.scaleMaximum)
                / Self.scaleMaximum

            ZStack(alignment: .topLeading) {
                Canvas { context, size in
                    let track = CGRect(x: 0, y: 5, width: size.width, height: compact ? 12 : 20)
                    let outline = RoundedRectangle(cornerRadius: 7).path(in: track)
                    context.fill(outline, with: .color(.primary.opacity(0.10)))
                    context.stroke(outline, with: .color(.primary.opacity(0.15)), lineWidth: 0.5)

                    var fills = context
                    fills.clip(to: outline)
                    fills.fill(
                        Path(CGRect(x: 0, y: track.minY,
                                    width: size.width * usedPercent / Self.scaleMaximum,
                                    height: track.height)),
                        with: .color(color)
                    )
                    if let projection {
                        let forecastStart = size.width * usedPercent / Self.scaleMaximum
                        let forecastEnd = size.width * min(projection.projectedUsedPercent, 100)
                            / Self.scaleMaximum
                        drawQuotaForecast(in: CGRect(x: forecastStart, y: track.minY,
                                                     width: max(forecastEnd - forecastStart, 0), height: track.height),
                                          color: color, context: fills)
                        if projection.overQuotaPercent > 0 {
                            drawQuotaForecast(in: CGRect(x: limitX, y: track.minY,
                                                         width: max(endpointX - limitX, 0), height: track.height),
                                              color: .red, context: fills)
                        }
                    }

                    var limit = Path()
                    limit.move(to: CGPoint(x: limitX, y: 0))
                    limit.addLine(to: CGPoint(x: limitX, y: track.maxY + 5))
                    context.stroke(limit, with: .color(.primary.opacity(0.85)),
                                   style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))

                }

                if let projection, projection.projectedUsedPercent > Self.scaleMaximum {
                    Image(systemName: "chevron.right.2")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .position(x: width - 9, y: compact ? 11 : 15)
                }

                if !compact {
                    Text("Quota limit")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .position(x: limitX, y: 41)
                }
            }
        }
        .frame(height: compact ? 22 : 49)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Quota usage and forecast")
        .accessibilityValue(accessibilityDescription)
    }

    private var accessibilityDescription: String {
        var text = "\(QuotaUsageProjection.percentDescription(usedPercent)) used. Quota limit 100%."
        if let projection {
            text += " Projected usage at reset: \(QuotaUsageProjection.percentDescription(projection.projectedUsedPercent))."
            if projection.overQuotaPercent > 0 {
                text += " \(QuotaUsageProjection.percentDescription(projection.overQuotaPercent)) over quota."
            } else {
                text += " \(QuotaUsageProjection.percentDescription(projection.unusedPercent)) unused at reset."
            }
        } else {
            text += " Forecast unavailable."
        }
        return text
    }

}

private func drawQuotaForecast(in rect: CGRect, color: Color, context: GraphicsContext) {
    guard rect.width > 0 else { return }
    var clipped = context
    clipped.clip(to: Path(rect))
    clipped.fill(Path(rect), with: .color(color.opacity(0.40)))
    clipped.fill(Path(rect), with: .color(.white.opacity(0.35)))
    var lines = Path()
    for x in stride(from: rect.minX - rect.height, through: rect.maxX, by: 6) {
        lines.move(to: CGPoint(x: x, y: rect.maxY))
        lines.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
    }
    clipped.stroke(lines, with: .color(color.opacity(0.85)), lineWidth: 1)
}

struct ProviderIcon: View {
    let provider: QuotaProvider

    var body: some View {
        ZStack {
            switch provider {
            case .claude:
                ForEach(0..<6) { index in
                    Capsule()
                        .frame(width: 1.8, height: 19)
                        .rotationEffect(.degrees(Double(index) * 30))
                }
            case .codex:
                Image(systemName: provider.symbol)
            }
        }
        .frame(width: 22, height: 22)
        .foregroundStyle(Color(nsColor: provider.meterColor))
        .accessibilityHidden(true)
    }
}
