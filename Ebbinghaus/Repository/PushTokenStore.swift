//
//  PushTokenStore.swift
//  Ebbinghaus
//
//  Keeps the APNs device token and registers it with the server
//  (`device_tokens`, used by supabase/functions/push-review).
//  https://developer.apple.com/documentation/usernotifications/registering-your-app-with-apns
//

import Foundation

final class PushTokenStore {
    static let shared = PushTokenStore()

    private static let tokenKey = "apnsDeviceToken"
    private static let registeredKey = "apnsRegisteredTokenForUser"
    private let repository = SupaProblemRepository()

    /// Debug builds from Xcode use the APNs sandbox; TestFlight / App Store use production.
    private var environment: String {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }

    private init() {}

    func update(deviceToken: Data) {
        let token = deviceToken.map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(token, forKey: Self.tokenKey)
        Task { await syncIfNeeded() }
    }

    /// Sends the token once per (token, user). Safe to call repeatedly.
    func syncIfNeeded() async {
        guard
            let token = UserDefaults.standard.string(forKey: Self.tokenKey),
            let userID = try? repository.authenticatedUserID()
        else { return }
        let marker = "\(userID.uuidString):\(token)"
        guard UserDefaults.standard.string(forKey: Self.registeredKey) != marker else { return }

        do {
            try await repository.registerDeviceToken(token, environment: environment)
            UserDefaults.standard.set(marker, forKey: Self.registeredKey)
        } catch {
            print("Device token registration failed: \(error.localizedDescription)")
        }
    }

    /// Call before signing out so that the device stops receiving this user's reminders.
    func unregister() async {
        guard let token = UserDefaults.standard.string(forKey: Self.tokenKey) else { return }
        do {
            try await repository.unregisterDeviceToken(token)
        } catch {
            print("Device token removal failed: \(error.localizedDescription)")
        }
        UserDefaults.standard.removeObject(forKey: Self.registeredKey)
    }
}
