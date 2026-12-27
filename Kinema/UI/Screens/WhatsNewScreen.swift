import SwiftUI

struct WhatsNewItem: Identifiable {
    let icon: String
    let title: String
    let text: String
    var id: String { title }
}

/**
 * What each version brings, shown once on the first start after updating to
 * it. Add an entry with every update; a version without one shows its
 * release notes instead.
 */
enum WhatsNew {
    static let notes: [String: [WhatsNewItem]] = [
        "1.9.0": [
            WhatsNewItem(
                icon: "play.circle.fill",
                title: "Kinema opens with its K",
                text: "On a fresh start the K turns into the play button, and Kinema opens. A tap skips it, and with Reduce Motion it isn't there."
            ),
            WhatsNewItem(
                icon: "checklist",
                title: "Signing in, one step at a time",
                text: "Server, name, password, in one card that grows. What's done stays above with a tick, and a tap changes it."
            ),
            WhatsNewItem(
                icon: "key.fill",
                title: "A code instead of a password",
                text: "Quick Connect is part of the card now. Type the code on a device that's signed in, and the new one is signed in too. It has to be turned on at your server."
            ),
            WhatsNewItem(
                icon: "hand.wave.fill",
                title: "Welcome",
                text: "After signing in, Kinema greets you with posters from your library."
            ),
        ],
        "1.8.2": [
            WhatsNewItem(
                icon: "lock.iphone",
                title: "Tap the video, Kinema opens",
                text: "Tapping what's playing on the Lock Screen, in the Dynamic Island or in Control Center opens Kinema now."
            ),
            WhatsNewItem(
                icon: "play.rectangle.fill",
                title: "Back in the player",
                text: "A video that started floating when you left goes back into the player when you return. To let it float on, use the Picture in Picture button, or turn this off in Settings → Playback → Open on the player."
            ),
        ],
        "1.8.1": [
            WhatsNewItem(
                icon: "bookmark.fill",
                title: "Your place is safe",
                text: "Closing a video before it had loaded could set its resume point back to the start. That's fixed."
            ),
            WhatsNewItem(
                icon: "arrow.down.circle.fill",
                title: "Downloads you can rely on",
                text: "Kinema checks that all of a download is there and goes on with it if not. Each account has its own downloads, also with two accounts on one server."
            ),
            WhatsNewItem(
                icon: "lock.fill",
                title: "Signing out signs out of everything",
                text: "The sign-in ends on the server, running downloads stop, and the account's Seerr sign-in goes too. Kinema also asks before it sends a password without encryption outside your home network."
            ),
            WhatsNewItem(
                icon: "eye.slash.fill",
                title: "Hide spoilers everywhere",
                text: "It now covers the pictures on Home, on an episode's page, in Downloads, in Up Next and in the player, too."
            ),
            WhatsNewItem(
                icon: "wrench.and.screwdriver.fill",
                title: "Many smaller fixes",
                text: "Screenshots and GIFs work for every video, the X on Up Next counts, and pages say when the server can't be reached, with a button to try again."
            ),
        ],
        "1.8.0": [
            WhatsNewItem(
                icon: "checkmark.circle.fill",
                title: "See what you've watched",
                text: "Downloads show a tick once you've watched them, and how much is left of the ones you started. Swipe one to the right to mark it as watched, also without a connection."
            ),
            WhatsNewItem(
                icon: "folder.fill",
                title: "Seasons in folders",
                text: "A show in Downloads opens to its seasons, and a season to its episodes."
            ),
            WhatsNewItem(
                icon: "checklist",
                title: "Delete many at once",
                text: "Tap Select and pick films, shows, seasons or episodes, then delete them together or mark them as watched. Delete Watched, at the bottom of Downloads and under Filter, clears everything you've seen."
            ),
            WhatsNewItem(
                icon: "arrow.up.arrow.down",
                title: "Sort and filter",
                text: "Order your downloads by newest, name or size, and show only what's unwatched or watched."
            ),
            WhatsNewItem(
                icon: "arrow.triangle.2.circlepath",
                title: "Always in step",
                text: "What you watch or start without a connection reaches your server as soon as it can be reached, even if you've deleted the download by then. What you watch on other devices shows up in Downloads, too."
            ),
        ],
        "1.7.0": [
            WhatsNewItem(
                icon: "person.2.fill",
                title: "Watch together",
                text: "Start a watch party with the round button beside your account on Home, from a title's ••• menu, or from the player. Play, pause, skipping and the next episode happen for everyone at once. Others join from Kinema, the Jellyfin web app or Jellyfin's Android apps, with their own account on your server."
            ),
            WhatsNewItem(
                icon: "plus.circle.fill",
                title: "Request what's missing",
                text: "Connect Jellyseerr or Seerr in Settings → Requests, with your Jellyfin account. What your server doesn't have then shows up under your search results: tap a film to request it, or choose a show's seasons."
            ),
            WhatsNewItem(
                icon: "checklist",
                title: "Your requests",
                text: "Settings → Requests shows where each request stands, and you can withdraw one that's still waiting. A show's ••• menu requests its missing seasons."
            ),
            WhatsNewItem(
                icon: "sparkles",
                title: "What's new",
                text: "This page, once after every update. Settings → About → What's new opens it again."
            ),
        ],
    ]

