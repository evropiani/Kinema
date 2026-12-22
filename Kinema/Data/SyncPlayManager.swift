import Foundation
import Observation

/**
 * Watching together: Jellyfin's SyncPlay. A watch party is a group on the
 * server; whoever is in it can play, pause, seek or pick the next episode,
 * and it happens for everyone at the same moment. People can be in Kinema,
 * the Jellyfin web app or Jellyfin's Android apps, signed in to the same
 * server.
 *
 * While the player plays the group's title, it asks this manager instead of
 * acting by itself, and this manager drives it when the server's commands
 * arrive: on the dot (the server's clock is measured), then nudged along
 * (a little faster or slower for a moment, or a jump) if it drifts.
 */
@MainActor
@Observable
final class SyncPlayManager {
    @ObservationIgnored private unowned let graph: AppGraph

    /** The watch party this phone is in. */
    private(set) var group: SyncPlayGroup?
    /** The watch parties on the server, to join. */
    private(set) var groups: [SyncPlayGroup] = []
    private(set) var loadingGroups = false
    /** Starting, joining or leaving. */
    private(set) var working = false
    /** What the group plays. */
    private(set) var queue: SyncPlayQueue?

    @ObservationIgnored private let socket = JellyfinSocket()
    @ObservationIgnored private var time = TimeSync()
    @ObservationIgnored private var clockTask: Task<Void, Never>?
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var lastCommand: SyncPlayCommand?
    /** Commands sent before this (server time) were meant for the group before this phone joined. */
    @ObservationIgnored private var joinedAt: Date?
    /** The group to be in: joined again when the connection comes back. */
    @ObservationIgnored private var wantedGroupId: String?
    @ObservationIgnored private var reconnectTask: Task<Void, Never>?
    @ObservationIgnored private var reconnectDelay: Double = 1
    /** The server waits for this player to say it's ready (after loading, seeking or buffering). */
    @ObservationIgnored private var readyPending = false
    @ObservationIgnored private var readyTask: Task<Void, Never>?
    @ObservationIgnored private var bufferTask: Task<Void, Never>?
    @ObservationIgnored private var reportedBuffering = false
    /** No drift corrections until then: playback is just starting, or a correction is under way. */
    @ObservationIgnored private var settleUntil = Date.distantPast
    @ObservationIgnored private var rateTask: Task<Void, Never>?
    /** Play this once the new group is made. */
    @ObservationIgnored private var startWith: (item: Item, startTicks: Int64)?
    /** The player is closing because the group stopped, not because it was closed here. */
    @ObservationIgnored private var closingForGroup = false

    init(graph: AppGraph) {
        self.graph = graph
        socket.onMessage = { [weak self] message in self?.handle(message) }
        socket.onOpen = { [weak self] in self?.socketOpened() }
        socket.onClose = { [weak self] in self?.socketClosed() }
    }

    private var client: JellyfinClient? { graph.auth.client }

    var isActive: Bool { group != nil }

    /** Whether the player is playing the group's title (and so takes its orders from the group). */
    var isFollowing: Bool {
        guard group != nil, let current = queue?.current, let item = graph.player.item else { return false }
        return JellyfinId.same(item.id, current.itemId)
    }

    var canCreate: Bool { graph.auth.user?.policy?.canCreateSyncPlayGroups ?? true }
    var canJoin: Bool { graph.auth.user?.policy?.canJoinSyncPlayGroups ?? true }

    // ------------------------------------------------------------ groups --

    func refreshGroups() async {
        guard let client else { return }
        loadingGroups = true
        defer { loadingGroups = false }
        do {
            groups = try await client.syncPlayGroups()
        } catch JellyfinError.forbidden {
            groups = []
        } catch {
            if groups.isEmpty { graph.messages.error("Couldn't load the watch parties: \(JellyfinError.from(error).localizedDescription)") }
        }
    }

    /** Start a watch party, and play [item] in it once it's made. */
    func create(startingWith item: Item? = nil, startTicks: Int64 = 0) async {
        guard let client, !working else { return }
        guard canCreate else {
            graph.messages.error("Your account isn't allowed to start watch parties. An admin can allow it under the user's SyncPlay access.")
            return
        }
        working = true
        defer { working = false }
        guard await connect() else { return }
        startWith = item.map { (item: $0, startTicks: startTicks) }
        let name = "\(graph.auth.active?.username ?? "Kinema")'s watch party"
        do {
            try await client.syncPlayCreate(name: name)
            await waitForGroup()
            // Not made after all: the next party joined doesn't start with it.
            if group == nil { startWith = nil }
        } catch {
            startWith = nil
            graph.messages.error(describe(error, doing: "start a watch party"))
        }
    }

