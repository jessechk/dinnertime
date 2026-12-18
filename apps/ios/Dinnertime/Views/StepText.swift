import SwiftUI

/// A step's instructions as Apple News shows them: ingredient names in bold, and times
/// ("7 minutes", "8-10 minutes") as tappable chips that start a timer.
struct StepText: View {
    let text: String
    let keywords: Set<String>
    var size: CGFloat = 17
    var timerLabel: String = "Timer"

    @Environment(CookTimers.self) private var timers

    var body: some View {
        WordFlow(spacing: size * 0.26, lineSpacing: size * 0.1) {
            ForEach(Array(StepToken.parse(text, keywords: keywords).enumerated()), id: \.offset) { _, token in
                switch token {
                case let .word(word, bold, attached):
                    Text(word)
                        .font(.system(size: size, weight: bold ? .bold : .regular))
                        .layoutValue(key: AttachedToPrevious.self, value: attached)
                case let .time(label, seconds, attached):
                    Button {
                        timers.start(seconds: seconds, label: timerLabel)
                    } label: {
                        Label(label, systemImage: "timer")
                            .font(.system(size: size, weight: .bold))
                            .padding(.horizontal, size * 0.4)
                            .padding(.vertical, size * 0.08)
                            .overlay(Capsule().strokeBorder(.white.opacity(0.35), lineWidth: 1))
                            .background(.white.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Starts a \(label) timer")
                    .layoutValue(key: AttachedToPrevious.self, value: attached)
                }
            }
        }
        .accessibilityElement(children: .combine)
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
    var size: CGFloat = 15

    var body: some View {
        if !step.uses.isEmpty {
            VStack(alignment: .leading, spacing: size * 0.4) {
                ForEach(Array(step.uses.enumerated()), id: \.offset) { _, use in
                    let parts = use.parts(in: recipe)
                    let amount = Text(parts.amount.isEmpty ? "" : parts.amount + "  ").foregroundStyle(accent).fontWeight(.semibold)
                    Text("\(amount)\(parts.name)")
                        .font(.system(size: size))
                }
            }
            .padding(.leading, 12)
            .overlay(alignment: .leading) { Capsule().fill(accent.opacity(0.6)).frame(width: 3) }
        }
    }
}
