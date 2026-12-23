import SwiftUI

/// A step's instructions: plain text with times ("7 minutes", "8-10 minutes") rendered as compact
/// tappable chips that open the Set a Timer sheet and reflect idle / running / paused timer states.
struct StepText: View {
    private let tokens: [StepToken]
    let size: CGFloat
    let timerLabel: String
    let chipScope: String

    init(text: String, keywords: Set<String>, size: CGFloat = 17, timerLabel: String = "Timer", chipScope: String = "") {
        self.tokens = StepToken.parse(text, keywords: keywords)
        self.size = size
        self.timerLabel = timerLabel
        self.chipScope = chipScope
    }

    var body: some View {
        WordFlow(spacing: size * 0.26, lineSpacing: size * 0.14) {
            ForEach(Array(tokens.enumerated()), id: \.offset) { idx, token in
                switch token {
                case let .word(word, bold, attached):
                    Text(word)
                        .font(.system(size: size, weight: bold ? .bold : .regular))
                        .layoutValue(key: AttachedToPrevious.self, value: attached)
                case let .time(label, seconds, attached):
                    TimerChip(
                        chipKey: "\(chipScope)|\(timerLabel)|\(idx)|\(label)",
                        label: label,
                        defaultSeconds: seconds,
                        timerTitle: timerLabel,
                        size: size
                    )
                    .layoutValue(key: AttachedToPrevious.self, value: attached)
                }
            }
        }
    }
}

/// Compact inline timer chip:
/// - Idle: subtle neutral pill with border & `timer` icon -> opens "Set a Timer" sheet
/// - Running / Alerting: solid app bronze pill with high-contrast text & icon -> opens Pause / Restart / Cancel menu
/// - Paused: subtle neutral pill with border & `pause.circle.fill` icon -> opens Resume / Restart / Cancel menu
private struct TimerChip: View {
    let chipKey: String
    let label: String
    let defaultSeconds: Int
    let timerTitle: String
    let size: CGFloat

    @Environment(CookTimers.self) private var timers
    @Environment(\.colorScheme) private var colorScheme

    private var active: CookTimers.Entry? { timers.entry(for: chipKey) }

    private var isRunning: Bool {
        if case .running = active?.state { return true }
        return false
    }

    private var isPaused: Bool {
        if case .paused = active?.state { return true }
        return false
    }

    private var isAlerting: Bool {
        if case .alerting = active?.state { return true }
        return false
    }

    private var iconName: String {
        if isAlerting { return "bell.fill" }
        if isPaused { return "pause.circle.fill" }
        return "timer"
    }

    private var pillLabel: some View {
        let activeFill = isRunning || isAlerting
        return HStack(spacing: max(3, size * 0.2)) {
            Image(systemName: iconName)
                .font(.system(size: size * 0.82, weight: .semibold))
            Text(label)
                .font(.system(size: size * 0.86, weight: .bold))
        }
        .foregroundStyle(activeFill ? Color(RecipePalette.onBronze) : Color.primary)
        .padding(.horizontal, max(8, size * 0.42))
        .padding(.vertical, max(2, size * 0.08))
        .background(
            activeFill ? Color(RecipePalette.bronze) : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06),
            in: Capsule()
        )
        .overlay {
            if !activeFill {
                Capsule().strokeBorder(
                    Color.primary.opacity(isPaused ? (colorScheme == .dark ? 0.48 : 0.45) : (colorScheme == .dark ? 0.35 : 0.25)),
                    lineWidth: 1
                )
            }
        }
    }

    var body: some View {
        if let active {
            Menu {
                if isPaused {
                    Button {
                        Task { await timers.resume(active.id) }
                    } label: {
                        Label("Resume Timer", systemImage: "play")
                    }
                } else {
                    Button {
                        Task { await timers.pause(active.id) }
                    } label: {
                        Label("Pause Timer", systemImage: "pause")
                    }
                }

                Button {
                    Task { await timers.restart(active.id) }
                } label: {
                    Label("Restart Timer", systemImage: "arrow.counterclockwise")
                }

                Divider()

                Button(role: .destructive) {
                    Task { await timers.cancel(active.id) }
                } label: {
                    Label("Cancel Timer", systemImage: "minus.circle.fill")
                }
            } label: {
                pillLabel
                    .contentShape(Rectangle().inset(by: -10))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Manage active timer")
        } else {
            Button {
                timers.openPicker(chipKey: chipKey, defaultSeconds: defaultSeconds, label: timerTitle)
            } label: {
                pillLabel
                    .contentShape(Rectangle().inset(by: -10))
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens timer picker for \(label)")
        }
    }
}

enum StepToken: Hashable {
    case word(String, bold: Bool, attached: Bool)
    case time(String, seconds: Int, attached: Bool)

    private static let timePattern = try! NSRegularExpression(
        pattern: #"(\d+)(?:\s*(?:-|–|to)\s*(\d+))?\s*(minutes?|mins?|hours?|hrs?|seconds?|secs?)\b"#,
        options: [.caseInsensitive])

    static func parse(_ text: String, keywords: Set<String>) -> [StepToken] {
        var tokens: [StepToken] = []
        let ns = text as NSString
        var cursor = 0
        var attachNext = false

        func addWords(_ segment: String) {
            let startsWithSpace = segment.first?.isWhitespace ?? true
            for (i, word) in segment.split(whereSeparator: \.isWhitespace).enumerated() {
                let bare = word.lowercased().trimmingCharacters(in: .punctuationCharacters)
                let bold = keywords.contains(bare) || keywords.contains(bare + "s") || (bare.hasSuffix("s") && keywords.contains(String(bare.dropLast())))
                let attached = i == 0 && !startsWithSpace && (attachNext || !tokens.isEmpty)
                tokens.append(.word(String(word), bold: bold, attached: attached))
            }
            attachNext = false
        }

        for match in timePattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let before = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            addWords(before)
            let first = Int(ns.substring(with: match.range(at: 1))) ?? 0
            let unit = ns.substring(with: match.range(at: 3)).lowercased()
            let perUnit = unit.hasPrefix("h") ? 3600 : unit.hasPrefix("s") ? 1 : 60
            let attached = !(before.last?.isWhitespace ?? true) && !before.isEmpty
            tokens.append(.time(ns.substring(with: match.range), seconds: first * perUnit, attached: attached))
            cursor = match.range.location + match.range.length
            attachNext = true
        }
        addWords(ns.substring(from: cursor))
        return tokens
    }
}

