import AuthenticationServices
import CryptoKit
import SwiftUI

struct SignInView: View {
    @Environment(AppModel.self) private var model
    @State private var runner = ActionRunner()

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "tree")
                .font(.system(size: 72, weight: .light))
                .foregroundStyle(.tint)
                .accessibilityHidden(true)
            VStack(spacing: 12) {
                Text("Aevum")
                    .font(.system(.largeTitle, design: .serif, weight: .semibold))
                Text("Your family's photos and stories, kept together and shared only with the people you invite.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            AppleSignInButton(label: .continue) { credential in
                await runner.run { try await model.backend.signIn(with: credential) }
            } onFailure: {
                runner.error = .appleSignInFailed
            }
            .disabled(runner.isRunning)
            Text("Accounts are for adults. Children belong in the family tree, not in the sign-in.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
        }
        .padding(32)
        .frame(maxWidth: 480)
        .errorAlert(runner)
    }
}

/// Apple's button, with the nonce that ties its answer to this one request.
struct AppleSignInButton: View {
    let label: SignInWithAppleButton.Label
    let onCredential: (AppleCredential) async -> Void
    let onFailure: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var nonce = ""

    var body: some View {
        SignInWithAppleButton(label) { request in
            nonce = Self.makeNonce()
            request.requestedScopes = [.fullName, .email]
            request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
        } onCompletion: { result in
            switch result {
            case let .success(authorization):
                guard
                    let apple = authorization.credential as? ASAuthorizationAppleIDCredential,
                    let token = apple.identityToken.flatMap({ String(data: $0, encoding: .utf8) })
                else { return onFailure() }
                let credential = AppleCredential(
                    identityToken: token,
                    rawNonce: nonce,
                    authorizationCode: apple.authorizationCode.flatMap { String(data: $0, encoding: .utf8) },
                    fullName: apple.fullName
                )
                Task { await onCredential(credential) }
            case let .failure(error):
                // Closing Apple's sheet is a choice, not a problem.
                if (error as? ASAuthorizationError)?.code != .canceled { onFailure() }
            }
        }
        .signInWithAppleButtonStyle(prefersWhite ? .white : .black)
        .frame(height: 50)
        .id(colorScheme)
    }

    private var prefersWhite: Bool {
        #if os(visionOS)
        true
        #else
        colorScheme == .dark
        #endif
    }

    private static func makeNonce() -> String {
        var generator = SystemRandomNumberGenerator()
        return (0..<32).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max, using: &generator)) }.joined()
    }
}
