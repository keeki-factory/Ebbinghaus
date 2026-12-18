import AuthenticationServices
import Observation
@_spi(Experimental) import Supabase
import SwiftUI
import UIKit

struct AuthenticatedRootView: View {
    @Binding var pendingAuthURL: URL?
    @State private var model = AuthenticationViewModel()
    @State private var isReady = false
    @State private var isHandlingAuthURL = false

    var body: some View {
        Group {
            switch model.screen {
            case .loading:
                ProgressView()
            case .signIn:
                LoginView(model: model)
            case .passkey:
                PasskeyRequiredView(model: model)
            case .content:
                ContentView()
            }
        }
        .task {
            await model.start()
            isReady = true
            await handlePendingAuthURL()
        }
        .onChange(of: pendingAuthURL) { _, url in
            guard isReady, url != nil else { return }
            Task { await handlePendingAuthURL() }
        }
    }

    @MainActor
    private func handlePendingAuthURL() async {
        guard isReady, !isHandlingAuthURL, let url = pendingAuthURL else { return }
        isHandlingAuthURL = true
        defer { isHandlingAuthURL = false }

        await model.handleAuthRedirect(url)
        if pendingAuthURL == url {
            pendingAuthURL = nil
        }
    }
}

#Preview {
    AuthenticatedRootView(pendingAuthURL: .constant(nil))
}

@MainActor
@Observable
private final class AuthenticationViewModel {
    enum Screen {
        case loading
        case signIn
        case passkey
        case content
    }

    var screen: Screen = .loading
    var email = ""
    var password = ""
    var isBusy = false
    var errorMessage: String?
    var informationMessage: String?
    var hasPasskey = false

    private var hasStarted = false
    private let passkeySession = PasskeyWebAuthenticationSession()

    func start() async {
        guard !hasStarted else { return }
        hasStarted = true

        guard let client = SupabaseConfiguration.client else {
            screen = .signIn
            errorMessage = "Supabaseの設定が見つかりません。設定を確認してください。"
            return
        }

        if client.auth.currentSession != nil {
            await refreshPasskeyStatus()
        } else {
            screen = .signIn
        }

//        for await (_, session) in client.auth.authStateChanges {
//            guard !Task.isCancelled else { return }
//            guard session != nil else {
//                screen = .signIn
//                hasPasskey = false
//                password = ""
//                continue
//            }
//            await refreshPasskeyStatus()
//        }
    }
    
    func signUpWithOTP() async {
        await perform {
            guard let client = SupabaseConfiguration.client else {
                throw AuthenticationError.supabaseNotConfigured
            }
            try await client.auth.signInWithOTP(
                email: email,
                options: EmailOTPOptions(
                    redirectTo: URL(string: "ebbinghaus://login-callback")
                )
            )
            informationMessage = "認証メールを送信しました。メール内のリンクを開いてください。"
        }
    }

    func handleAuthRedirect(_ url: URL) async {
        print("handleAuthRedirectが呼ばれました。")
        print("url.scheme: \(url.scheme), url.host: \(url.host)")
        guard url.scheme == "ebbinghaus", url.host == "login-callback" else { return }
        print("guardに引っかかりました。")
        await perform {
            guard let client = SupabaseConfiguration.client else {
                print("errorです。")
                throw AuthenticationError.supabaseNotConfigured
            }
            print("handleRedirectします。")
            try await client.auth.handleRedirect(url)
            print("falseになります")
            hasPasskey = false
            screen = .passkey
        }
    }

    func registerPasskey() async {
        await perform {
            guard let client = SupabaseConfiguration.client else {
                throw AuthenticationError.supabaseNotConfigured
            }

            let passkeys: [PasskeyListItem] = try await client.auth.passkeys.list()
            if passkeys.isEmpty {
                _ = try await client.auth.passkeys.register()
            } else {
                hasPasskey = true
                _ = try await client.auth.passkeys.signIn()
            }
            hasPasskey = true
            screen = .content
        }
    }

    func signInWithPasskey() async {
        await perform {
            guard let client = SupabaseConfiguration.client else {
                throw AuthenticationError.supabaseNotConfigured
            }
            _ = try await client.auth.passkeys.signIn()
            screen = .content
        }
    }

