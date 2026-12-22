import SwiftUI

/**
 * One download: its picture, name, how far it was watched, and its size and
 * state. Tap to play, swipe to delete or to mark as watched; with
 * [selection], a tap picks it.
 */
struct DownloadRow: View {
    @Environment(\.kinema) private var theme
    let record: DownloadRecord
    /** On its season's page, where the show's name would only repeat. */
    var inSeason = false
    var selection: Binding<DownloadSelection>?
    var onSelect: (([String]) -> Void)?

    /** "Original" for the file as it is, "Original, repackaged" for the server's copy of it. */
    private var qualityText: String {
        guard record.quality == .original else { return record.quality.label }
        return record.kind == .hls ? "Original, repackaged" : "Original"
    }

    /** The one language of a copy the server made. */
    private var audioText: String? {
        guard record.kind == .hls, let index = record.audioIndex,
              let stream = record.item.mediaSources?.first(where: { $0.id == record.mediaSourceId })?.audioStreams.first(where: { $0.index == index }) ?? record.item.primarySource?.audioStreams.first(where: { $0.index == index }),
              let name = Format.languageName(stream.language)
        else { return nil }
        return name
    }

    var body: some View {
        let graph = AppGraph.shared
        let downloads = graph.downloads
        let item = record.item
        let c = theme.colors
        let episode = item.kind == .episode
        let watched = downloads.isWatched(record)
        let started = downloads.startedTicks(record)
        Button {
            if let selection {
                Haptics.select()
                selection.wrappedValue.toggle([record.id])
            } else if record.isDone {
                graph.player.openOffline(record, startTicks: started)
            }
        } label: {
            HStack(spacing: 12) {
                if let selection { SelectionCircle(mark: selection.wrappedValue.mark([record.id])) }
                ArtworkImage(image: episode ? item.landscapeImage : item.posterImage, width: 300, label: item.name, localURL: downloads.imageURL(episode ? record.backdropFile : record.posterFile))
                    .frame(width: episode ? 112 : 52, height: episode ? 63 : 78)
                    .hidesSpoilers(of: item, image: episode ? item.landscapeImage : item.posterImage, watched: watched)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        WatchedBadge(played: watched).scaleEffect(0.8, anchor: .topTrailing).padding(3)
                    }
                    .overlay(alignment: .bottom) {
                        if started > 0, item.runtime > 0 {
                            WatchProgress(value: Ticks.seconds(started) / item.runtime, height: 3).padding(4)
                        }
                    }
                VStack(alignment: .leading, spacing: 3) {
                    if episode, let above = inSeason ? item.episodeLabel : [item.seriesName, item.episodeLabel].compactMap({ $0 }).joined(separator: " · ") {
                        Text(above)
                            .font(KFont.labelSmall)
                            .foregroundStyle(c.ink3)
                            .lineLimit(1)
                    }
                    Text(item.name).font(KFont.titleSmall).foregroundStyle(c.ink).lineLimit(2).multilineTextAlignment(.leading)
                    switch record.state {
                    case .done:
                        if let seen = seenText(watched: watched, started: started) {
                            Text(seen)
                                .font(KFont.bodySmall.weight(.medium))
                                .foregroundStyle(watched ? c.accent : c.ink2)
                        }
                        Text([Format.fileSize(record.bytes), qualityText, audioText].compactMap { $0 }.joined(separator: " · "))
                            .font(KFont.bodySmall)
                            .foregroundStyle(c.ink3)
                            .multilineTextAlignment(.leading)
                    case .failed:
                        Text(record.error ?? "Failed").font(KFont.bodySmall).foregroundStyle(c.danger).lineLimit(2)
                    case .queued:
                        Text(downloads.waitingForWiFi ? "Waiting for Wi-Fi" : "Waiting…").font(KFont.bodySmall).foregroundStyle(c.ink3)
                    case .downloading, .paused:
                        VStack(alignment: .leading, spacing: 4) {
                            ProgressBar(value: record.progress, height: 4)
                                .opacity(record.state == .paused ? 0.45 : 1)
                            Text(([
                                record.progress > 0 ? "\(Int(record.progress * 100))%" : nil,
                                record.bytes > 0 ? Format.fileSize(record.bytes) : nil,
                                record.state == .paused ? "Paused" : downloads.waitingForWiFi ? "Waiting for Wi-Fi" : nil,
                            ] as [String?]).compactMap { $0 }.joined(separator: " · "))
                                .font(KFont.bodySmall.monospacedDigit())
                                .foregroundStyle(c.ink3)
                        }
                    }
                }
                Spacer(minLength: 0)
                if selection == nil { trailing }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(selection?.wrappedValue.mark([record.id]) == .all ? .isSelected : [])
        .swipeActions(edge: .trailing) {
            if selection == nil {
                Button(role: .destructive) { graph.actions.removeDownloads([record.id]) } label: {
                    Label(record.isDone ? "Delete" : "Cancel", systemImage: "trash")
                }
            }
        }
        .swipeActions(edge: .leading) {
            if selection == nil, record.isDone {
                Button { downloads.setWatched([record.id], !watched) } label: {
                    Label(watched ? "Unwatched" : "Watched", systemImage: watched ? "eye.slash" : "checkmark.circle")
                }
                .tint(c.accent)
            }
        }
        .contextMenu {
            if selection == nil { menu(watched: watched, started: started) }
        }
    }

    /** "Watched", or how much is left of one that was started, and whether the server knows. */
    private func seenText(watched: Bool, started: Int64) -> String? {
        var parts: [String] = []
        if watched {
            parts.append("Watched")
        } else if started > 0, record.item.runtime > 0 {
            parts.append(Format.remaining(max(60, record.item.runtime - Ticks.seconds(started))))
        }
        if record.pendingSync { parts.append("Not synced yet") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var trailing: some View {
        let downloads = AppGraph.shared.downloads
        let c = theme.colors
        if record.isDone {
            Image(systemName: "play.circle.fill").font(.system(size: 26)).foregroundStyle(c.accent)
        } else if record.state == .failed {
            Button { downloads.retry(record.id) } label: {
                Image(systemName: "arrow.clockwise.circle.fill").font(.system(size: 26)).foregroundStyle(c.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Try again")
        } else {
            // Pause or carry on with this one.
            let paused = record.state == .paused
            Button {
                Haptics.tap()
                if paused { downloads.resume(record.id) } else { downloads.pause(record.id) }
            } label: {
                Image(systemName: paused ? "play.circle.fill" : "pause.circle.fill").font(.system(size: 26)).foregroundStyle(c.accent)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(paused ? "Resume" : "Pause")
        }
    }

    @ViewBuilder
    private func menu(watched: Bool, started: Int64) -> some View {
        let graph = AppGraph.shared
        let downloads = graph.downloads
        let item = record.item
        if record.isDone {
            Button { graph.player.openOffline(record, startTicks: started) } label: { Label(started > 0 ? "Resume" : "Play", systemImage: "play.fill") }
            if started > 0 {
                Button { graph.player.openOffline(record, startTicks: 0) } label: { Label("Play from the beginning", systemImage: "backward.end.fill") }
            }
            Button { downloads.setWatched([record.id], !watched) } label: {
                Label(watched ? "Mark as unwatched" : "Mark as watched", systemImage: watched ? "eye.slash" : "checkmark.circle")
            }
        }
        if !record.isDone && record.state != .failed {
            if record.state == .paused {
                Button { downloads.resume(record.id) } label: { Label("Resume", systemImage: "play.fill") }
            } else {
                Button { downloads.pause(record.id) } label: { Label("Pause", systemImage: "pause.fill") }
            }
        }
        if graph.auth.client != nil && graph.network.online {
            Button { graph.actions.open(item) } label: { Label("Details", systemImage: "info.circle") }
            if record.isDone && record.kind == .hls && (record.item.primarySource?.audioStreams.count ?? 0) > 1 {
                Button { graph.actions.download([item], replacing: true) } label: {
                    Label("Download in Another Language", systemImage: "waveform")
                }
            }
            if record.isDone {
                Button {
                    Task {
                        let result = await downloads.refreshSubtitles(record.id, force: true)
                        let added = result?.added ?? 0
                        graph.messages.show(added == 0 ? "No new subtitles on the server" : added == 1 ? "1 new subtitle saved" : "\(added) new subtitles saved", added > 0 ? .success : .info)
                    }
                } label: {
                    Label("Get New Subtitles", systemImage: "captions.bubble")
                }
            }
        }
        if let onSelect {
            Button { onSelect([record.id]) } label: { Label("Select", systemImage: "checkmark.circle.badge.plus") }
        }
        Button(role: .destructive) { graph.actions.removeDownloads([record.id]) } label: {
            Label(record.isDone ? "Delete download" : "Cancel download", systemImage: "trash")
        }
    }
}

/**
 * A show, or a season of one, as a folder: its poster, how many episodes are
 * in it, how many of them are watched, and how big it is. With [selection],
 * a tap picks everything in it.
 */
struct DownloadFolderRow: View {
    @Environment(\.kinema) private var theme
    let name: String
    /** How many seasons, for a show. */
    var seasons: Int?
    let records: [DownloadRecord]
    let route: Route
    var selection: Binding<DownloadSelection>?
    var onSelect: (([String]) -> Void)?
    @State private var confirm = false

    var body: some View {
        let graph = AppGraph.shared
        let downloads = graph.downloads
        let c = theme.colors
        let ids = records.map(\.id)
        let watched = records.filter { downloads.isWatched($0) }.count
        let allWatched = watched == records.count
        Button {
            if let selection {
                Haptics.select()
                selection.wrappedValue.toggle(ids)
            } else {
                graph.actions.navigate(route)
            }
        } label: {
            HStack(spacing: 12) {
                if let selection { SelectionCircle(mark: selection.wrappedValue.mark(ids)) }
                ArtworkImage(image: records.first?.item.posterImage, width: 200, label: name, icon: "tv", localURL: downloads.imageURL(records.lazy.compactMap(\.posterFile).first))
                    .frame(width: 52, height: 78)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        WatchedBadge(played: allWatched, unplayed: records.count - watched).scaleEffect(0.8, anchor: .topTrailing).padding(3)
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(KFont.titleSmall).foregroundStyle(c.ink).lineLimit(2).multilineTextAlignment(.leading)
                    Text([seasons.map { Format.count($0, "season") }, Format.count(records.count, "episode")].compactMap { $0 }.joined(separator: " · "))
                        .font(KFont.bodySmall)
                        .foregroundStyle(c.ink3)
                    Text([allWatched ? "All watched" : watched > 0 ? "\(watched) watched" : nil, Format.fileSize(records.totalBytes)].compactMap { $0 }.joined(separator: " · "))
                        .font(KFont.bodySmall)
                        .foregroundStyle(c.ink3)
                }
                Spacer(minLength: 0)
                if selection == nil {
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(c.ink3)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(selection?.wrappedValue.mark(ids) == .all ? .isSelected : [])
        .swipeActions(edge: .trailing) {
            if selection == nil {
                // Asked first, as it's many at once; so not "destructive", which takes the row away at once.
                Button { confirm = true } label: { Label("Delete", systemImage: "trash") }
                    .tint(c.danger)
            }
        }
        .swipeActions(edge: .leading) {
            if selection == nil {
                Button { downloads.setWatched(ids, !allWatched) } label: {
                    Label(allWatched ? "Unwatched" : "Watched", systemImage: allWatched ? "eye.slash" : "checkmark.circle")
                }
                .tint(c.accent)
            }
        }
        .contextMenu {
            if selection == nil {
                Button { downloads.setWatched(ids, !allWatched) } label: {
                    Label(allWatched ? "Mark as unwatched" : "Mark as watched", systemImage: allWatched ? "eye.slash" : "checkmark.circle")
                }
                if graph.auth.client != nil, graph.network.online, let episode = records.first?.item, episode.seriesId != nil {
                    Button { graph.actions.openSeries(of: episode) } label: { Label("Go to \(episode.seriesName ?? "series")", systemImage: "tv") }
                }
                if let onSelect {
                    Button { onSelect(ids) } label: { Label("Select", systemImage: "checkmark.circle.badge.plus") }
                }
                Button(role: .destructive) { confirm = true } label: { Label("Delete downloads", systemImage: "trash") }
            }
        }
        .confirmDeleting(records, title: "Delete “\(name)”?", isPresented: $confirm)
    }
}

/** The round tick in front of a row while selecting; a dash when only part of a folder is picked. */
struct SelectionCircle: View {
    @Environment(\.kinema) private var theme
    let mark: DownloadSelection.Mark

    var body: some View {
        Image(systemName: mark == .all ? "checkmark.circle.fill" : mark == .some ? "minus.circle.fill" : "circle")
            .font(.system(size: 22))
            .foregroundStyle(mark == .none ? theme.colors.ink4 : theme.colors.accent)
            .frame(width: 26)
            .transition(.move(edge: .leading).combined(with: .opacity))
            .accessibilityHidden(true)
    }
}

/** One tap (and a yes) to let go of everything watched. */
struct DeleteWatchedButton: View {
    @Environment(\.kinema) private var theme
    let records: [DownloadRecord]
    @State private var confirm = false

    var body: some View {
        Button { confirm = true } label: {
            HStack {
                Text("Delete Watched (\(records.count))").foregroundStyle(theme.colors.danger)
                Spacer()
                Text(Format.fileSize(records.totalBytes)).foregroundStyle(theme.colors.ink3)
            }
            .font(KFont.bodyMedium)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .confirmDeleting(records, title: "Delete what you've watched?", isPresented: $confirm)
    }
}

/** While selecting, floating at the bottom: how many are picked and how big they are, watched or not, and Delete. */
private struct SelectionBar: View {
    @Environment(\.kinema) private var theme
    let picked: [DownloadRecord]
    let onDone: () -> Void
    @State private var confirm = false

    var body: some View {
        let downloads = AppGraph.shared.downloads
        let c = theme.colors
        let watched = !picked.isEmpty && picked.allSatisfy { downloads.isWatched($0) }
        HStack(spacing: 4) {
            VStack(alignment: .leading, spacing: 1) {
                Text(picked.isEmpty ? "Nothing selected" : "\(picked.count) selected")
                    .font(KFont.labelLarge)
                    .foregroundStyle(c.ink)
                    .contentTransition(.numericText())
                Text(picked.isEmpty ? "Tap what you want" : Format.fileSize(picked.totalBytes))
                    .font(KFont.bodySmall)
                    .foregroundStyle(c.ink3)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            action(watched ? "Unwatched" : "Watched", icon: watched ? "eye.slash" : "checkmark.circle", color: c.accent) {
                downloads.setWatched(picked.map(\.id), !watched)
                onDone()
            }
            .accessibilityLabel(watched ? "Mark as unwatched" : "Mark as watched")
            action("Delete", icon: "trash", color: c.danger) { confirm = true }
                .confirmDeleting(picked, title: "Delete \(Format.count(picked.count, "download"))?", isPresented: $confirm, onDone: onDone)
        }
        .padding(.leading, 22)
        .padding(.trailing, 10)
        .frame(height: 60)
        .kinemaGlass(Capsule())
        .animation(theme.ease, value: picked.count)
    }

    private func action(_ label: String, icon: String, color: Color, _ run: @escaping () -> Void) -> some View {
        Button {
            Haptics.tap()
            run()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 18, weight: .semibold)).frame(height: 22)
                Text(label).font(.system(size: 10, weight: .semibold))
            }
            .foregroundStyle(color)
            .frame(minWidth: 64, minHeight: 48)
            .contentShape(Rectangle())
            .opacity(picked.isEmpty ? 0.4 : 1)
        }
        .buttonStyle(PressScaleStyle())
        .disabled(picked.isEmpty)
    }
}

extension View {
    /** The bar for the picked ones of [visible], over the bottom of a list of downloads while [selecting]. */
    func downloadSelectionBar(selecting: Binding<Bool>, selection: Binding<DownloadSelection>, visible: [DownloadRecord]) -> some View {
        safeAreaInset(edge: .bottom, spacing: 0) {
            if selecting.wrappedValue {
                SelectionBar(picked: visible.filter { selection.wrappedValue.ids.contains($0.id) }) {
                    selecting.wrappedValue = false
                    selection.wrappedValue = DownloadSelection()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        #if DEBUG
        .onChange(of: visible.count, initial: true) {
            // For CI's pictures of selecting.
            guard ScreenshotDriver.selects, !visible.isEmpty else { return }
            selection.wrappedValue = DownloadSelection()
            selection.wrappedValue.toggle(visible.prefix(3).map(\.id))
            selecting.wrappedValue = true
        }
        #endif
    }

    /** Ask before deleting [records], saying how much that is. */
    func confirmDeleting(_ records: [DownloadRecord], title: String, isPresented: Binding<Bool>, onDone: @escaping () -> Void = {}) -> some View {
        confirmationDialog(title, isPresented: isPresented, titleVisibility: .visible) {
            Button("Delete \(Format.count(records.count, "Download"))", role: .destructive) {
                AppGraph.shared.actions.removeDownloads(records.map(\.id))
                onDone()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let unfinished = records.filter { !$0.isDone }.count
            Text("This frees \(Format.fileSize(records.totalBytes))\(unfinished > 0 ? " and cancels \(unfinished) still downloading" : ""). Nothing is deleted on your server.")
        }
    }
}
