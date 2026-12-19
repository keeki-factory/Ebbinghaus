//
//  APIClient.swift
//  Ebbinghaus
//
//  Talks to the `api` Edge Function (supabase/functions/api/index.ts).
//  Every data request is signed with App Attest and carries a one-time server challenge.
//

import DeviceCheck
import Foundation
import Supabase

enum APIError: LocalizedError {
    case server(status: Int, code: String, message: String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .server(_, let code, let message):
            switch code {
            case "passkey_required":
                "パスキーでサインインし直してください。"
            case "unauthenticated":
                "ログインの有効期限が切れました。もう一度ログインしてください。"
            case "app_attest_failed", "attest_key_unknown":
                "アプリの正当性を確認できませんでした。(\(message))"
            default:
                message
            }
        case .invalidResponse:
            "サーバーの応答を読み取れませんでした。"
        }
    }

    var code: String? {
        if case .server(_, let code, _) = self { return code }
        return nil
    }
}

final class APIClient {
    static let shared = APIClient()

    private struct ErrorBody: Decodable {
        let error: String
        let code: String?
    }

    private let attest = AppAttestManager()
    private let encoder = JSONEncoder.supabase()
    private let decoder = JSONDecoder.supabase()
    private let session = URLSession(configuration: .ephemeral)
    /// Requests are sent one at a time: the App Attest counter must reach the server in order.
    private var tail: Task<Void, Never>?

    private init() {}

    /// Sends `action` with the fields of `payload` and decodes the response.
    func call<Response: Decodable>(
        _ action: String,
        payload: some Encodable = [String: String](),
        as type: Response.Type = Response.self
    ) async throws -> Response {
        let fields = try payloadObject(payload)
        let previous = tail
        let task = Task { () async throws -> Response in
            await previous?.value
            return try await self.signedCall(action, fields: fields, allowRetry: true)
        }
        tail = Task { _ = try? await task.value }
        return try await task.value
    }

    private func signedCall<Response: Decodable>(
        _ action: String,
        fields: [String: Any],
        allowRetry: Bool
    ) async throws -> Response {
        do {
            let keyID = try await attest.attestedKeyID(
                requestChallenge: { try await self.unsignedCall(["action": "attest.challenge"]) },
                register: { keyID, attestation, challengeID in
                    let _: [String: Bool] = try await self.unsignedCall([
                        "action": "attest.register",
                        "keyId": keyID,
                        "attestation": attestation.base64EncodedString(),
                        "challengeId": challengeID,
                    ])
                }
            )
            let challenge: AppAttestManager.Challenge = try await unsignedCall(["action": "assert.challenge"])

            var object = fields
            object["action"] = action
            object["challengeId"] = challenge.challengeId
            let body = try JSONSerialization.data(withJSONObject: object)
            let assertion = try await attest.assertion(keyID: keyID, clientData: body)
            return try await send(body: body, headers: [
                "X-App-Attest-Key-Id": keyID,
                "X-App-Attest-Assertion": assertion.base64EncodedString(),
            ])
        } catch let error as APIError where allowRetry && error.code == "attest_key_unknown" {
            attest.reset()
            return try await signedCall(action, fields: fields, allowRetry: false)
        } catch let error as DCError where allowRetry && error.code == .invalidKey {
            attest.reset()
            return try await signedCall(action, fields: fields, allowRetry: false)
        }
    }

    private func unsignedCall<Response: Decodable>(_ object: [String: Any]) async throws -> Response {
        try await send(body: JSONSerialization.data(withJSONObject: object), headers: [:])
    }

    private func send<Response: Decodable>(body: Data, headers: [String: String]) async throws -> Response {
        guard let client = SupabaseConfiguration.client else {
            throw ProblemsRepositoryError.supabaseNotConfigured
        }
        let accessToken = try await client.auth.session().accessToken

        var request = URLRequest(url: SupabaseConfiguration.apiFunctionURL)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue(SupabaseConfiguration.publishableKey, forHTTPHeaderField: "apikey")
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let body = try? decoder.decode(ErrorBody.self, from: data)
            throw APIError.server(
                status: http.statusCode,
                code: body?.code ?? "http_\(http.statusCode)",
                message: body?.error ?? HTTPURLResponse.localizedString(forStatusCode: http.statusCode)
            )
        }
        do {
            return try decoder.decode(Response.self, from: data)
        } catch {
            print("API decode failed: \(error)")
            throw APIError.invalidResponse
        }
    }

    private func payloadObject(_ payload: some Encodable) throws -> [String: Any] {
        let data = try encoder.encode(payload)
        guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw APIError.invalidResponse
        }
        return object
    }
}