    func authenticateWithPasskey() async {
        await perform {
            guard let client = SupabaseConfiguration.client else {
                throw AuthenticationError.supabaseNotConfigured
            }
            
            let passkeys = try await client.auth.passkeys.list()
            if passkeys.isEmpty {
                let session = try await client.auth.passkeys.signIn()
            }
            
//            do {
//                let response = try await client.auth.signInWithPasskey(
//                    presentationAnchor: <#T##ASPresentationAnchor#>
//                )
//                
//                print("signed in as \(response.user?.email ?? "")")
//            } catch {
//                print(error)
//            }
            
            
//            let responseData = try await client.functions.invoke(
//                "passkey",
//                options: FunctionInvokeOptions(body: ["action": "start"])
//            )
//            let response = try JSONDecoder().decode(PasskeyStartResponse.self, from: responseData)
//            guard let url = URL(string: response.url) else {
//                throw AuthenticationError.invalidPasskeyURL
//            }
//
//            let callbackURL = try await passkeySession.start(url: url)
//            guard callbackURL.scheme == "ebbinghaus" else {
//                throw AuthenticationError.invalidPasskeyCallback
//            }
//            await refreshPasskeyStatus()
//            guard screen == .content else {
//                throw AuthenticationError.passkeyVerificationFailed
//            }
        }
    }

    func signOut() async {
        await perform {
            guard let client = SupabaseConfiguration.client else {
                throw AuthenticationError.supabaseNotConfigured
            }
            try await client.auth.signOut()
        }
    }

    private func refreshPasskeyStatus() async {
        guard let client = SupabaseConfiguration.client else {
            screen = .signIn
            errorMessage = "Supabaseの設定が見つかりません。設定を確認してください。"
            return
        }
        
        // @_spi(Experimental) import Supabase
        
        do {
            let passkeys: [PasskeyListItem] = try await client.auth.passkeys.list()
            if passkeys.isEmpty {
                // passkey登録
                let passkey = try await client.auth.passkeys.register()
                print("registered passkey \(passkey.id)")
                screen = .content
            } else {
                screen = .content
            }
        } catch {
            print("failed refreshPasskeyStatus: \(error)")
        }
        
        
        screen = .content
//        do {
        
//            let aal = try await client.auth.mfa.assuranceLevel()
//            let currentLevel = aal.currentLevel
//            let nextLevel = aal.nextLevel
//            
//            if nextLevel != .aal2 {
//                // TODO: パスキーを追加させる
//                let passkey = try await client.auth.passkeys.register()
//                print("Registered passkey \(passkey.id)")
//            } else if currentLevel == .aal1 {
//                // TODO: パスキーの認証を行う。
//                let session = try await client.auth.passkeys.signIn()
//                let user = session.user
//            }
//        } catch {
//            print("error: \(error)")
//        }
//        do {
//            let data = try await client.functions.invoke(
//                "passkey",
//                options: FunctionInvokeOptions(body: ["action": "status"])
//            )
//            let status = try JSONDecoder().decode(PasskeyStatusResponse.self, from: data)
//            hasPasskey = status.hasCredential
//            screen = status.verified ? .content : .passkey
//            errorMessage = nil
//        } catch {
//            screen = .passkey
//            errorMessage = error.localizedDescription
//        }
        do {
//            let passkey = try await client.auth.registerPasskey(
//                presentationAnchor:view.window
//            )
//            print("Registered passkey \(passkey.id )")
        } catch {
            print(error)
        }
    }

