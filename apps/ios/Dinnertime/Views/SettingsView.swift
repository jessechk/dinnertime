import SwiftUI

struct SettingsView: View {
    @Environment(Catalogue.self) private var catalogue
    @AppStorage("appearanceMode") private var appearanceMode: AppearanceMode = .auto
    @State private var inviteCode: String?
    @State private var inviteError: String?
    @State private var creatingInvite = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            List {
                if let user = catalogue.currentUser {
                    Section("Account") {
                        LabeledContent("Name", value: user.displayName)
                        LabeledContent("Email", value: user.email)
                        Picker("Units", selection: Binding(
                            get: { user.unitSystem },
                            set: { newValue in Task { await catalogue.setUnitSystem(newValue) } }
                        )) {
                            Text("US (cups, oz, lb)").tag("US")
                            Text("Metric (g, ml)").tag("metric")
                        }
                    }
                }

                Section("Appearance") {
                    Picker("Appearance", selection: $appearanceMode) {
                        ForEach(AppearanceMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                }

                Section("Household") {
                    ForEach(catalogue.householdMembers) { member in
                        HStack {
                            Text(member.displayName)
                            Spacer()
                            Text(member.role.capitalized)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Button {
                        Task { await generateInvite() }
                    } label: {
                        HStack {
                            Label("Create Family Invite Code", systemImage: "person.badge.plus")
                            if creatingInvite { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(creatingInvite)

                    if let inviteCode {
                        HStack {
                            Text(inviteCode)
                                .font(.system(.body, design: .monospaced))
                                .textSelection(.enabled)
                            Spacer()
                            Button(copied ? "Copied" : "Copy") {
                                UIPasteboard.general.string = inviteCode
                                copied = true
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    if let inviteError {
                        Text(inviteError).font(.footnote).foregroundStyle(.red)
                    }
                }

                Section("Offline Cache") {
                    LabeledContent("Cached Recipes", value: "\(catalogue.recipeCount)")
                    LabeledContent("Saved Recipes", value: "\(catalogue.favoriteIds.count)")
                    Button {
                        Task { await catalogue.syncAll() }
                    } label: {
                        HStack {
                            Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                            if catalogue.isSyncing { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(catalogue.isSyncing)
                }

                Section {
                    Button("Sign Out", role: .destructive) {
                        Task { await catalogue.signOut() }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color(RecipePalette.pageBackground))
            .navigationTitle("Settings")
        }
    }

    private func generateInvite() async {
        creatingInvite = true
        inviteError = nil
        copied = false
        defer { creatingInvite = false }
        do {
            inviteCode = try await catalogue.createInvite()
        } catch {
            inviteError = error.localizedDescription
        }
    }
}
