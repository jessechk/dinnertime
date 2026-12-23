import AlarmKit
import SwiftUI
import UIKit
import UserNotifications

struct CookTimerMetadata: AlarmMetadata {
    let chipKey: String
    let label: String
}

/// Manages cooking timers backed by iOS 26 AlarmKit (native system countdown in Dynamic Island & Lock Screen),
/// falling back to local timers + UserNotifications if AlarmKit authorization is denied or unavailable.
@MainActor
@Observable
final class CookTimers {
    enum State: Equatable {
        case running(endsAt: Date)
        case paused(remaining: TimeInterval)
        case alerting
    }

    struct Entry: Identifiable, Equatable {
        let id: UUID
        let chipKey: String
        let label: String
        let totalSeconds: Int
        var state: State
        var usesSystemAlarm: Bool
    }

    struct PendingPicker: Identifiable, Equatable {
        let id = UUID()
        let chipKey: String
        let defaultSeconds: Int
        let label: String
    }

    var entries: [Entry] = []
    var pendingPicker: PendingPicker?

    init() {
        Task { await observeSystemAlarms() }
    }

    func openPicker(chipKey: String, defaultSeconds: Int, label: String) {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        pendingPicker = PendingPicker(chipKey: chipKey, defaultSeconds: defaultSeconds, label: label)
    }

    func dismissPicker() {
        pendingPicker = nil
    }

    func entry(for chipKey: String) -> Entry? {
        entries.first { $0.chipKey == chipKey }
    }

    func start(chipKey: String, seconds: Int, label: String) async {
        guard seconds > 0 else { return }
        if let existing = entry(for: chipKey) {
            await cancel(existing.id)
        }

        let id = UUID()
        let ends = Date.now.addingTimeInterval(TimeInterval(seconds))
        var usesSystem = false

        if await ensureAlarmAuthorization() {
            do {
                try await scheduleSystemTimer(id: id, chipKey: chipKey, seconds: seconds, label: label)
                usesSystem = true
            } catch {
                print("[CookTimers] AlarmKit schedule failed: \(error)")
                usesSystem = false
            }
        }

        if !usesSystem {
            await scheduleFallbackNotification(id: id, seconds: seconds, label: label)
        }

        entries.append(Entry(
            id: id,
            chipKey: chipKey,
            label: label,
            totalSeconds: seconds,
            state: .running(endsAt: ends),
            usesSystemAlarm: usesSystem
        ))
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func pause(_ id: UUID) async {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        guard case .running(let endsAt) = entries[idx].state else { return }
        let remaining = max(1, endsAt.timeIntervalSinceNow)

        if entries[idx].usesSystemAlarm {
            try? AlarmManager.shared.pause(id: id)
        } else {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        }

        entries[idx].state = .paused(remaining: remaining)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func resume(_ id: UUID) async {
        guard let idx = entries.firstIndex(where: { $0.id == id }) else { return }
        guard case .paused(let remaining) = entries[idx].state else { return }

        if entries[idx].usesSystemAlarm {
            try? AlarmManager.shared.resume(id: id)
        } else {
            await scheduleFallbackNotification(id: id, seconds: Int(remaining.rounded(.up)), label: entries[idx].label)
        }

        entries[idx].state = .running(endsAt: .now.addingTimeInterval(remaining))
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    func restart(_ id: UUID) async {
        guard let entry = entries.first(where: { $0.id == id }) else { return }
        await start(chipKey: entry.chipKey, seconds: entry.totalSeconds, label: entry.label)
    }

    func cancel(_ id: UUID) async {
        if let entry = entries.first(where: { $0.id == id }) {
            if entry.usesSystemAlarm {
                try? AlarmManager.shared.cancel(id: id)
            } else {
                UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id.uuidString])
            }
        }
        entries.removeAll { $0.id == id }
    }

    // MARK: AlarmKit integration

    private func ensureAlarmAuthorization() async -> Bool {
        let manager = AlarmManager.shared
        switch manager.authorizationState {
        case .authorized:
            return true
        case .denied:
            return false
        case .notDetermined:
            do {
                return try await manager.requestAuthorization() == .authorized
            } catch {
                return false
            }
        @unknown default:
            return false
        }
    }

    private func scheduleSystemTimer(id: UUID, chipKey: String, seconds: Int, label: String) async throws {
        let title = LocalizedStringResource(stringLiteral: label)
        let alert: AlarmPresentation.Alert
        if #available(iOS 26.1, *) {
            alert = AlarmPresentation.Alert(title: title)
        } else {
            alert = AlarmPresentation.Alert(
                title: title,
                stopButton: AlarmButton(text: "Stop", textColor: .white, systemImageName: "stop.fill")
            )
        }

        let countdown = AlarmPresentation.Countdown(
            title: title,
            pauseButton: AlarmButton(text: "Pause", textColor: .white, systemImageName: "pause.fill")
        )
        let paused = AlarmPresentation.Paused(
            title: title,
            resumeButton: AlarmButton(text: "Resume", textColor: .white, systemImageName: "play.fill")
        )

        let presentation = AlarmPresentation(alert: alert, countdown: countdown, paused: paused)
        let attributes = AlarmAttributes(
            presentation: presentation,
            metadata: CookTimerMetadata(chipKey: chipKey, label: label),
            tintColor: Color(RecipePalette.bronze)
        )
        let config = AlarmManager.AlarmConfiguration.timer(
            duration: TimeInterval(seconds),
            attributes: attributes,
            sound: .default
        )
        _ = try await AlarmManager.shared.schedule(id: id, configuration: config)
    }

