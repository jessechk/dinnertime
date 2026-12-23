import SwiftUI

struct SignInView: View {
    @Environment(Catalogue.self) private var catalogue
    @State private var isJoining = false
    @State private var email = ""
    @State private var password = ""
    @State private var displayName = ""
    @State private var inviteCode = ""
    @State private var busy = false
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 24) {
                    VStack(spacing: 8) {
                        Image(systemName: "fork.knife.circle.fill")
                            .font(.system(size: 64))
                            .foregroundStyle(Color(RecipePalette.bronze))
                        Text("Dinnertime")
                            .font(.largeTitle.bold())
                        Text(isJoining ? "Join your family's household" : "Sign in to your family's recipes")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.top, 48)

                    VStack(spacing: 12) {
                        if isJoining {
                            TextField("Invite code", text: $inviteCode)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .padding(14)
                                .background(Color(RecipePalette.cardBackground), in: .rect(cornerRadius: 14))
                            TextField("Your name", text: $displayName)
                                .padding(14)
                                .background(Color(RecipePalette.cardBackground), in: .rect(cornerRadius: 14))
                        }

                        TextField("Email", text: $email)
                            .keyboardType(.emailAddress)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(14)
                            .background(Color(RecipePalette.cardBackground), in: .rect(cornerRadius: 14))

                        SecureField("Password", text: $password)
                            .padding(14)
                            .background(Color(RecipePalette.cardBackground), in: .rect(cornerRadius: 14))
                    }

                    if let errorMessage {
                        Text(errorMessage)
                            .font(.footnote)
                            .foregroundStyle(.red)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    Button {
                        Task { await submit() }
                    } label: {
                        HStack {
                            if busy { ProgressView().tint(Color(RecipePalette.onBronze)) }
                            Text(isJoining ? "Join Household" : "Sign In")
                                .font(.headline)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 15)
                        .background(Color(RecipePalette.bronze), in: .rect(cornerRadius: 14))
                        .foregroundStyle(Color(RecipePalette.onBronze))
                    }
                    .disabled(busy || email.isEmpty || password.isEmpty || (isJoining && (inviteCode.isEmpty || displayName.isEmpty)))

                    Button(isJoining ? "Already have an account? Sign in" : "Have a family invite code? Join") {
                        withAnimation {
                            isJoining.toggle()
                            errorMessage = nil
                        }
                    }
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color(RecipePalette.bronze))
                }
                .padding(24)
            }
            .background(Color(RecipePalette.pageBackground))
        }
    }

    private func submit() async {
        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            if isJoining {
                try await catalogue.register(
                    inviteCode: inviteCode,
                    email: email,
                    displayName: displayName,
                    password: password
                )
            } else {
                try await catalogue.signIn(email: email, password: password)
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
