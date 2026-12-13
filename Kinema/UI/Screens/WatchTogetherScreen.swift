import SwiftUI

/**
 * Watching together (Jellyfin's SyncPlay): the watch parties on the server
 * to join, a new one to start, or the one you're in, with who's there.
 * The same content shows as a sheet over the app and as a panel in the player.
 */
struct WatchTogetherContent: View {
    @Environment(\.kinema) private var theme
    /** A title to start the party with, or to play in it. */
    var item: Item?
    /** Where to start [item]: in the player, where it is now; elsewhere, where it was left. */
    var startTicks: Int64?
    /** In the player: white on dark, whatever the theme. */
    var inPlayer = false
    var onDone: (() -> Void)?

    private var ink: Color { inPlayer ? .white : theme.colors.ink }
    private var ink2: Color { inPlayer ? .white.opacity(0.75) : theme.colors.ink2 }
    private var ink3: Color { inPlayer ? .white.opacity(0.55) : theme.colors.ink3 }
    private var card: Color { inPlayer ? .white.opacity(0.08) : theme.colors.glass }

    var body: some View {
        let sync = AppGraph.shared.syncPlay
        VStack(alignment: .leading, spacing: 16) {
            if let group = sync.group {
                inParty(group)
            } else {
                choosing
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(theme.ease, value: sync.group?.id)
    }

    // ----------------------------------------------------------- choosing --

    @ViewBuilder
    private var choosing: some View {
        let graph = AppGraph.shared
        let sync = graph.syncPlay
        let server = graph.auth.active?.serverName ?? "your server"
        Text("Watch in step with others on \(server): anyone in the party can play, pause or skip for everyone. They join from Kinema, the Jellyfin web app or Jellyfin's Android apps, with their own account on your server.")
            .font(KFont.bodyMedium)
            .foregroundStyle(ink2)
            .fixedSize(horizontal: false, vertical: true)

        if sync.canCreate {
            WideButton(
                title: item.map { "Start a watch party with “\($0.name)”" } ?? "Start a watch party",
                icon: "person.2.fill",
                prominent: true,
                enabled: !sync.working
            ) {
                let start = item
                let ticks = startTicks ?? start.map { graph.library.resumeTicks($0) } ?? 0
                Task {
                    await sync.create(startingWith: start, startTicks: ticks)
                    if sync.group != nil, start != nil { onDone?() }
                }
            }
        }

        HStack {
            Text("Watch parties now")
                .font(KFont.titleSmall)
                .foregroundStyle(ink)
            Spacer()
            if sync.loadingGroups || sync.working {
                ProgressView().controlSize(.small).tint(ink3)
            }
        }
        .padding(.top, 4)

        if sync.groups.isEmpty {
            Text(sync.canJoin
                 ? "No one has started one. Start one here, or in the Jellyfin web app under SyncPlay, and it shows up here."
                 : "Your account isn't allowed to join watch parties. An admin can allow it under the user's SyncPlay access.")
                .font(KFont.bodySmall)
                .foregroundStyle(ink3)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            VStack(spacing: 8) {
                ForEach(sync.groups) { group in
                    groupRow(group)
                }
            }
        }
    }

    private func groupRow(_ group: SyncPlayGroup) -> some View {
        let sync = AppGraph.shared.syncPlay
        let shape = RoundedRectangle(cornerRadius: theme.radii.md, style: .continuous)
        return HStack(spacing: 12) {
            Image(systemName: "person.2.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(theme.colors.accent)
                .frame(width: 40, height: 40)
                .background(Circle().fill(theme.colors.accent.opacity(0.15)))
            VStack(alignment: .leading, spacing: 2) {
                Text(group.name)
                    .font(KFont.titleSmall)
                    .foregroundStyle(ink)
                    .lineLimit(1)
                Text([group.participants.isEmpty ? nil : group.participants.joined(separator: ", "), group.state.label].compactMap { $0 }.joined(separator: " · "))
                    .font(KFont.bodySmall)
                    .foregroundStyle(ink3)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            if sync.canJoin {
                Button {
                    Haptics.tap()
                    Task { await sync.join(group.id) }
                } label: {
                    Text("Join")
                        .font(KFont.labelLarge)
                        .foregroundStyle(theme.colors.onAccent)
                        .padding(.horizontal, 16)
                        .frame(height: 34)
                        .background(Capsule().fill(theme.colors.accent))
                }
                .buttonStyle(PressScaleStyle())
                .disabled(sync.working)
                .accessibilityLabel("Join \(group.name)")
            }
        }
        .padding(12)
        .background(shape.fill(card))
    }

    // ----------------------------------------------------------- in party --

    @ViewBuilder
    private func inParty(_ group: SyncPlayGroup) -> some View {
        let graph = AppGraph.shared
        let sync = graph.syncPlay
        let playing = sync.queue?.current
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Circle().fill(group.state == .playing ? theme.colors.success : theme.colors.accent).frame(width: 8, height: 8)
                Text(group.state.label)
                    .font(KFont.labelMedium)
                    .foregroundStyle(ink2)
            }
            Text(group.name)
                .font(KFont.titleLarge)
                .foregroundStyle(ink)
                .lineLimit(2)
        }

        VStack(alignment: .leading, spacing: 8) {
            Text(group.participants.count == 1 ? "Just you so far" : "\(group.participants.count) watching")
                .font(KFont.titleSmall)
                .foregroundStyle(ink)
            FlowChips(names: group.participants, ink: ink, fill: card)
        }

        if let item, item.isPlayable, !(playing.map { JellyfinId.same($0.itemId, item.id) } ?? false) {
            WideButton(title: "Play “\(item.name)” for everyone", icon: "play.fill", prominent: true) {
                sync.play(graph.library.current(item), startTicks: graph.library.resumeTicks(item))
                onDone?()
            }
        }
        if playing == nil {
            Text("Press Play on any film or episode, and it plays for everyone in the party.")
                .font(KFont.bodySmall)
                .foregroundStyle(ink3)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text("Play, pause, skip and the next episode work for everyone. Speed stays at 1×. Closing the player leaves the party.")
                .font(KFont.bodySmall)
                .foregroundStyle(ink3)
                .fixedSize(horizontal: false, vertical: true)
        }

        VStack(spacing: 10) {
            if playing != nil {
                WideButton(title: "Stop for everyone", icon: "stop.fill", prominent: false) {
                    sync.stopForEveryone()
                }
            }
            Button {
                Haptics.tap()
                Task { await sync.leave() }
                onDone?()
            } label: {
                Label("Leave the watch party", systemImage: "rectangle.portrait.and.arrow.right")
                    .font(.headline)
                    .foregroundStyle(theme.colors.danger)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressScaleStyle())
        }
        .padding(.top, 4)
    }
}

/** Names as small capsules, wrapping onto more lines. */
private struct FlowChips: View {
    let names: [String]
    let ink: Color
    let fill: Color

    var body: some View {
        ChipLayout(spacing: 6) {
            ForEach(Array(names.enumerated()), id: \.offset) { _, name in
                HStack(spacing: 6) {
                    Text(Format.initials(name))
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 22, height: 22)
                        .background(Circle().fill(ink.opacity(0.12)))
                    Text(name)
                        .font(KFont.labelMedium)
                        .lineLimit(1)
                }
                .foregroundStyle(ink)
                .padding(.leading, 4)
                .padding(.trailing, 10)
                .frame(height: 30)
                .background(Capsule().fill(fill))
            }
        }
    }
}

/** Lays its children out in rows, wrapping when a row is full. */
private struct ChipLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: min(widest, width), height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/** The watch-together sheet over the app. */
struct WatchTogetherSheet: View {
    @Environment(\.kinema) private var theme
    let request: WatchTogetherRequest

