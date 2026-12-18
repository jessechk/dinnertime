import SwiftUI

/// The recipe page, modelled on Apple News+ recipes (archive/reference-screens/apple-news/01–07, 11),
/// with each step's ingredients and amounts shown under the step.
struct RecipeView: View {
    let recipe: Recipe

    @Environment(Catalogue.self) private var catalogue
    @State private var section: PageSection = .ingredients
    @State private var showBar = false
    @State private var cooking = false
    @State private var editingNote = false
    @AppStorage private var saved: Bool
    @AppStorage private var cookedOn: Double
    @AppStorage private var note: String

    init(recipe: Recipe) {
        self.recipe = recipe
        _saved = AppStorage(wrappedValue: false, "saved.\(recipe.id)")
        _cookedOn = AppStorage(wrappedValue: 0, "cooked.\(recipe.id)")
        _note = AppStorage(wrappedValue: "", "note.\(recipe.id)")
    }

    private var palette: RecipePalette { catalogue.palette(for: recipe) }

    @State private var screenHeight: CGFloat = 874
    @State private var scroll = ScrollPosition(edge: .top)
    /// Where each section starts, measured in the page's own coordinates.
    @State private var sectionTops: [PageSection: CGFloat] = [:]
    /// Status bar, navigation bar and tabs: a section jumped to starts just below this.
    private let headerHeight: CGFloat = 175

