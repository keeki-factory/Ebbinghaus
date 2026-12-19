//
//  EbbinghausApp.swift
//  Ebbinghaus
//
//  Created by keeki-fami on 2026/07/08.
//

import SwiftUI

@main
struct EbbinghausApp: App {
    
    @UIApplicationDelegateAdaptor(MyAppleDelegate.self) var appleDelegate: MyAppleDelegate
    @State var isOnboarding = false
    @State private var pendingAuthURL: URL?
    
    var body: some Scene {
        WindowGroup {
            Group {
                if !isOnboarding {
                    OnboardingView()
                        .task {
                            do {
                                try await Task.sleep(nanoseconds: 750000000)
                            } catch {
                                print("error: \(error)")
                            }
                            isOnboarding = true
                        }
                } else {
                    AuthenticatedRootView(pendingAuthURL: $pendingAuthURL)
                }
            }
            .onOpenURL { pendingAuthURL = $0 }
        }
    }
}

struct OnboardingView: View {
    let opacityList = [0.25, 0.50, 0.75, 1]
    @State private var isAppeared = false
    var body: some View {
        ZStack {
            Rectangle()
                .fill(.blue.opacity(0.1))
            .ignoresSafeArea()
            Image("Ebbinghaus_logo")
                .opacity(isAppeared ? 1 : 0)
        }
        .onAppear() {
            isAppeared = true
        }
    }
}

#if DEBUG
#Preview {
    OnboardingView()
}
#endif

class MyAppleDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(_ application: UIApplication, willFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil) -> Bool {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, error in
            if let error = error {
                print("failed: \(error.localizedDescription)")
            }
            guard granted else { return }
            // Review reminders are sent by the server (supabase/functions/push-review).
            DispatchQueue.main.async {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        PushTokenStore.shared.update(deviceToken: deviceToken)
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        print("Remote notification registration failed: \(error.localizedDescription)")
    }

    /// Show reminders while the app is open as well.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }
}