    var body: some View {
        let graph = AppGraph.shared
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text("Watch Together")
                        .font(KFont.titleLarge)
                        .foregroundStyle(theme.colors.ink)
                    Spacer()
                    Button { graph.ui.watchTogether = nil } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(theme.colors.ink2)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(theme.colors.glass))
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel("Close")
                }
                WatchTogetherContent(item: request.item) { graph.ui.watchTogether = nil }
            }
            .padding(20)
        }
        .task { await keepListFresh() }
    }

    private func keepListFresh() async {
        let sync = AppGraph.shared.syncPlay
        while !Task.isCancelled {
            if sync.group == nil { await sync.refreshGroups() }
            try? await Task.sleep(nanoseconds: 5_000_000_000)
        }
    }
}

/** In the player: the same, as a panel. */
struct WatchTogetherPanel: View {
    var body: some View {
        let player = AppGraph.shared.player
        WatchTogetherContent(item: player.inGroup ? nil : player.item, startTicks: Ticks.from(player.clock.position), inPlayer: true) { player.panel = nil }
            .padding(.horizontal, 8)
            .task {
                let sync = AppGraph.shared.syncPlay
                while !Task.isCancelled {
                    if sync.group == nil { await sync.refreshGroups() }
                    try? await Task.sleep(nanoseconds: 5_000_000_000)
                }
            }
    }
}

/** The round button beside the account on Home. */
struct WatchTogetherButton: View {
    @Environment(\.kinema) private var theme

    var body: some View {
        let sync = AppGraph.shared.syncPlay
        Button {
            Haptics.tap()
            AppGraph.shared.actions.watchTogether()
        } label: {
            Image(systemName: sync.isActive ? "person.2.fill" : "person.2")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(sync.isActive ? theme.colors.accent : theme.colors.ink)
                .frame(width: 40, height: 40)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .kinemaGlass(Circle(), interactive: true)
        .accessibilityLabel("Watch together")
    }
}

/**
 * While in a watch party (and the player is closed), a piece of glass over
 * the tab bar: which party, and how many. Tap it for the party.
 */
struct WatchPartyIndicator: View {
    @Environment(\.kinema) private var theme

    var body: some View {
        let graph = AppGraph.shared
        if let group = graph.syncPlay.group, !graph.ui.playerOpen {
            Button { graph.actions.watchTogether() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "person.2.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.colors.accent)
                    Text("\(group.name) · \(group.participants.count) watching")
                        .font(KFont.labelLarge)
                        .foregroundStyle(theme.colors.ink)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .bold)).foregroundStyle(theme.colors.ink3)
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .kinemaGlass(Capsule(), interactive: true)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
}