    // load画面を表示する
    private func perform(_ operation: () async throws -> Void) async {
        guard !isBusy else { return }
        isBusy = true
        errorMessage = nil
        informationMessage = nil
        defer { isBusy = false }

        do {
            try await operation()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct LoginView: View {
    @Bindable var model: AuthenticationViewModel
    @State private var form: Form?

    private enum Form: Equatable {
        case signUp
    }

    var body: some View {
        VStack(spacing: 20) {
            Spacer()

            Image("Ebbinghaus_logo")
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 220, maxHeight: 140)

            if let errorMessage = model.errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
            if let informationMessage = model.informationMessage {
                Text(informationMessage)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            if form != nil {
                credentialForm
            } else {
                Button("ログイン") {
                    Task { await model.signInWithPasskey() }
                }
                .buttonStyle(.borderedProminent)

                Button("(または)サインアップ") {
                    form = .signUp
                }
                .buttonStyle(.plain)
                .disabled(model.isBusy)
            }

            if model.isBusy {
                ProgressView()
            }

            Spacer()
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.blue.opacity(0.08).ignoresSafeArea())
        .task {
            
        }
    }

    private var credentialForm: some View {
        VStack(spacing: 14) {
            TextField("メールアドレス", text: $model.email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
//            SignInWithAppleButton { request in
//                request.requestedScopes = [.email, .fullName]
//            } onCompletion: { result in
//                guard let client = SupabaseConfiguration.client else {
//                    return
//                }
//                
//                guard let credential = try result.get().credential as? ASAuthorizationAppleIDCredential else {
//                    return
//                  }
//                
//                guard let idToken = credential.identityToken
//                  .flatMap({ String(data: $0, encoding: .utf8) })
//                else {
//                  return
//                }
//                
//                try await client.auth.(
//                  credentials: .init(
//                    provider: .apple,
//                    idToken: idToken
//                  )
//                )
//            }.fixedSize()

//            SecureField("パスワード", text: $model.password)
//                .textContentType(form == .signUp ? .newPassword : .password)
//                .textFieldStyle(.roundedBorder)

            Button("認証コードを送信") {
                Task {
                    await model.signUpWithOTP()
                }
                
            }
            .buttonStyle(.borderedProminent)
            .disabled(model.isBusy || model.email.isEmpty)

            Button("戻る") {
                self.form = nil
            }
            .disabled(model.isBusy)
        }
        
    }
}

private struct OTPView: View {
    var body: some View {
        Text("otp")
    }
}

private struct PasskeyRequiredView: View {
    @Bindable var model: AuthenticationViewModel

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "person.badge.key.fill")
                .font(.system(size: 56))
                .foregroundStyle(.blue)
            Text("パスキー認証")
                .font(.largeTitle.bold())
            Text(model.hasPasskey
                 ? "続行するには登録済みのパスキーで認証してください。"
                 : "続行するには、このアカウントにパスキーを登録してください。")
                .multilineTextAlignment(.center)
            if let errorMessage = model.errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
                Button("もう一度試す") {
                    Task { await model.registerPasskey() }
                }
                .disabled(model.isBusy)
            }
            if model.isBusy {
                ProgressView()
            }
            Spacer()

        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.blue.opacity(0.08).ignoresSafeArea())
        .task {
            await model.registerPasskey()
        }
    }
}

@MainActor
private final class PasskeyWebAuthenticationSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var session: ASWebAuthenticationSession?

    func start(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: "ebbinghaus"
            ) { callbackURL, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if let callbackURL {
                    continuation.resume(returning: callbackURL)
                } else {
                    continuation.resume(throwing: AuthenticationError.invalidPasskeyCallback)
                }
            }
            session.presentationContextProvider = self
            self.session = session
            guard session.start() else {
                continuation.resume(throwing: AuthenticationError.unableToStartPasskeySession)
                return
            }
        }
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) ?? UIWindow()
    }
}

private struct PasskeyStartResponse: Decodable {
    let url: String
}


private struct PasskeyStatusResponse: Decodable {
    let verified: Bool
    let hasCredential: Bool
}

private enum AuthenticationError: LocalizedError {
    case supabaseNotConfigured
    case invalidPasskeyURL
    case invalidPasskeyCallback
    case unableToStartPasskeySession
    case passkeyVerificationFailed

    var errorDescription: String? {
        switch self {
        case .supabaseNotConfigured:
            return "Supabaseの設定が見つかりません。"
        case .invalidPasskeyURL:
            return "パスキー認証URLが不正です。"
        case .invalidPasskeyCallback:
            return "パスキー認証の応答が不正です。"
        case .unableToStartPasskeySession:
            return "パスキー認証画面を開始できませんでした。"
        case .passkeyVerificationFailed:
            return "パスキー認証を完了できませんでした。"
        }
    }
}