    static func items(for version: String) -> [WhatsNewItem] { notes[version] ?? [] }

    /**
     * Everything since [seen], newest first: this version's page, then each
     * release in between from its release notes. With [seen] unknown, this
     * version only.
     */
    static func pages(since seen: String?) -> [WhatsNewPage] {
        var out: [WhatsNewPage] = []
        let current = items(for: appVersion)
        if !current.isEmpty {
            out.append(WhatsNewPage(version: appVersion, items: current, notes: nil))
        } else if let entry = RELEASE_LOG.first(where: { $0.version == appVersion }) {
            out.append(WhatsNewPage(version: appVersion, items: [], notes: entry.notes))
        }
        guard let seen else { return out }
        for entry in RELEASE_LOG where entry.version != appVersion
            && Versions.isNewer(entry.version, than: seen)
            && !Versions.isNewer(entry.version, than: appVersion) {
            out.append(WhatsNewPage(version: entry.version, items: [], notes: entry.notes))
        }
        return out
    }
}

/** One version on the What's new page. */
struct WhatsNewPage: Identifiable {
    let version: String
    /** The rows with icons, for a version that has them. */
    let items: [WhatsNewItem]
    /** Otherwise its release notes. */
    let notes: String?
    var id: String { version }
}

/**
 * The page itself: this version's changes, then those of every release since
 * the one you last saw, and one button.
 */
struct WhatsNewScreen: View {
    @Environment(\.kinema) private var theme
    let onDone: () -> Void

    var body: some View {
        let c = theme.colors
        let pages = WhatsNew.pages(since: AppGraph.shared.ui.whatsNewSeen)
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("What's new in Kinema")
                        .font(.largeTitle.bold())
                        .foregroundStyle(c.ink)
                    Text(pages.count > 1 ? "Version \(appVersion), and everything since \(pages.last?.version ?? appVersion)" : "Version \(appVersion)")
                        .font(KFont.bodyMedium)
                        .foregroundStyle(c.ink3)
                }
                .padding(.top, 32)
                ForEach(Array(pages.enumerated()), id: \.element.id) { index, page in
                    if index > 0 {
                        VStack(alignment: .leading, spacing: 2) {
                            if index == 1 {
                                Text("Also new since you last updated")
                                    .font(KFont.bodySmall.weight(.semibold))
                                    .foregroundStyle(c.accent)
                            }
                            Text("Kinema \(page.version)")
                                .font(.title2.bold())
                                .foregroundStyle(c.ink)
                        }
                        .padding(.top, 8)
                    }
                    ForEach(page.items) { item in
                        HStack(alignment: .top, spacing: 16) {
                            Image(systemName: item.icon)
                                .font(.title2)
                                .foregroundStyle(c.accent)
                                .frame(width: 36)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.title)
                                    .font(.headline)
                                    .foregroundStyle(c.ink)
                                Text(item.text)
                                    .font(.subheadline)
                                    .foregroundStyle(c.ink2)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if let notes = page.notes {
                        ReleaseNotesView(markdown: notes)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .frame(maxWidth: 560, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            WideButton(title: "Continue", icon: "checkmark", prominent: true, action: onDone)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .background(c.background)
        }
        .background(c.background)
    }
}
