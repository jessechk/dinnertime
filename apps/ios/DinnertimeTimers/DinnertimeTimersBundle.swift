import ActivityKit
import AlarmKit
import AppIntents
import SwiftUI
import WidgetKit

struct CookTimerMetadata: AlarmMetadata {
    let chipKey: String
    let label: String
}

struct PauseCookTimerIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Pause Timer"
    @Parameter(title: "Alarm ID") var alarmID: String

    init() { self.alarmID = "" }
    init(alarmID: String) { self.alarmID = alarmID }

    func perform() async throws -> some IntentResult {
        if let uuid = UUID(uuidString: alarmID) {
            try? AlarmManager.shared.pause(id: uuid)
        }
        return .result()
    }
}

struct ResumeCookTimerIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Resume Timer"
    @Parameter(title: "Alarm ID") var alarmID: String

    init() { self.alarmID = "" }
    init(alarmID: String) { self.alarmID = alarmID }

    func perform() async throws -> some IntentResult {
        if let uuid = UUID(uuidString: alarmID) {
            try? AlarmManager.shared.resume(id: uuid)
        }
        return .result()
    }
}

struct CancelCookTimerIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Cancel Timer"
    @Parameter(title: "Alarm ID") var alarmID: String

    init() { self.alarmID = "" }
    init(alarmID: String) { self.alarmID = alarmID }

    func perform() async throws -> some IntentResult {
        if let uuid = UUID(uuidString: alarmID) {
            try? AlarmManager.shared.cancel(id: uuid)
        }
        return .result()
    }
}

@main
struct DinnertimeTimersBundle: WidgetBundle {
    var body: some Widget {
        CookTimerLiveActivity()
    }
}

struct CookTimerLiveActivity: Widget {
    private let accent = Color(red: 0xD4 / 255, green: 0xA3 / 255, blue: 0x6A / 255)

    var body: some WidgetConfiguration {
        ActivityConfiguration(for: AlarmAttributes<CookTimerMetadata>.self) { context in
            // Lock Screen / Notification Banner presentation
            lockScreenView(context: context)
                .activityBackgroundTint(Color.black.opacity(0.85))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    expandedControls(context: context)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    countdownText(mode: context.state.mode, font: .title2.weight(.semibold))
                        .foregroundStyle(accent)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text(context.attributes.metadata?.label ?? "Cooking Timer")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 4)
                }
            } compactLeading: {
                compactIcon(mode: context.state.mode)
            } compactTrailing: {
                countdownText(mode: context.state.mode, font: .caption.weight(.semibold))
                    .foregroundStyle(accent)
            } minimal: {
                compactIcon(mode: context.state.mode)
            }
            .keylineTint(accent)
        }
    }

    @ViewBuilder
    private func lockScreenView(context: ActivityViewContext<AlarmAttributes<CookTimerMetadata>>) -> some View {
        HStack(spacing: 14) {
            expandedControls(context: context)
            VStack(alignment: .leading, spacing: 2) {
                Text(context.attributes.metadata?.label ?? "Cooking Timer")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
                countdownText(mode: context.state.mode, font: .title.weight(.semibold))
                    .foregroundStyle(accent)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    @ViewBuilder
    private func expandedControls(context: ActivityViewContext<AlarmAttributes<CookTimerMetadata>>) -> some View {
        let idString = context.state.alarmID.uuidString
        HStack(spacing: 8) {
            if case .paused = context.state.mode {
                Button(intent: ResumeCookTimerIntent(alarmID: idString)) {
                    Image(systemName: "play.fill")
                        .font(.callout.weight(.bold))
                        .foregroundStyle(accent)
                        .frame(width: 36, height: 36)
                        .background(accent.opacity(0.22), in: Circle())
                }
                .buttonStyle(.plain)
            } else {
                Button(intent: PauseCookTimerIntent(alarmID: idString)) {
                    Image(systemName: "pause.fill")
                        .font(.callout.weight(.bold))
                        .foregroundStyle(accent)
                        .frame(width: 36, height: 36)
                        .background(accent.opacity(0.22), in: Circle())
                }
                .buttonStyle(.plain)
            }

            Button(intent: CancelCookTimerIntent(alarmID: idString)) {
                Image(systemName: "xmark")
                    .font(.callout.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.18), in: Circle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func compactIcon(mode: AlarmPresentationState.Mode) -> some View {
        switch mode {
        case .paused:
            Image(systemName: "pause.circle")
                .foregroundStyle(accent)
                .font(.body.weight(.semibold))
        case .alert:
            Image(systemName: "bell.fill")
                .foregroundStyle(accent)
                .font(.body.weight(.semibold))
        case .countdown:
            Image(systemName: "timer")
                .foregroundStyle(accent)
                .font(.body.weight(.semibold))
        @unknown default:
            Image(systemName: "timer")
                .foregroundStyle(accent)
        }
    }

    @ViewBuilder
    private func countdownText(mode: AlarmPresentationState.Mode, font: Font) -> some View {
        switch mode {
        case .countdown(let c):
            Text(timerInterval: c.startDate...c.fireDate, countsDown: true)
                .monospacedDigit()
                .font(font)
        case .paused(let p):
            let rem = max(0, Int((p.totalCountdownDuration - p.previouslyElapsedDuration).rounded(.up)))
            Text(formatRemaining(rem))
                .monospacedDigit()
                .font(font)
        case .alert:
            Text("Done")
                .font(font)
        @unknown default:
            Text("--:--")
                .monospacedDigit()
                .font(font)
        }
    }

    private func formatRemaining(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}
