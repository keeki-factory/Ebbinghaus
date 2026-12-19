//
//  AppAttestManager.swift
//  Ebbinghaus
//
//  Creates and attests an App Attest key once per installation and signs every
//  API request body with it.
//  https://developer.apple.com/documentation/devicecheck/establishing-your-app-s-integrity
//

import CryptoKit
import DeviceCheck
import Foundation

enum AppAttestError: LocalizedError {
    case unsupported

    var errorDescription: String? {
        switch self {
        case .unsupported:
            "この端末は App Attest に対応していないため、サーバーと通信できません（シミュレータは非対応です）。"
        }
    }
}

final class AppAttestManager {
    nonisolated struct Challenge: Decodable, Sendable {
        let challengeId: String
        let challenge: String
    }

    /// The key identifier is stored in UserDefaults on purpose: App Attest keys do not
    /// survive a reinstall, and UserDefaults is cleared on reinstall as well.
    private static let keyIDDefaultsKey = "appAttestKeyID"
    private let service = DCAppAttestService.shared
    private var attestationTask: Task<String, Error>?

    var isSupported: Bool { service.isSupported }

    /// Returns a key that the server has accepted, attesting a new one if needed.
    func attestedKeyID(
        requestChallenge: @escaping () async throws -> Challenge,
        register: @escaping (_ keyID: String, _ attestation: Data, _ challengeID: String) async throws -> Void
    ) async throws -> String {
        guard service.isSupported else { throw AppAttestError.unsupported }
        if let keyID = UserDefaults.standard.string(forKey: Self.keyIDDefaultsKey) {
            return keyID
        }
        if let attestationTask {
            return try await attestationTask.value
        }

        let task = Task { () throws -> String in
            let keyID = try await service.generateKey()
            let challenge = try await requestChallenge()
            guard let challengeData = Data(base64Encoded: challenge.challenge) else {
                throw URLError(.cannotParseResponse)
            }
            let clientDataHash = Data(SHA256.hash(data: challengeData))
            let attestation = try await service.attestKey(keyID, clientDataHash: clientDataHash)
            try await register(keyID, attestation, challenge.challengeId)
            UserDefaults.standard.set(keyID, forKey: Self.keyIDDefaultsKey)
            return keyID
        }
        attestationTask = task
        defer { attestationTask = nil }
        return try await task.value
    }

    func assertion(keyID: String, clientData: Data) async throws -> Data {
        let clientDataHash = Data(SHA256.hash(data: clientData))
        return try await service.generateAssertion(keyID, clientDataHash: clientDataHash)
    }

    /// Forget the key so that the next request attests a new one.
    func reset() {
        UserDefaults.standard.removeObject(forKey: Self.keyIDDefaultsKey)
    }
}