    func join(_ groupId: String) async {
        guard let client, !working else { return }
        working = true
        defer { working = false }
        guard await connect() else { return }
        do {
            try await client.syncPlayJoin(groupId)
            await waitForGroup()
        } catch {
            graph.messages.error(describe(error, doing: "join the watch party"))
        }
    }

    /** Leave the watch party; the others go on without this phone. */
    func leave() async {
        guard group != nil else { return }
        let client = self.client
        ended(message: "You left the watch party")
        try? await client?.syncPlayLeave()
    }

    /** Stop playback for everyone (the party stays, with nothing playing). */
    func stopForEveryone() {
        send { try await $0.syncPlayStop() }
    }

    /** The group's answer comes over the socket; wait a little for it, so the sheet can show it. */
    private func waitForGroup() async {
        let deadline = Date().addingTimeInterval(6)
        while group == nil && Date() < deadline {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if group == nil { graph.messages.error("The server didn't answer. Try again in a moment.") }
    }

    private func describe(_ error: Error, doing what: String) -> String {
        switch JellyfinError.from(error) {
        case .forbidden: return "Your account isn't allowed to \(what). An admin can allow it under the user's SyncPlay access."
        case .notFound: return "This server doesn't have SyncPlay."
        case let other: return "Couldn't \(what): \(other.localizedDescription)"
        }
    }

    // ------------------------------------------------------- the socket --

    /** Open the socket (and measure the server's clock) before talking to the group. */
    private func connect() async -> Bool {
        guard let client else { return false }
        if !socket.isOpen {
            if !socket.isConnecting { socket.connect(client) }
            guard await socket.waitUntilOpen() else {
                graph.messages.error("Couldn't connect to your server for watching together. Check the connection, or whether a proxy in front of the server lets WebSockets through.")
                return false
            }
        }
        if time.best == nil, let measurement = try? await client.measureTime() { time.add(measurement) }
        return true
    }

    private func socketOpened() {
        reconnectDelay = 1
        reconnectTask?.cancel()
        reconnectTask = nil
        // Back after a dropped connection: the server may have let this phone go, so join again.
        if let wantedGroupId, let client {
            Task {
                try? await client.syncPlayJoin(wantedGroupId)
            }
        }
    }

    private func socketClosed() {
        guard wantedGroupId != nil else { return }
        scheduleReconnect()
    }

    private func scheduleReconnect() {
        guard reconnectTask == nil else { return }
        let delay = reconnectDelay
        reconnectDelay = min(30, reconnectDelay * 2)
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Whole.nanoseconds(delay))
            guard !Task.isCancelled, let self else { return }
            self.reconnectTask = nil
            guard self.wantedGroupId != nil, !self.socket.isOpen, let client = self.client else { return }
            self.socket.connect(client)
        }
    }

    /** The app came back to the front: reconnect at once if the connection dropped. */
    func appBecameActive() {
        guard wantedGroupId != nil, !socket.isOpen, !socket.isConnecting, let client else { return }
        reconnectTask?.cancel()
        reconnectTask = nil
        socket.connect(client)
    }

    /** Another account was chosen: the party was on the old server. */
    func accountChanged() {
        if group != nil || wantedGroupId != nil { ended(message: nil) }
        groups = []
    }

    // ---------------------------------------------------------- messages --

    private func handle(_ message: SocketMessage) {
        switch message {
        case .syncPlayCommand(let command): apply(command)
        case .syncPlayGroupUpdate(let update): apply(update)
        default: break
        }
    }

    private func apply(_ update: SyncPlayGroupUpdate) {
        switch update.kind {
        case .groupJoined(let info):
            let again = JellyfinId.same(group?.id, info.id) || JellyfinId.same(wantedGroupId, info.id)
            group = info
            wantedGroupId = info.id
            joinedAt = info.lastUpdatedAt
            lastCommand = nil
            startClock()
            if !again { graph.messages.show("You're in “\(info.name)”", .success) }
            if let start = startWith {
                startWith = nil
                play(start.item, startTicks: start.startTicks)
            }
        case .userJoined(let name):
            if !(group?.participants.contains(name) ?? true) { group?.participants.append(name) }
            if !name.isEmpty { graph.messages.show("\(name) joined the watch party") }
        case .userLeft(let name):
            if let index = group?.participants.firstIndex(of: name) { group?.participants.remove(at: index) }
            if !name.isEmpty { graph.messages.show("\(name) left the watch party") }
        case .groupLeft, .notInGroup:
            if group != nil { ended(message: "You're no longer in the watch party") }
        case .groupDoesNotExist:
            if group != nil || wantedGroupId != nil {
                ended(message: "That watch party has ended")
            } else {
                graph.messages.show("That watch party has ended")
            }
            Task { await refreshGroups() }
        case .libraryAccessDenied:
            graph.messages.error("Someone in the watch party can't see that title in their libraries, so it can't play for everyone.")
        case .state(let state, _):
            group?.state = state
        case .playQueue(let update):
            apply(update)
        case .other:
            break
        }
    }

    private func apply(_ update: SyncPlayQueue) {
        if let known = queue?.lastUpdate, let new = update.lastUpdate, new < known { return }
        let before = queue?.current
        queue = update
        guard let current = update.current else {
            // Nothing to play any more.
            if isPlayerOnGroupItem(before) { closePlayerForGroup() }
            return
        }
        switch update.reason {
        case "NewPlaylist", "SetCurrentItem", "NextItem", "PreviousItem":
            load(current, from: update)
        case "RemoveItems":
            if before?.playlistItemId != current.playlistItemId { load(current, from: update) }
        default:
            // Reordered, added to, repeat or shuffle: nothing changes on screen.
            break
        }
    }

    private func isPlayerOnGroupItem(_ entry: SyncPlayQueue.Entry?) -> Bool {
        guard let entry, let item = graph.player.item else { return false }
        return JellyfinId.same(item.id, entry.itemId)
    }

    /** Put the group's title in the player, at the group's place, paused; then say it's ready. */
    private func load(_ entry: SyncPlayQueue.Entry, from update: SyncPlayQueue) {
        scheduled?.cancel()
        rateTask?.cancel()
        lastCommand = nil
        readyPending = true
        let position = update.position(at: time.toServer(Date()))
        let player = graph.player
        if let item = player.item, JellyfinId.same(item.id, entry.itemId), player.phase == .ready || player.phase == .ended {
            // Already here: go to the place and say so.
            player.groupPause()
            player.groupSeek(to: position) { [weak self] in self?.reportReadyWhenSettled() }
            return
        }
        Task {
            guard let client else { return }
            let item: Item
            if let downloaded = graph.downloads.record(entry.itemId)?.item {
                item = (try? await client.item(entry.itemId)) ?? downloaded
            } else {
                do {
                    item = try await client.item(entry.itemId)
                } catch {
                    graph.messages.error("The watch party is playing something this account can't open.")
                    return
                }
            }
            guard queue?.current == entry else { return }
            // The player can't come up over the watch-together sheet.
            if graph.ui.watchTogether != nil {
                graph.ui.watchTogether = nil
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
            let now = queue.map { $0.position(at: time.toServer(Date())) } ?? position
            player.open(item, startTicks: Ticks.from(now), mediaSourceId: nil, following: true)
        }
    }

    /** The player has loaded the group's title (or loaded it again, for another audio track or quality). */
    func playerLoaded() {
        if readyPending {
            reportReadyWhenSettled()
        } else if let lastCommand {
            // Loaded again by itself: catch up with the group.
            schedule(lastCommand)
        } else {
            reportReadyWhenSettled()
        }
    }

    private func reportReadyWhenSettled() {
        readyPending = true
        readyTask?.cancel()
        readyTask = Task { [weak self] in
            let deadline = Date().addingTimeInterval(20)
            while !Task.isCancelled {
                guard let self else { return }
                if self.graph.player.groupSettled || Date() > deadline { break }
                try? await Task.sleep(nanoseconds: 200_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            await self.sendReady()
        }
    }

    private func report() -> SyncPlayReport? {
        guard let entry = queue?.current, isFollowing else { return nil }
        let player = graph.player
        return SyncPlayReport(
            when: time.toServer(Date()),
            positionTicks: Ticks.from(player.groupPosition),
            isPlaying: player.groupEnginePlaying,
            playlistItemId: entry.playlistItemId
        )
    }

    private func sendReady() async {
        readyPending = false
        guard group != nil, let client, let report = report() else { return }
        try? await client.syncPlayReady(report)
    }

    // ---------------------------------------------------------- commands --

    private func apply(_ command: SyncPlayCommand) {
        guard let group, JellyfinId.same(command.groupId, group.id) else { return }
        if let joinedAt, let emitted = command.emittedAt, emitted < joinedAt { return }
        guard isFollowing else {
            // Not loaded yet: the server repeats what matters once this player says it's ready.
            lastCommand = command
            return
        }
        if command.isRepeat(of: lastCommand) {
            // Sent again: only act if the player isn't doing it already.
            if time.toLocal(command.when) > Date() { return }
            let player = graph.player
            switch command.command {
            case .unpause where player.groupEnginePlaying: return
            case .pause where !player.groupEnginePlaying && abs(player.groupPosition - Ticks.seconds(command.positionTicks)) < 0.5: return
            default: break
            }
        }
        lastCommand = command
        schedule(command)
    }

    /** Carry out [command] at its time (or now, if that has passed). */
    private func schedule(_ command: SyncPlayCommand) {
        scheduled?.cancel()
        rateTask?.cancel()
        let player = graph.player
        player.groupRate(1)
        let delay = time.toLocal(command.when).timeIntervalSinceNow
        let seconds = Ticks.seconds(command.positionTicks)
        switch command.command {
        case .unpause:
            if delay > 0 {
                // Be at the place, then start on the dot.
                if abs(player.groupPosition - seconds) > SyncCorrection.seekThreshold { player.groupSeek(to: seconds) }
                settleUntil = Date().addingTimeInterval(delay + 1.5)
                scheduled = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: Whole.nanoseconds(delay))
                    guard !Task.isCancelled, let self else { return }
                    self.graph.player.groupPlay()
                }
            } else {
                // The group is already playing: join in where it is.
                let now = SyncCorrection.groupPosition(ticks: command.positionTicks, when: command.when, now: time.toServer(Date()))
                player.groupSeek(to: now + 0.15)
                player.groupPlay()
                settleUntil = Date().addingTimeInterval(1.5)
            }
        case .pause:
            run(after: delay) { player in
                player.groupPause()
                player.groupSeek(to: seconds)
            }
        case .seek:
            readyPending = true
            run(after: delay) { [weak self] player in
                player.groupPause()
                player.groupSeek(to: seconds) { self?.reportReadyWhenSettled() }
            }
        case .stop:
            run(after: delay) { [weak self] _ in self?.closePlayerForGroup() }
        }
    }

    private func run(after delay: Double, _ action: @escaping (PlayerModel) -> Void) {
        let player = graph.player
        guard delay > 0.02 else {
            action(player)
            return
        }
        scheduled = Task {
            try? await Task.sleep(nanoseconds: Whole.nanoseconds(delay))
            guard !Task.isCancelled else { return }
            action(player)
        }
    }

    private func closePlayerForGroup() {
        guard graph.player.item != nil else { return }
        closingForGroup = true
        graph.player.close()
        closingForGroup = false
    }

    // ------------------------------------------------------------ drift --

    /** Called by the player a few times a second: keep in step with the group. */
    func tick() {
        guard isFollowing, let command = lastCommand, command.command == .unpause, !readyPending, Date() >= settleUntil else { return }
        let player = graph.player
        guard player.groupEnginePlaying else { return }
        let expected = SyncCorrection.groupPosition(ticks: command.positionTicks, when: command.when, now: time.toServer(Date()))
        switch SyncCorrection.decide(behind: expected - player.groupPosition) {
        case .none:
            break
        case .speed(let rate, let seconds):
            player.groupRate(rate)
            settleUntil = Date().addingTimeInterval(seconds + 0.75)
            rateTask?.cancel()
            rateTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: Whole.nanoseconds(seconds))
                guard !Task.isCancelled, let self else { return }
                self.graph.player.groupRate(1)
            }
        case .seek:
            player.groupSeek(to: expected + 0.15)
            settleUntil = Date().addingTimeInterval(2)
        }
    }

    /** The player started or stopped waiting for data. Long waits pause the others until it catches up. */
    func bufferingChanged(_ buffering: Bool) {
        guard isFollowing, !readyPending else { return }
        if buffering {
            guard lastCommand?.command == .unpause, Date() >= settleUntil, bufferTask == nil else { return }
            bufferTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 1_200_000_000)
                guard !Task.isCancelled, let self else { return }
                self.bufferTask = nil
                guard self.graph.player.isBuffering, let client = self.client, let report = self.report() else { return }
                self.reportedBuffering = true
                try? await client.syncPlayBuffering(report)
            }
        } else {
            bufferTask?.cancel()
            bufferTask = nil
            if reportedBuffering {
                reportedBuffering = false
                reportReadyWhenSettled()
            }
        }
    }

    // ------------------------------------------------------- the clock --

    private func startClock() {
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            var count = 0
            while !Task.isCancelled {
                guard let self, let client = self.client else { return }
                if let measurement = try? await client.measureTime() {
                    self.time.add(measurement)
                    try? await client.syncPlayPing(milliseconds: Whole.int64((self.time.ping * 1000).rounded()))
                }
                count += 1
                // Quickly at first, then now and then.
                let wait: Double = count < 4 ? 1 : 30
                try? await Task.sleep(nanoseconds: Whole.nanoseconds(wait))
            }
        }
    }

    // ------------------------------------------ asking the group to act --

    private func send(_ request: @escaping (JellyfinClient) async throws -> Void) {
        guard let client else { return }
        Task {
            do {
                try await request(client)
            } catch {
                let failure = JellyfinError.from(error)
                if failure == .forbidden {
                    graph.messages.error("Your account isn't allowed to control the watch party.")
                } else if failure != .cancelled {
                    graph.messages.error("The watch party didn't answer: \(failure.localizedDescription)")
                }
            }
        }
    }

    /**
     * Play [item] for everyone. An episode brings the rest of its show along,
     * so the next one follows for everyone too.
     */
    func play(_ item: Item, startTicks: Int64) {
        guard group != nil, let client else { return }
        Task {
            var ids = [item.id]
            var position = 0
            if item.kind == .episode, let seriesId = item.seriesId,
               let episodes = try? await client.episodes(seriesId: seriesId) {
                let playable = episodes.filter { $0.locationType != "Virtual" }.map(\.id)
                if let index = playable.firstIndex(of: item.id) {
                    ids = playable
                    position = index
                }
            }
            let queue = ids
            let index = position
            send { try await $0.syncPlaySetQueue(queue, position: index, startTicks: startTicks) }
        }
    }

    func requestUnpause() { send { try await $0.syncPlayUnpause() } }

    func requestPause() { send { try await $0.syncPlayPause() } }

    func requestSeek(_ seconds: Double) {
        let ticks = Ticks.from(max(0, seconds))
        send { try await $0.syncPlaySeek(ticks: ticks) }
    }

    /** The next item in the group's queue, else [fallback] (the next episode) as a new queue. */
    func requestNext(fallback: Item?) {
        if let current = queue?.current, queue?.next != nil {
            let id = current.playlistItemId
            send { try await $0.syncPlayNext(after: id) }
        } else if let fallback {
            play(fallback, startTicks: graph.library.resumeTicks(fallback))
        }
    }

    func requestPrevious(fallback: Item?) {
        if let current = queue?.current, queue?.previous != nil {
            let id = current.playlistItemId
            send { try await $0.syncPlayPrevious(before: id) }
        } else if let fallback {
            play(fallback, startTicks: graph.library.resumeTicks(fallback))
        }
    }

    /** An episode picked from the player's list. */
    func requestEpisode(_ episode: Item) {
        if let entry = queue?.playlist.first(where: { JellyfinId.same($0.itemId, episode.id) }) {
            let id = entry.playlistItemId
            send { try await $0.syncPlaySetItem(id) }
        } else {
            play(episode, startTicks: graph.library.resumeTicks(episode))
        }
    }

    /** The title ended: on to the next one, if there is one (every member asks; the server moves once). */
    func reachedEnd() {
        guard let current = queue?.current, queue?.next != nil else { return }
        let id = current.playlistItemId
        send { try await $0.syncPlayNext(after: id) }
    }

    /** The player was closed here: leave the party (unless the party closed it). */
    func playerClosed() {
        guard !closingForGroup, group != nil, isFollowing else { return }
        Task { await leave() }
    }

    // ------------------------------------------------------------- end --

    private func ended(message: String?) {
        let wasFollowing = isFollowing
        startWith = nil
        group = nil
        queue = nil
        lastCommand = nil
        joinedAt = nil
        wantedGroupId = nil
        readyPending = false
        reportedBuffering = false
        settleUntil = .distantPast
        for task in [clockTask, scheduled, readyTask, bufferTask, rateTask, reconnectTask] { task?.cancel() }
        clockTask = nil
        scheduled = nil
        readyTask = nil
        bufferTask = nil
        rateTask = nil
        reconnectTask = nil
        time.reset()
        socket.close()
        if wasFollowing { graph.player.groupRate(1) }
        if let message { graph.messages.show(message) }
    }
}