    /// Keeps chip states in sync when the user pauses, resumes, or cancels from the Dynamic Island or Lock Screen.
    private func observeSystemAlarms() async {
        for await alarms in AlarmManager.shared.alarmUpdates {
            let byId = Dictionary(uniqueKeysWithValues: alarms.map { ($0.id, $0) })
            entries.removeAll { entry in
                entry.usesSystemAlarm && byId[entry.id] == nil
            }
            for idx in entries.indices where entries[idx].usesSystemAlarm {
                guard let alarm = byId[entries[idx].id] else { continue }
                switch alarm.state {
                case .countdown, .scheduled:
                    if case .paused(let remaining) = entries[idx].state {
                        entries[idx].state = .running(endsAt: .now.addingTimeInterval(remaining))
                    }
                case .paused:
                    if case .running(let endsAt) = entries[idx].state {
                        entries[idx].state = .paused(remaining: max(1, endsAt.timeIntervalSinceNow))
                    }
                case .alerting:
                    entries[idx].state = .alerting
                @unknown default:
                    break
                }
            }
        }
    }

    private func scheduleFallbackNotification(id: UUID, seconds: Int, label: String) async {
        let center = UNUserNotificationCenter.current()
        let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard granted else { return }
        let content = UNMutableNotificationContent()
        content.title = "Timer Done"
        content.body = label
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(max(1, seconds)), repeats: false)
        try? await center.add(UNNotificationRequest(identifier: id.uuidString, content: content, trigger: trigger))
    }
}

/// Floating glass pills showing active timers at the bottom of the screen (synced with AlarmKit).
struct TimerPills: View {
    @Environment(CookTimers.self) private var timers

