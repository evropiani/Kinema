import SwiftUI
import UIKit

/**
 * The root of the interface: the theme, then the welcome without an
 * account, or the tabs (with the player over them).
 */
struct RootView: View {
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        let settings = AppGraph.shared.settings.settings
        let dark: Bool = {
            switch settings.theme {
            case .dark: return true
            case .light: return false
            case .system: return systemScheme == .dark
            }
        }()
        // Kultr's orange, everywhere.
        let theme = KinemaTheme(
            colors: .make(dark: dark, night: settings.nightMode),
            radii: .of(settings.corners),
            settings: settings
        )
        let ui = AppGraph.shared.ui
        AppContent()
            .announcements(app: "Kinema", style: AnnouncementStyle(
                card: theme.colors.elevated, ink: theme.colors.ink, ink2: theme.colors.ink2,
                accent: theme.colors.accent, onAccent: theme.colors.onAccent, radius: theme.radii.lg
            ))
            .overlay {
                if let name = ui.greeting {
                    Greeting(name: name) { withAnimation(.easeInOut(duration: 0.35)) { ui.greeting = nil } }
                        .ignoresSafeArea(.keyboard)
                        .transition(.opacity)
                }
            }
            .overlay {
                if ui.opening { Opening { ui.opening = false } }
            }
            .environment(\.kinema, theme)
            .preferredColorScheme(settings.theme == .system ? nil : (dark ? .dark : .light))
            .tint(theme.colors.accent)
    }
}

private struct AppContent: View {
    @Environment(\.kinema) private var theme

    var body: some View {
        let graph = AppGraph.shared
        let auth = graph.auth
        let ui = graph.ui
        Group {
            if !ui.welcomed || auth.profiles.isEmpty {
                WelcomeFlow { ui.finishWelcome() }
            } else if auth.client == nil, let profile = auth.active {
                // The token stopped working: sign in to the same server again.
                SignInAgainScreen(profile: profile)
            } else {
                ZStack {
                    MainUI()
                    if let request = ui.login {
                        LoginScreen(title: "Add an account", prefillUrl: request.url, prefillUser: request.user, onCancel: { ui.login = nil }, onDone: { ui.login = nil })
                            .transition(.move(edge: .bottom))
                            .zIndex(10)
                    }
                }
                .animation(theme.ease, value: ui.login != nil)
            }
        }
    }
}
