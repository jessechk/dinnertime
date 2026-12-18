import SwiftUI
import UIKit

/// Timers started from the time chips in a step ("Boil 7 minutes"). Kept in the app for the proof of concept;
/// a real version would also schedule a notification so it rings when the app is in the background.
@Observable
final class CookTimers {
    struct Running: Identifiable {
        let id = UUID()
        let label: String
        let ends: Date
        let seconds: Int
    }

    var running: [Running] = []

    func start(seconds: Int, label: String) {
        running.append(Running(label: label, ends: .now.addingTimeInterval(TimeInterval(seconds)), seconds: seconds))
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
    }

    func cancel(_ id: UUID) { running.removeAll { $0.id == id } }
}

/// Floating pills showing running timers, at the bottom of the screen.
struct TimerPills: View {
    @Environment(CookTimers.self) private var timers

    var body: some View {
        VStack(spacing: 8) {
            ForEach(timers.running) { timer in
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let left = max(0, Int(timer.ends.timeIntervalSince(context.date).rounded(.up)))
                    HStack(spacing: 10) {
                        Image(systemName: left == 0 ? "bell.fill" : "timer")
                            .symbolEffect(.bounce, options: .repeating, isActive: left == 0)
                        Text(left == 0 ? "Done" : String(format: "%d:%02d", left / 60, left % 60))
                            .monospacedDigit().fontWeight(.semibold)
                        Text(timer.label).lineLimit(1).foregroundStyle(.secondary)
                        Button { timers.cancel(timer.id) } label: { Image(systemName: "xmark") }
                            .accessibilityLabel("Stop timer")
                    }
                    .font(.callout)
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .glassEffect(.regular.interactive(), in: .capsule)
                }
            }
        }
        .padding(.bottom, 8)
        .animation(.snappy, value: timers.running.map(\.id))
    }
}
