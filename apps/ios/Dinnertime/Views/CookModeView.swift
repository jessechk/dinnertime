import SwiftUI
import UIKit

/// Cook mode, modelled on Apple News+ (archive/reference-screens/apple-news/08–10): full screen on the
/// recipe's colours, one large step at a time with the next one dimmed below, and each step's
/// ingredients and amounts underneath it. The screen stays awake.
struct CookModeView: View {
    let recipe: Recipe
    let palette: RecipePalette

    @Environment(\.dismiss) private var dismiss
    @Environment(Catalogue.self) private var catalogue
    @Namespace private var tabNamespace
    @State private var tab: Tab = .directions
    @State private var currentStep: Int? = 0

    enum Tab: String, CaseIterable { case ingredients = "Ingredients", directions = "Directions" }

    var body: some View {
        VStack(spacing: 0) {
            header
            switch tab {
            case .directions: steps
            case .ingredients: ingredientList
            }
        }
        .background {
            LinearGradient(colors: [palette.cookTop, palette.cookBottom], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        }
        .overlay(alignment: .bottom) { TimerPills() }
        .timerPickerSheet()
        .preferredColorScheme(.dark)
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var header: some View {
        VStack(spacing: 10) {
            ZStack {
                glassTabPicker
                HStack {
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark").font(.title3.weight(.semibold)).frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel("Close cook mode")
                }
            }
            Text(recipe.displayName)
                .font(.headline)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 24)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 12)
    }

    private var glassTabPicker: some View {
        GlassEffectContainer(spacing: 4) {
            HStack(spacing: 2) {
                ForEach(Tab.allCases, id: \.self) { item in
                    let selected = tab == item
                    Button {
                        withAnimation(.snappy(duration: 0.25)) { tab = item }
                    } label: {
                        Text(item.rawValue)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(selected ? .white : .white.opacity(0.75))
                            .padding(.horizontal, 18)
                            .padding(.vertical, 9)
                            .background {
                                if selected {
                                    Capsule()
                                        .fill(.white.opacity(0.18))
                                        .matchedGeometryEffect(id: "cookModeTab", in: tabNamespace)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .glassEffect(.regular.interactive(), in: .capsule)
        }
    }

    private var steps: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 40) {
                ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                    VStack(alignment: .leading, spacing: 14) {
                        Text("STEP \(index + 1)")
                            .font(.callout.weight(.bold))
                            .foregroundStyle(palette.accent)
                        StepText(
                            text: step.text,
                            size: 24,
                            timerLabel: "Step \(index + 1)",
                            chipScope: recipe.id
                        )
                        StepIngredients(recipe: recipe, step: step, accent: .white, barColor: .white.opacity(0.28), size: 17)
                    }
                    .id(index)
                    .opacity(index == (currentStep ?? 0) ? 1 : 0.3)
                    .animation(.easeInOut(duration: 0.25), value: currentStep)
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, 24)
            .padding(.top, 12)
            .padding(.bottom, 360)
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $currentStep, anchor: .top)
        .scrollIndicators(.hidden)
    }

    private var ingredientList: some View {
        ScrollView {
            VStack(spacing: 12) {
                ForEach(Array(recipe.ingredients.enumerated()), id: \.offset) { _, item in
                    Text(item.display)
                        .font(.body)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 15)
                        .background(.white.opacity(0.1), in: .rect(cornerRadius: 20))
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 40)
        }
    }
}
