import SwiftUI

/** The first start: what Kinema is, then connecting to a server. */
struct WelcomeFlow: View {
    @Environment(\.kinema) private var theme
    let onDone: () -> Void
    @State private var connecting = WelcomeFlow.startConnecting

    #if DEBUG
    private static var startConnecting: Bool { ScreenshotDriver.signIn != nil }
    #else
    private static let startConnecting = false
    #endif

    var body: some View {
        ZStack {
            PlainBackdrop()
            if connecting {
                LoginScreen(cancelTitle: "Back", onCancel: AppGraph.shared.auth.profiles.isEmpty ? { withAnimation(theme.ease) { connecting = false } } : onDone, onDone: onDone)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else {
                intro.transition(.opacity)
            }
        }
        .animation(theme.ease, value: connecting)
    }

    private var intro: some View {
        let c = theme.colors
        return VStack(spacing: 0) {
            Spacer()
            Image("KinemaLogo")
                .resizable()
                .scaledToFit()
                .frame(width: 112, height: 112)
                .shadow(color: .black.opacity(0.4), radius: 24, y: 10)
            Text("Kinema")
                .font(.system(size: 44, weight: .bold))
                .foregroundStyle(c.ink)
                .padding(.top, 22)
            Text("Your Jellyfin films and shows,\nbeautifully played.")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(c.ink2)
                .multilineTextAlignment(.center)
                .padding(.top, 8)
            VStack(alignment: .leading, spacing: 14) {
                feature("play.rectangle.on.rectangle", "Plays everything your server has", "MP4 straight from the file; MKV, HEVC, DTS and picture subtitles repackaged or converted by the server as you watch.")
                feature("hand.draw", "A player made for watching", "Swipe for brightness and volume, double-tap to skip, hold for 2×, Skip Intro, chapters and Up Next.")
                feature("captions.bubble", "Subtitles your way", "Size, colour, outline and position, two languages at once, and a search for missing ones.")
                feature("arrow.down.circle", "Take it with you", "Download films and episodes and watch offline; your progress goes back to the server later.")
            }
            .padding(.top, 34)
            .padding(.horizontal, 28)
            Spacer()
            WideButton(title: "Connect to a server", icon: "server.rack", prominent: true) {
                withAnimation(theme.ease) { connecting = true }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 12)
            Text("Free and open source. Your password goes only to your server.")
                .font(KFont.bodySmall)
                .foregroundStyle(c.ink3)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
        }
        .frame(maxWidth: 560)
    }

    private func feature(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(theme.colors.accent)
                .frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(KFont.titleSmall).foregroundStyle(theme.colors.ink)
                Text(text).font(KFont.bodySmall).foregroundStyle(theme.colors.ink2).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/** The account's token stopped working (revoked on the server): sign in again, or use another account. */
struct SignInAgainScreen: View {
    @Environment(\.kinema) private var theme
    let profile: ServerProfile

    var body: some View {
        let auth = AppGraph.shared.auth
        LoginScreen(
            title: "Sign in again",
            prefillUrl: profile.serverUrl,
            prefillUser: profile.username,
            onCancel: auth.profiles.count > 1 ? {
                if let other = auth.profiles.first(where: { $0.id != profile.id }) { auth.switchTo(other.id) }
            } : nil
        )
    }
}