    /// The photo covers a bit over half the screen, like Apple News, so more of it shows.
    private var photoHeight: CGFloat { screenHeight * 0.56 }
    /// How far the title block overlaps the bottom of the photo.
    private let titleOverlap: CGFloat = 64
    /// Height of the fade from sharp photo into the blurred title background.
    private let blurFade: CGFloat = 160

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: max(photoHeight - titleOverlap, 200))
                hero
                content
            }
            .coordinateSpace(name: "page")
        }
        .scrollPosition($scroll)
        .scrollIndicators(.hidden)
        // No fade at the top edge: it would also fade the blur behind the title and show the sharp photo.
        .scrollEdgeEffectHidden(true, for: .top)
        .background(alignment: .top) { backdrop }
        .ignoresSafeArea(edges: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in
            // The header appears a little before Ingredients reaches it, so it is always up when you
            // jump to a section, and the highlighted tab follows the section you're looking at.
            let past = y > (sectionTops[.ingredients] ?? .infinity) - headerHeight - 60
            if past != showBar { withAnimation(.snappy) { showBar = past } }
            let current = PageSection.tabs.last { (sectionTops[$0] ?? .infinity) - headerHeight - 30 <= y } ?? .ingredients
            if current != section { section = current }
        }
        .task {
            #if DEBUG
            // Screenshot shortcuts: `-openSection directions|more|ingredients`, `-scrollY 800`, `-cookMode YES`.
            let args = UserDefaults.standard
            try? await Task.sleep(for: .milliseconds(400))
            if let name = args.string(forKey: "openSection"),
               let target = PageSection.allCases.first(where: { "\($0)" == name }) { jump(to: target, animated: false) }
            if args.double(forKey: "scrollY") > 0 { scroll.scrollTo(y: args.double(forKey: "scrollY")) }
            // `-scrollY 2500 -tapTab ingredients`: the same as tapping a tab once, from further down the page.
            if let name = args.string(forKey: "tapTab"),
               let target = PageSection.allCases.first(where: { "\($0)" == name }) {
                try? await Task.sleep(for: .milliseconds(800))
                jump(to: target)
            }
            if args.bool(forKey: "cookMode") { cooking = true }
            #endif
        }
        .overlay(alignment: .top) {
            if showBar {
                headerBar { jump(to: $0) }
                    .transition(.opacity)
            }
        }
        .background(Color.black)
        .overlay(alignment: .bottom) { TimerPills() }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { moreMenu.tint(.white) } }
        .fullScreenCover(isPresented: $cooking) {
            CookModeView(recipe: recipe, palette: palette, cookedOn: $cookedOn)
        }
        .sheet(isPresented: $editingNote) { NoteSheet(note: $note) }
    }

    // MARK: Photo backdrop and hero (01, 02, recording 13)

    /// Fixed behind the scrolling page: the sharp photo at the top, and a blurred copy filling the rest
    /// of the screen, so the blur behind the title is made of the photo's own colours.
    private var backdrop: some View {
        ZStack(alignment: .top) {
            palette.hero
            if let image = catalogue.image(for: recipe) {
                Color.clear
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay { Image(uiImage: image).resizable().scaledToFill().blur(radius: 40, opaque: true) }
                    .clipped()
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: photoHeight)
                    .overlay { Image(uiImage: image).resizable().scaledToFill() }
                    .clipped()
            }
        }
        .frame(height: screenHeight)
    }

    /// Blurs and tints whatever is behind it, fading in over `blurFade` points above its top edge.
    private func blurredTint(fade: CGFloat) -> some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            palette.hero.opacity(0.62)
        }
        .mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: fade)
                Color.black
            }
        }
        .padding(.top, -fade)
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(recipe.name)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                Text(sourceLine)
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(palette.accent)
            }

            HStack(alignment: .top, spacing: 0) {
                stat("Total Time", recipe.timeText)
                Rectangle().fill(.white.opacity(0.25)).frame(width: 1, height: 38).padding(.horizontal, 18)
                stat("Servings", "\(recipe.baseServings)")
            }

            HStack(spacing: 10) {
                heroButton("Cook", "frying.pan") { cooking = true }
                heroButton(saved ? "Saved" : "Save", saved ? "bookmark.fill" : "bookmark") { saved.toggle() }
                ShareLink(item: shareText) { heroLabel("Share", "square.and.arrow.up") }
                    .buttonStyle(.plain)
            }

            if let description = recipe.description, !description.isEmpty {
                Text(description)
                    .font(.footnote)
                    .foregroundStyle(palette.accent)
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .top) { blurredTint(fade: blurFade) }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 36) {
            ingredients.background(alignment: .top) { anchor(.ingredients) }
            directions.background(alignment: .top) { anchor(.directions) }
            endButtons
            more.background(alignment: .top) { anchor(.more) }
        }
        .padding(.horizontal, 20)
        .padding(.top, 28)
        .padding(.bottom, 120)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Extends below the page so pulling past the end shows black, not the photo.
        .background(alignment: .top) { Color.black.padding(.bottom, -2000) }
    }

    private var sourceLine: String {
        ["MEALIME", recipe.cuisine?.uppercased()].compactMap { $0 }.joined(separator: " • ")
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.footnote).foregroundStyle(palette.accent.opacity(0.85))
            Text(value).font(.headline).foregroundStyle(.white)
        }
    }

    private func heroButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { heroLabel(title, symbol) }.buttonStyle(.plain)
    }

    private func heroLabel(_ title: String, _ symbol: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: symbol).font(.body)
            Text(title).font(.caption)
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 11)
        .glassEffect(.regular.tint(.white.opacity(0.08)).interactive(), in: .rect(cornerRadius: 18))
    }

    // MARK: Ingredients (03, 04)

    private var ingredients: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("Ingredients", "Servings: \(recipe.baseServings)")
            ForEach(Array(recipe.ingredients.filter { !$0.staple }.enumerated()), id: \.offset) { _, item in
                ingredientCard(item.display)
            }
            let staples = recipe.ingredients.filter(\.staple)
            if !staples.isEmpty {
                Text("From the pantry")
                    .font(.headline)
                    .padding(.top, 14)
                    .padding(.bottom, 2)
                ForEach(Array(staples.enumerated()), id: \.offset) { _, item in ingredientCard(item.display) }
            }
        }
    }

    private func ingredientCard(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Color(white: 0.11), in: .rect(cornerRadius: 16))
    }

    // MARK: Directions (05, 06)

    private var directions: some View {
        VStack(alignment: .leading, spacing: 26) {
            sectionTitle("Directions", "Total Time: \(recipe.timeText)")
            ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                VStack(alignment: .leading, spacing: 12) {
                    Text("STEP \(index + 1)").font(.subheadline.weight(.bold))
                    StepText(text: step.text, keywords: recipe.keywords(for: step), timerLabel: "Step \(index + 1)")
                    StepIngredients(recipe: recipe, step: step, accent: palette.accent)
                }
            }
        }
    }

    // MARK: End of recipe (07)

    private var endButtons: some View {
        VStack(spacing: 12) {
            wideButton("Start Cooking", "frying.pan") { cooking = true }
            wideButton(cookedOn > 0 ? "Cooked \(cookedDate)" : "Mark as Cooked", cookedOn > 0 ? "checkmark.seal.fill" : "checkmark.seal") {
                cookedOn = cookedOn > 0 ? 0 : Date.now.timeIntervalSince1970
            }
            wideButton(note.isEmpty ? "Add Notes" : "Edit Notes", "note.text") { editingNote = true }
            if !note.isEmpty {
                Text(note)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(18)
                    .background(Color(white: 0.11), in: .rect(cornerRadius: 18))
            }
        }
    }

    private var cookedDate: String {
        Date(timeIntervalSince1970: cookedOn).formatted(.dateTime.month(.abbreviated).day())
    }

    private func wideButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.headline)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 18)
                .background(Color(white: 0.11), in: .capsule)
        }
        .buttonStyle(.plain)
    }

    // MARK: More: cookware, nutrition, data quality

    private var more: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionTitle("More", nil)
            if let cookware = recipe.cookware, !cookware.isEmpty {
                infoCard("Cookware", cookware.joined(separator: ", ").capitalizedFirst)
            }
            if let n = recipe.nutrition?.summary, let calories = n.calories {
                let parts = ["\(Int(calories)) cal", n.proteinG.map { "\(Int($0)) g protein" }, n.carbsG.map { "\(Int($0)) g carbs" },
                             n.fatG.map { "\(Int($0)) g fat" }, n.sodiumMg.map { "\(Int($0)) mg sodium" }].compactMap { $0 }
                infoCard("Nutrition per serving", parts.joined(separator: " · "))
            }
            if recipe.amountsQuality != "original" {
                infoCard("About the amounts", recipe.amountsQuality == "scaled_from_2"
                         ? "Doubled from Mealime's 2-serving version, so package sizes may round oddly."
                         : "Converted from a metric 2-serving export, so amounts are approximate.")
            }
        }
    }

    private func infoCard(_ title: String, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(palette.accent)
            Text(body).font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color(white: 0.11), in: .rect(cornerRadius: 18))
    }

    private func sectionTitle(_ title: String, _ subtitle: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.title.weight(.bold))
            if let subtitle { Text(subtitle).font(.subheadline).foregroundStyle(.secondary) }
        }
    }

    // MARK: Sticky section tabs and menu (03, 05, 11)

    /// Records where a section starts, so the tabs can scroll to an exact position.
    private func anchor(_ target: PageSection) -> some View {
        Color.clear
            .frame(height: 0)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("page")).minY } action: { sectionTops[target] = $0 }
    }

    private func jump(to target: PageSection, animated: Bool = true) {
        guard let top = sectionTops[target] else { return }
        section = target
        let y = max(0, top - headerHeight)
        if animated { withAnimation(.smooth) { scroll.scrollTo(y: y) } } else { scroll.scrollTo(y: y) }
    }

    /// Shown once the title has scrolled away: the section tabs on the same blurred photo, which also
    /// sits behind the navigation bar and its two-line title (recording 13).
    private func headerBar(_ jump: @escaping (PageSection) -> Void) -> some View {
        VStack(spacing: 6) {
            // Two centred lines between the back and menu buttons, in the navigation bar's row.
            Text(recipe.name)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 76)
                .frame(height: 44)
                .padding(.top, -50)
            HStack(spacing: 6) {
                ForEach(PageSection.tabs, id: \.self) { item in
                    Button { jump(item) } label: {
                        Text(item.title)
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 7)
                            .background(section == item ? Color.white.opacity(0.18) : .clear, in: .capsule)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity)
        .background {
            // The top of the photo, blurred and tinted, as behind Apple's header (recording 13).
            ZStack(alignment: .top) {
                palette.hero
                if let image = catalogue.image(for: recipe) {
                    // Inside an overlay so the photo's height doesn't make the header taller.
                    Color.clear.overlay(alignment: .top) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(height: photoHeight)
                            .blur(radius: 30, opaque: true)
                    }
                }
                palette.hero.opacity(0.45)
            }
            .clipped()
            .ignoresSafeArea(edges: .top)
        }
    }

    private var moreMenu: some View {
        Menu {
            ShareLink(item: shareText) { Label("Share Recipe", systemImage: "square.and.arrow.up") }
            Button { saved.toggle() } label: { Label(saved ? "Unsave Recipe" : "Save Recipe", systemImage: "bookmark") }
            Divider()
            Button { cooking = true } label: { Label("Start Cooking", systemImage: "frying.pan") }
            Button { cookedOn = Date.now.timeIntervalSince1970 } label: { Label("Mark as Cooked", systemImage: "checkmark.seal") }
            Button { editingNote = true } label: { Label("Add Notes", systemImage: "note.text") }
        } label: {
            Image(systemName: "ellipsis")
        }
    }

    private var shareText: String {
        ([recipe.name, ""] + recipe.ingredients.map { "• " + $0.display } + [""]
         + recipe.steps.enumerated().map { "\($0.offset + 1). \($0.element.text)" }).joined(separator: "\n")
    }
}

enum PageSection: CaseIterable {
    case ingredients, directions, more

    /// The sections with a tab in the header. "More" stays on the page but has no tab.
    static let tabs: [PageSection] = [.ingredients, .directions]

    var title: String {
        switch self {
        case .ingredients: "Ingredients"
        case .directions: "Directions"
        case .more: "More"
        }
    }
}

/// The Apple News notes sheet (12).
struct NoteSheet: View {
    @Binding var note: String
    @State private var draft = ""
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            TextEditor(text: $draft)
                .focused($focused)
                .scrollContentBackground(.hidden)
                .padding(12)
                .background(Color(white: 0.15), in: .rect(cornerRadius: 22))
                .padding(16)
                .overlay(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text("Start writing…").foregroundStyle(.tertiary).padding(.horizontal, 33).padding(.top, 36).allowsHitTesting(false)
                    }
                }
                .navigationTitle("Add Notes")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(role: .cancel) { dismiss() } label: { Image(systemName: "xmark") }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(role: .confirm) {
                            note = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                            dismiss()
                        } label: { Image(systemName: "checkmark") }
                    }
                }
        }
        .onAppear { draft = note; focused = true }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