/// True when a word follows the previous one with no space, like the "." after a time chip.
struct AttachedToPrevious: LayoutValueKey {
    static let defaultValue = false
}

/// Lays words out left to right and wraps them like text, centring each line's items vertically
/// so the taller time chips sit in line with the words.
struct WordFlow: Layout {
    var spacing: CGFloat
    var lineSpacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(maxWidth: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? result.width, height: result.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(maxWidth: bounds.width, subviews: subviews)
        for (subview, frame) in zip(subviews, result.frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                          proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(maxWidth: CGFloat, subviews: Subviews) -> (frames: [CGRect], width: CGFloat, height: CGFloat) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineHeight: CGFloat = 0, lineStart = 0, widest: CGFloat = 0

        func finishLine(upTo end: Int) {
            for i in lineStart..<end { frames[i].origin.y = y + (lineHeight - frames[i].height) / 2 }
        }

        for (i, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            let gap = (x == 0 || subview[AttachedToPrevious.self]) ? 0 : spacing
            if x > 0, x + gap + size.width > maxWidth, !subview[AttachedToPrevious.self] {
                finishLine(upTo: i)
                y += lineHeight + lineSpacing
                x = 0; lineHeight = 0; lineStart = i
                frames.append(CGRect(origin: CGPoint(x: 0, y: y), size: size))
                x = size.width
            } else {
                frames.append(CGRect(origin: CGPoint(x: x + gap, y: y), size: size))
                x += gap + size.width
            }
            lineHeight = max(lineHeight, size.height)
            widest = max(widest, x)
        }
        finishLine(upTo: frames.count)
        return (frames, widest, frames.isEmpty ? 0 : y + lineHeight)
    }
}

/// The ingredients a step uses, with amounts, shown under the step (Mealime's way).
struct StepIngredients: View {
    let recipe: Recipe
    let step: Step
    let accent: Color
    var barColor: Color? = nil
    var size: CGFloat = 15

    var body: some View {
        if !step.uses.isEmpty {
            VStack(alignment: .leading, spacing: size * 0.4) {
                ForEach(Array(step.uses.enumerated()), id: \.offset) { _, use in
                    let parts = use.parts(in: recipe)
                    let amount = Text(parts.amount.isEmpty ? "" : parts.amount + "  ").foregroundStyle(accent).fontWeight(.semibold)
                    Text("\(amount)\(parts.name)")
                        .font(.system(size: size))
                        .foregroundStyle(accent.opacity(0.85))
                }
            }
            .padding(.leading, 12)
            .overlay(alignment: .leading) { Capsule().fill(barColor ?? accent.opacity(0.6)).frame(width: 3) }
        }
    }
}
