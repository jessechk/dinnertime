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
    @State private var heroImage: UIImage?

    init(recipe: Recipe) {
        self.recipe = recipe
    }

    private var saved: Bool { catalogue.isFavorite(recipe.id) }
    private var rating: Int? { catalogue.rating(for: recipe.id) }
    private var notes: [RecipeNote] { catalogue.notes(for: recipe.id) }
    private var cookedOn: Double { catalogue.lastCookedTimestamp(for: recipe.id) }
    private var palette: RecipePalette {
        let _ = heroImage
        return catalogue.palette(for: recipe)
    }

    @State private var screenHeight: CGFloat = 874
    @State private var scrollOffset: CGFloat = 0
    @State private var scroll = ScrollPosition(edge: .top)
    /// Where each section starts, measured in the page's own coordinates.
    @State private var sectionTops: [PageSection: CGFloat] = [:]
    /// Status bar, navigation bar and tabs: a section jumped to starts just below this.
    private let headerHeight: CGFloat = 175

    /// The sharp photo fills the top ~48% of the screen, matching Apple News+ (01-hero.png).
    private var photoHeight: CGFloat { screenHeight * 0.50 }
    /// Tight feather at the bottom edge of the photo blending smoothly into the colored background.
    private let photoFade: CGFloat = 110

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                heroSection
                content
            }
            .coordinateSpace(name: "page")
        }
        .scrollPosition($scroll)
        .scrollIndicators(.hidden)
        // No fade at the top edge: keep the photo sharp all the way under the status bar.
        .scrollEdgeEffectHidden(true, for: .top)
        .background(Color(RecipePalette.pageBackground))
        .ignoresSafeArea(edges: .top)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { screenHeight = $0 }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { _, y in
            // Only track scrollOffset while the hero is on-screen so scrolling through
            // Ingredients & Directions doesn't trigger per-frame SwiftUI body re-renders.
            let clamped = min(y, photoHeight + 140)
            if abs(clamped - scrollOffset) > 0.5 { scrollOffset = clamped }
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
        .task(id: recipe.id) {
            heroImage = await catalogue.loadImage(for: recipe, variant: .hero, extractPalette: true)
        }
        .overlay(alignment: .top) {
            if showBar {
                headerBar { jump(to: $0) }
                    .transition(.opacity)
            }
        }
        .background(Color(RecipePalette.pageBackground))
        .overlay(alignment: .bottom) { TimerPills() }
        .timerPickerSheet()
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .topBarTrailing) { moreMenu } }
        .fullScreenCover(isPresented: $cooking) {
            CookModeView(
                recipe: recipe,
                palette: palette,
                cookedOn: Binding(
                    get: { cookedOn },
                    set: { newVal in
                        if newVal > 0 { catalogue.markCooked(recipe.id, servings: recipe.baseServings) }
                    }
                )
            )
        }
        .sheet(isPresented: $editingNote) {
            NoteSheet { text in
                catalogue.addNote(text, for: recipe.id)
            }
        }
    }

    // MARK: Hero photo + seamless colored backdrop (Apple News+ style)

    /// Unified hero block: the sharp photo scrolls smoothly with the title (and stretches on pull-down),
    /// with its bottom edge feathered directly into a blurred + tinted copy of the same photo so a hard
    /// photo edge is never visible in any scroll direction.
    private var heroSection: some View {
        let overscroll = max(0, -scrollOffset)
        let parallax = max(0, scrollOffset) * 0.42
        let resolvedImage = heroImage ?? catalogue.image(for: recipe, variant: .hero)

        return VStack(alignment: .leading, spacing: 0) {
            // Sharp photo at the top: stretches on pull-down, and shifts up gently (parallax) as you scroll down.
            GeometryReader { geo in
                if let image = resolvedImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: photoHeight + overscroll)
                        .clipped()
                        .mask {
                            VStack(spacing: 0) {
                                Color.black
                                LinearGradient(
                                    stops: [
                                        .init(color: .black, location: 0.0),
                                        .init(color: .black.opacity(0.65), location: 0.4),
                                        .init(color: .clear, location: 1.0),
                                    ],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .frame(height: photoFade)
                            }
                        }
                        .offset(y: parallax - overscroll)
                }
            }
            .frame(height: photoHeight)
            .zIndex(0)

            heroText
                .padding(.top, -24)
                .background {
                    // Opaque blurred + tinted backdrop behind all of heroText, feathered smoothly at the top edge
                    // so the parallax photo glides seamlessly behind it with zero ghosting and zero seam.
                    ZStack {
                        palette.hero
                        if let image = resolvedImage {
                            GeometryReader { proxy in
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: proxy.size.width, height: proxy.size.height)
                                    .blur(radius: 48, opaque: true)
                                    .clipped()
                            }
                        }
                        palette.hero.opacity(0.76)
                    }
                    .mask {
                        VStack(spacing: 0) {
                            LinearGradient(
                                stops: [
                                    .init(color: .clear, location: 0.0),
                                    .init(color: .black.opacity(0.5), location: 0.48),
                                    .init(color: .black, location: 1.0),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                            .frame(height: 110)
                            Color.black
                        }
                    }
                    .padding(.top, -84)
                }
                .zIndex(1)
        }
        .background {
            // Full-bleed blurred + tinted color backdrop behind the entire hero (including overscroll).
            ZStack {
                palette.hero
                if let image = resolvedImage {
                    GeometryReader { proxy in
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(width: proxy.size.width, height: proxy.size.height + overscroll)
                            .blur(radius: 48, opaque: true)
                            .clipped()
                            .offset(y: -overscroll)
                    }
                }
                palette.hero.opacity(0.55)
            }
            .padding(.top, -overscroll)
        }
    }

    private var heroText: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text(recipe.displayName)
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
                heroButton(saved ? "Saved" : "Save", saved ? "bookmark.fill" : "bookmark") {
                    catalogue.toggleFavorite(recipe.id)
                }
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
        .environment(\.colorScheme, .dark)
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
        // Extends below the page so pulling past the end shows the page background, not the photo.
        .background(alignment: .top) { Color(RecipePalette.pageBackground).padding(.bottom, -2000) }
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
            .background(Color(RecipePalette.cardBackground), in: .rect(cornerRadius: 16))
    }

    // MARK: Directions (05, 06)

    private var directions: some View {
        VStack(alignment: .leading, spacing: 26) {
            sectionTitle("Directions", "Total Time: \(recipe.timeText)")
            ForEach(Array(recipe.steps.enumerated()), id: \.offset) { index, step in
                VStack(alignment: .leading, spacing: 12) {
                    Text("STEP \(index + 1)")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(palette.pageAccent)
                    StepText(
                        text: step.text,
                        keywords: recipe.keywords(for: step),
                        timerLabel: "Step \(index + 1)",
                        chipScope: recipe.id
                    )
                    StepIngredients(recipe: recipe, step: step, accent: .primary, barColor: .primary.opacity(0.24))
                }
            }
        }
    }

    // MARK: End of recipe (07)

    private var endButtons: some View {
        VStack(spacing: 12) {
            wideButton("Start Cooking", "frying.pan") { cooking = true }
            wideButton(cookedOn > 0 ? "Cooked \(cookedDate)" : "Mark as Cooked", cookedOn > 0 ? "checkmark.seal.fill" : "checkmark.seal") {
                catalogue.markCooked(recipe.id, servings: recipe.baseServings)
            }
            wideButton("Add Notes", "note.text") { editingNote = true }
            ForEach(notes) { item in
                VStack(alignment: .leading, spacing: 6) {
                    Text(item.authorName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.pageAccent)
                    Text(item.body)
                        .font(.subheadline)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(18)
                .background(Color(RecipePalette.cardBackground), in: .rect(cornerRadius: 18))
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
                .background(Color(RecipePalette.actionButtonBackground), in: .capsule)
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
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(palette.pageAccent)
            Text(body).font(.subheadline)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(Color(RecipePalette.cardBackground), in: .rect(cornerRadius: 18))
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
            Text(recipe.displayName)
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
        .foregroundStyle(.white)
        .background {
            // The top of the photo, blurred and tinted, as behind Apple's header (recording 13).
            ZStack(alignment: .top) {
                palette.hero
                if let image = heroImage ?? catalogue.image(for: recipe, variant: .hero) {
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
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .ignoresSafeArea(edges: .top)
        }
    }

    private var moreMenu: some View {
        Menu {
            ShareLink(item: shareText) { Label("Share Recipe", systemImage: "square.and.arrow.up") }
            Button { catalogue.toggleFavorite(recipe.id) } label: {
                Label(saved ? "Unsave Recipe" : "Save Recipe", systemImage: saved ? "bookmark.fill" : "bookmark")
            }
            Menu {
                ForEach(1...5, id: \.self) { stars in
                    Button {
                        catalogue.setRating(stars, for: recipe.id)
                    } label: {
                        Label(String(repeating: "★", count: stars), systemImage: rating == stars ? "checkmark" : "star")
                    }
                }
                if rating != nil {
                    Button("Clear Rating", role: .destructive) { catalogue.setRating(nil, for: recipe.id) }
                }
            } label: {
                Label(rating.map { "Rated \($0)/5" } ?? "Rate Recipe", systemImage: "star")
            }
            Divider()
            Button { cooking = true } label: { Label("Start Cooking", systemImage: "frying.pan") }
            Button { catalogue.markCooked(recipe.id, servings: recipe.baseServings) } label: {
                Label("Mark as Cooked", systemImage: "checkmark.seal")
            }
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

/// The Apple News notes sheet (12) — adds a shared household note.
struct NoteSheet: View {
    let onSave: (String) -> Void
    @State private var draft = ""
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        NavigationStack {
            TextEditor(text: $draft)
                .focused($focused)
                .scrollContentBackground(.hidden)
                .padding(12)
                .background(Color(RecipePalette.chipBackground), in: .rect(cornerRadius: 22))
                .padding(16)
                .overlay(alignment: .topLeading) {
                    if draft.isEmpty {
                        Text("Add a note for your household…").foregroundStyle(.tertiary).padding(.horizontal, 33).padding(.top, 36).allowsHitTesting(false)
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
                            let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !text.isEmpty { onSave(text) }
                            dismiss()
                        } label: { Image(systemName: "checkmark") }
                    }
                }
        }
        .onAppear { focused = true }
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
