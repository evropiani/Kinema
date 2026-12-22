import SwiftUI

/**
 * Downloads: what is coming down, and what is on the phone (films, and shows
 * as folders with their seasons inside). Everything here plays with no
 * connection.
 */
struct DownloadsScreen: View {
    @Environment(\.kinema) private var theme
    @State private var selecting = false
    @State private var selection = DownloadSelection()
    @State private var confirmWatched = false

    var body: some View {
        let graph = AppGraph.shared
        let downloads = graph.downloads
        let active = downloads.active
        let done = downloads.finished(graph.ui.downloadFilter)
        let sort = theme.settings.downloadSort
        let films = DownloadShelf.films(done, sort: sort)
        let shows = DownloadShelf.shows(done, sort: sort)
        let picking = selecting ? $selection : nil
        return VStack(alignment: .leading, spacing: 0) {
            // The title, with Pause All / Resume All on its right, as in the Library.
            HStack(alignment: .center, spacing: 12) {
                Text("Downloads")
                    .font(KFont.display)
                    .foregroundStyle(theme.colors.ink)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Spacer(minLength: 8)
                if !selecting, active.contains(where: { $0.state != .failed }) {
                    Pill(downloads.allPaused ? "Resume All" : "Pause All", icon: downloads.allPaused ? "play.fill" : "pause.fill", glass: true) {
                        if downloads.allPaused { downloads.resumeAll() } else { downloads.pauseAll() }
                    }
                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 10)
            .animation(theme.ease, value: downloads.allPaused)
            .animation(theme.ease, value: active.isEmpty)
            if !downloads.records.isEmpty {
                controls(visible: active + done)
            }
            List {
                if !graph.network.online {
                    Section {
                        Label("You're offline. Everything here still plays.", systemImage: "wifi.slash")
                            .font(KFont.bodyMedium)
                            .foregroundStyle(theme.colors.ink2)
                    }
                    .listRowBackground(theme.colors.glass)
                }
                if !active.isEmpty {
                    Section {
                        ForEach(active) { record in
                            DownloadRow(record: record, selection: picking, onSelect: select)
                        }
                    } header: {
                        Text(downloads.allPaused ? "Paused" : downloads.waitingForWiFi ? "Waiting for Wi-Fi" : "Downloading")
                    } footer: {
                        if downloads.waitingForWiFi {
                            Text("Downloading on mobile data is turned off in Settings → Downloads.")
                        }
                    }
                }
                if !films.isEmpty {
                    Section("Films & Videos") {
                        ForEach(films) { record in
                            DownloadRow(record: record, selection: picking, onSelect: select)
                        }
                    }
                }
                if !shows.isEmpty {
                    Section("Shows") {
                        ForEach(shows) { show in
                            DownloadFolderRow(
                                name: show.name,
                                seasons: show.seasons.count,
                                records: show.records,
                                route: .downloadedSeries(seriesId: show.id, name: show.name),
                                selection: picking,
                                onSelect: select
                            )
                        }
                    }
                }
                if downloads.records.isEmpty {
                    Section {
                        EmptyState(
                            icon: "arrow.down.circle",
                            title: "No downloads yet",
                            message: "Tap Download on a film or an episode to watch it without a connection. Choose the quality in Settings → Downloads."
                        )
                    }
                    .listRowBackground(Color.clear)
                } else {
                    if done.isEmpty { NothingShown() }
                    storage
                }
            }
            .scrollContentBackground(.hidden)
            .refreshable { await downloads.refreshWatched() }
            .downloadSelectionBar(selecting: $selecting, selection: $selection, visible: active + done)
        }
        .animation(theme.ease, value: selecting)
        .toolbar(.hidden, for: .navigationBar)
        .navigationTitle("Downloads")
        .kinemaScreen()
        .onAppear { downloads.syncWatched() }
        .onChange(of: graph.ui.tab) { _, tab in
            if tab == .downloads { downloads.syncWatched() } else { stopSelecting() }
        }
    }

    // ------------------------------------------------------------ controls --

    /** The order and what's shown, as in the Library, and Select; while selecting, everything or done. */
    private func controls(visible: [DownloadRecord]) -> some View {
        let ui = AppGraph.shared.ui
        let sort = theme.settings.downloadSort
        let filter = ui.downloadFilter
        let watched = AppGraph.shared.downloads.deletableWatched
        return HStack(spacing: 8) {
            if selecting {
                let ids = visible.map(\.id)
                let all = !ids.isEmpty && selection.mark(ids) == .all
                Button {
                    Haptics.tap()
                    selection.toggle(ids)
                } label: {
                    Chip(text: all ? "Deselect All" : "Select All")
                }
                .buttonStyle(PressScaleStyle())
                Spacer(minLength: 0)
                Button {
                    Haptics.tap()
                    stopSelecting()
                } label: {
                    Chip(text: "Done", on: true)
                }
                .buttonStyle(PressScaleStyle())
            } else {
                Menu {
                    Picker("Sort by", selection: Binding(get: { sort }, set: { option in AppGraph.shared.settings.update { $0.downloadSort = option } })) {
                        ForEach(DownloadSort.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                } label: {
                    Chip(icon: "arrow.up.arrow.down", text: sort.label)
                }
                Menu {
                    Picker("Show", selection: Binding(get: { filter }, set: { ui.downloadFilter = $0 })) {
                        ForEach(DownloadFilter.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    if !watched.isEmpty {
                        Button(role: .destructive) { confirmWatched = true } label: {
                            Label("Delete Watched (\(watched.count))", systemImage: "trash")
                        }
                    }
                } label: {
                    Chip(icon: "line.3.horizontal.decrease", text: filter == .all ? "Filter" : filter.label, on: filter != .all)
                }
                Spacer(minLength: 0)
                Button {
                    Haptics.tap()
                    selecting = true
                } label: {
                    Chip(text: "Select")
                }
                .buttonStyle(PressScaleStyle())
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .confirmDeleting(watched, title: "Delete what you've watched?", isPresented: $confirmWatched)
    }

    /** How much space the downloads take, and one button to let go of the watched ones. */
    private var storage: some View {
        let downloads = AppGraph.shared.downloads
        return Section {
            HStack {
                Text("On this iPhone")
                Spacer()
                Text(Format.fileSize(downloads.usedBytes)).foregroundStyle(theme.colors.ink3)
            }
            .font(KFont.bodyMedium)
            if !selecting, !downloads.deletableWatched.isEmpty {
                DeleteWatchedButton(records: downloads.deletableWatched)
            }
        }
    }

    // ----------------------------------------------------------- selecting --

    /** Start selecting with [ids] picked (Select in a row's menu). */
    private func select(_ ids: [String]) {
        selection = DownloadSelection()
        selection.toggle(ids)
        selecting = true
    }

    private func stopSelecting() {
        selecting = false
        selection = DownloadSelection()
    }
}

/** A show on the phone: a folder for each season with episodes downloaded. */
struct DownloadedShowScreen: View {
    let seriesId: String
    let name: String

    var body: some View {
        let graph = AppGraph.shared
        let show = DownloadShelf.shows(graph.downloads.finished(graph.ui.downloadFilter), sort: .name).first { $0.id == seriesId }
        DownloadPage(
            title: name,
            all: graph.downloads.finished(.all).filter { $0.item.kind == .episode && DownloadShelf.showId($0) == seriesId },
            visible: show?.records ?? []
        ) { picking, select in
            ForEach(show?.seasons ?? []) { season in
                DownloadFolderRow(
                    name: season.name,
                    records: season.records,
                    route: .downloadedSeason(seriesId: seriesId, seasonId: season.id, name: season.name),
                    selection: picking,
                    onSelect: select
                )
            }
        }
    }
}

/** One season's episodes on the phone. */
struct DownloadedSeasonScreen: View {
    let seriesId: String
    let seasonId: String
    let name: String

    var body: some View {
        let graph = AppGraph.shared
        let season = DownloadShelf.shows(graph.downloads.finished(graph.ui.downloadFilter), sort: .name)
            .first { $0.id == seriesId }?.seasons.first { $0.id == seasonId }
        DownloadPage(
            title: name,
            all: graph.downloads.finished(.all).filter {
                $0.item.kind == .episode && DownloadShelf.showId($0) == seriesId && DownloadShelf.seasonId($0) == seasonId
            },
            visible: season?.records ?? []
        ) { picking, select in
            ForEach(season?.records ?? []) { record in
                DownloadRow(record: record, inSeason: true, selection: picking, onSelect: select)
            }
        }
    }
}

/** What a show's and a season's page share: Select, the menu, and the bar with what to do with the ones picked. */
private struct DownloadPage<Rows: View>: View {
    @Environment(\.kinema) private var theme
    let title: String
    /** Everything in this folder, and what the filter leaves of it. */
    let all: [DownloadRecord]
    let visible: [DownloadRecord]
    @ViewBuilder let rows: (Binding<DownloadSelection>?, @escaping ([String]) -> Void) -> Rows
    @State private var selecting = false
    @State private var selection = DownloadSelection()
    @State private var confirmWatched = false

    var body: some View {
        let graph = AppGraph.shared
        let downloads = graph.downloads
        let watched = downloads.deletableWatched(in: all)
        let ids = visible.map(\.id)
        let everything = !ids.isEmpty && selection.mark(ids) == .all
        List {
            if visible.isEmpty {
                NothingShown(folder: true)
            } else {
                Section {
                    rows(selecting ? $selection : nil) { picked in
                        selection = DownloadSelection()
                        selection.toggle(picked)
                        selecting = true
                    }
                } header: {
                    if graph.ui.downloadFilter != .all { Text("\(graph.ui.downloadFilter.label) only") }
                } footer: {
                    Text([Format.count(visible.count, "episode"), Format.fileSize(visible.totalBytes)].joined(separator: " · "))
                }
            }
        }
        .scrollContentBackground(.hidden)
        .refreshable { await downloads.refreshWatched() }
        .downloadSelectionBar(selecting: $selecting, selection: $selection, visible: visible)
        .animation(theme.ease, value: selecting)
        .navigationTitle(title)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selecting {
                    Button(everything ? "Deselect All" : "Select All") { selection.toggle(ids) }
                    Button("Done") {
                        selecting = false
                        selection = DownloadSelection()
                    }
                    .fontWeight(.semibold)
                } else {
                    Button("Select") { selecting = true }
                        .disabled(visible.isEmpty)
                    Menu {
                        Picker("Show", selection: Binding(get: { graph.ui.downloadFilter }, set: { graph.ui.downloadFilter = $0 })) {
                            ForEach(DownloadFilter.allCases, id: \.self) { Text($0.label).tag($0) }
                        }
                        Section {
                            Button { downloads.setWatched(all.map(\.id), true) } label: { Label("Mark All as Watched", systemImage: "checkmark.circle") }
                            Button { downloads.setWatched(all.map(\.id), false) } label: { Label("Mark All as Unwatched", systemImage: "eye.slash") }
                        }
                        if !watched.isEmpty {
                            Button(role: .destructive) { confirmWatched = true } label: {
                                Label("Delete Watched (\(watched.count))", systemImage: "trash")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("More")
                }
            }
        }
        .confirmDeleting(watched, title: "Delete what you've watched?", isPresented: $confirmWatched)
        .kinemaScreen()
    }
}

/** In place of the list, when the filter leaves nothing, or a folder is empty. */
private struct NothingShown: View {
    var folder = false

    var body: some View {
        let ui = AppGraph.shared.ui
        if ui.downloadFilter != .all {
            Section {
                EmptyState(
                    icon: "line.3.horizontal.decrease.circle",
                    title: ui.downloadFilter == .watched ? "Nothing watched yet" : "Nothing left to watch",
                    message: ui.downloadFilter == .watched ? "Downloads you've watched to the end show up here." : "You've watched everything downloaded here."
                ) {
                    Pill("Show All") { ui.downloadFilter = .all }
                }
            }
            .listRowBackground(Color.clear)
        } else if folder {
            Section {
                EmptyState(icon: "arrow.down.circle", title: "Nothing here any more", message: "These episodes aren't downloaded now.")
            }
            .listRowBackground(Color.clear)
        }
    }
}