    var body: some View {
        if !timers.entries.isEmpty {
            VStack(spacing: 8) {
                ForEach(timers.entries) { entry in
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        let (left, isPaused): (Int, Bool) = switch entry.state {
                        case .running(let endsAt):
                            (max(0, Int(endsAt.timeIntervalSince(context.date).rounded(.up))), false)
                        case .paused(let remaining):
                            (max(0, Int(remaining.rounded(.up))), true)
                        case .alerting:
                            (0, false)
                        }

                        HStack(spacing: 10) {
                            Image(systemName: left == 0 ? "bell.fill" : (isPaused ? "pause.circle.fill" : "timer"))
                                .foregroundStyle(isPaused ? Color.primary : Color(RecipePalette.bronze))
                                .symbolEffect(.bounce, options: .repeating, isActive: left == 0)
                            Text(left == 0 ? "Done" : formatTime(left))
                                .monospacedDigit()
                                .fontWeight(.semibold)
                            Text(entry.label)
                                .lineLimit(1)
                                .foregroundStyle(.secondary)
                            Button {
                                Task {
                                    if isPaused { await timers.resume(entry.id) } else { await timers.pause(entry.id) }
                                }
                            } label: {
                                Image(systemName: isPaused ? "play.fill" : "pause.fill")
                                    .frame(width: 28, height: 28)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(isPaused ? "Resume timer" : "Pause timer")
                            Button {
                                Task { await timers.cancel(entry.id) }
                            } label: {
                                Image(systemName: "xmark")
                                    .frame(width: 28, height: 28)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Stop timer")
                        }
                        .font(.callout)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .glassEffect(.regular, in: .capsule)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
            .animation(.snappy, value: timers.entries.map(\.id))
        }
    }

    private func formatTime(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, s) }
        return String(format: "%d:%02d", m, s)
    }
}

/// Native bottom sheet presenting the "Set a Timer" wheel picker, sized dynamically to its content.
struct SetTimerSheetModifier: ViewModifier {
    @Environment(CookTimers.self) private var timers
    @State private var sheetHeight: CGFloat = 270

    func body(content: Content) -> some View {
        @Bindable var timers = timers
        content.sheet(item: $timers.pendingPicker) { pending in
            SetTimerDialog(pending: pending) { chosenSeconds in
                timers.dismissPicker()
                Task {
                    await timers.start(chipKey: pending.chipKey, seconds: chosenSeconds, label: pending.label)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { h in
                if h > 0 { sheetHeight = h }
            }
            .presentationDetents([.height(sheetHeight)])
            .presentationDragIndicator(.visible)
        }
    }
}

extension View {
    func timerPickerSheet() -> some View {
        modifier(SetTimerSheetModifier())
    }
}

private struct SetTimerDialog: View {
    let pending: CookTimers.PendingPicker
    let onStart: (Int) -> Void

    @State private var primary: Int
    @State private var secondary: Int
    private let showSeconds: Bool

    init(pending: CookTimers.PendingPicker, onStart: @escaping (Int) -> Void) {
        self.pending = pending
        self.onStart = onStart
        let showSec = pending.defaultSeconds < 60
        self.showSeconds = showSec
        if showSec {
            _primary = State(initialValue: 0)
            _secondary = State(initialValue: max(5, pending.defaultSeconds))
        } else {
            _primary = State(initialValue: pending.defaultSeconds / 3600)
            _secondary = State(initialValue: (pending.defaultSeconds % 3600) / 60)
        }
    }

    private var totalSeconds: Int {
        showSeconds ? (primary * 60 + secondary) : (primary * 3600 + secondary * 60)
    }

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                // Center selection capsule highlight matching Apple News+
                Capsule()
                    .fill(Color.primary.opacity(0.10))
                    .frame(height: 38)
                    .padding(.horizontal, 20)

                HStack(spacing: 10) {
                    WheelColumn(
                        selection: $primary,
                        range: showSeconds ? 0..<60 : 0..<24,
                        unit: showSeconds ? "min" : "hours"
                    )
                    WheelColumn(
                        selection: $secondary,
                        range: 0..<60,
                        unit: showSeconds ? "sec" : "min"
                    )
                }
                .padding(.horizontal, 24)
            }
            .frame(height: 190)
            .padding(.top, 16)

            Button {
                onStart(max(1, totalSeconds))
            } label: {
                Text("Set Timer")
                    .font(.headline)
                    .foregroundStyle(Color(RecipePalette.onBronze))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(Color(RecipePalette.bronze), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(totalSeconds == 0)
            .opacity(totalSeconds == 0 ? 0.5 : 1)
            .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Snaps the wheel's scroll offset to exact multiples of `rowHeight`, keeping the landed number dead-center.
private struct WheelSnapBehavior: ScrollTargetBehavior {
    let rowHeight: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let maxOffset = max(0, context.contentSize.height - context.containerSize.height)
        let snapped = (target.rect.origin.y / rowHeight).rounded() * rowHeight
        target.rect.origin.y = min(max(0, snapped), maxOffset)
    }
}

/// Pure SwiftUI momentum wheel column using exact y-offset math (`y = value * rowHeight`)
/// so the selected value is guaranteed dead-center on frame 1 and after any drag/flick.
private struct WheelColumn: View {
    @Binding var selection: Int
    let range: Range<Int>
    let unit: String

    private let rowHeight: CGFloat = 38
    private let visibleHeight: CGFloat = 190 // exactly 5 rows (2 above + center + 2 below)
    @State private var scrollPos: ScrollPosition

    init(selection: Binding<Int>, range: Range<Int>, unit: String) {
        self._selection = selection
        self.range = range
        self.unit = unit
        let offsetIndex = max(0, selection.wrappedValue - range.lowerBound)
        self._scrollPos = State(initialValue: ScrollPosition(y: CGFloat(offsetIndex) * 38))
    }

    var body: some View {
        let pad = (visibleHeight - rowHeight) / 2 // 76pt = 2 rows
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 0) {
                Color.clear.frame(height: pad)
                ForEach(range, id: \.self) { value in
                    Text("\(value)")
                        .font(.system(size: 23, weight: value == selection ? .medium : .regular))
                        .monospacedDigit()
                        .foregroundStyle(value == selection ? Color.primary : Color.primary.opacity(0.42))
                        .frame(width: 44, height: rowHeight, alignment: .trailing)
                        .offset(x: -24)
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            let idx = value - range.lowerBound
                            withAnimation(.snappy(duration: 0.2)) {
                                selection = value
                                scrollPos.scrollTo(y: CGFloat(idx) * rowHeight)
                            }
                        }
                }
                Color.clear.frame(height: pad)
            }
        }
        .scrollPosition($scrollPos)
        .scrollTargetBehavior(WheelSnapBehavior(rowHeight: rowHeight))
        .onScrollGeometryChange(for: Int.self) { geo in
            let y = geo.contentOffset.y + geo.contentInsets.top
            let idx = Int((y / rowHeight).rounded())
            return min(max(range.lowerBound + idx, range.lowerBound), range.upperBound - 1)
        } action: { _, newValue in
            if newValue != selection {
                selection = newValue
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: visibleHeight)
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .clear, location: 0.0),
                    .init(color: .black.opacity(0.45), location: 0.22),
                    .init(color: .black, location: 0.4),
                    .init(color: .black, location: 0.6),
                    .init(color: .black.opacity(0.45), location: 0.78),
                    .init(color: .clear, location: 1.0),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .overlay {
            Text(unit)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 48, alignment: .leading)
                .offset(x: 28)
                .allowsHitTesting(false)
        }
        .sensoryFeedback(.selection, trigger: selection)
    }
}
