import SwiftUI

// Requests for what the server doesn't have, through Seerr (Jellyseerr):
// the setup and the list of your requests in Settings → Requests, a shelf
// of requestable titles under search results, and the sheet that asks.

// ------------------------------------------------------------- settings --

/** Settings → Requests: sign in to Seerr, and the requests you made. */
struct RequestsPage: View {
    @Environment(\.kinema) private var theme
    @State private var address = ""
    @State private var username = AppGraph.shared.auth.active?.username ?? ""
    @State private var password = ""
    @State private var apiKey = ""
    @State private var useKey = false
    @State private var working = false
    @State private var error: String?
    @State private var requests: [SeerrRequest] = []
    @State private var titles: [String: SeerrTitle] = [:]
    @State private var loading = false
    @State private var confirmSignOut = false
    @State private var loadError: String?
    /** A Seerr outside the home network without HTTPS: asked about before the password goes there. */
    @State private var plain: PlainConnection?
    @State private var askPlain = false

    var body: some View {
        let store = AppGraph.shared.requests
        List {
            if let server = store.server, !store.needsSignIn {
                Section {
                    LabeledContent("Server", value: URL(string: server.url)?.host ?? server.url)
                    LabeledContent("Signed in as", value: server.userName)
                    if let version = server.version { LabeledContent("Version", value: version) }
                } header: {
                    Text("Seerr")
                } footer: {
                    Text("Search for a film or show that isn't on your server, and request it under the results. Seerr passes approved requests on to Radarr and Sonarr.")
                }
                Section {
                    if loading && requests.isEmpty {
                        HStack { Spacer(); ProgressView(); Spacer() }
                    } else if requests.isEmpty, let loadError {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Couldn't load your requests. \(loadError)")
                                .foregroundStyle(theme.colors.ink3)
                            Button("Try again") { Task { await loadRequests() } }
                                .foregroundStyle(theme.colors.accent)
                        }
                    } else if requests.isEmpty {
                        Text("You haven't requested anything yet.")
                            .foregroundStyle(theme.colors.ink3)
                    } else {
                        ForEach(requests) { request in
                            RequestRow(request: request, title: titles[key(request)])
                                .swipeActions {
                                    if request.status == .pending {
                                        Button("Withdraw", role: .destructive) { withdraw(request) }
                                    }
                                }
                        }
                    }
                } header: {
                    Text("Your requests")
                } footer: {
                    if requests.contains(where: { $0.status == .pending }) {
                        Text("Swipe a request that's still waiting to withdraw it.")
                    }
                }
                Section {
                    Button("Sign Out of Seerr", role: .destructive) { confirmSignOut = true }
                }
            } else {
                signInSection(store)
            }
        }
        .navigationTitle("Requests")
        .refreshable { await loadRequests() }
        .task(id: store.version) {
            if address.isEmpty, let server = store.server { address = server.url }
            await loadRequests()
        }
        .onChange(of: AppGraph.shared.auth.activeId) {
            // Another account: its own requests, and its own name to sign in with.
            username = AppGraph.shared.auth.active?.username ?? ""
            address = ""
            password = ""
            apiKey = ""
            requests = []
            titles = [:]
            error = nil
            loadError = nil
        }
        .alert(PlainConnection.title, isPresented: $askPlain, presenting: plain) { _ in
            Button("Sign In Anyway", role: .destructive) { signIn(store, allowPlain: true) }
            Button("Cancel", role: .cancel) {}
        } message: { plain in
            Text(plain.message)
        }
        .confirmationDialog("Sign out of Seerr?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign Out", role: .destructive) {
                store.signOut()
                requests = []
            }
        } message: {
            Text("Kinema forgets the Seerr server for this account. Your requests stay on Seerr.")
        }
    }

    @ViewBuilder
    private func signInSection(_ store: RequestsStore) -> some View {
        Section {
            TextField("Address, e.g. requests.example.org", text: $address)
                .keyboardType(.URL)
                .textContentType(.URL)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
            if useKey {
                SecureField("API key", text: $apiKey)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
            } else {
                TextField("Jellyfin username", text: $username)
                    .textContentType(.username)
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                SecureField("Jellyfin password", text: $password)
                    .textContentType(.password)
            }
            Toggle("Use an API key instead", isOn: $useKey)
                .tint(theme.colors.accent)
            Button {
                signIn(store)
            } label: {
                HStack {
                    Text(working ? "Signing In…" : "Sign In")
                    if working { Spacer(); ProgressView() }
                }
            }
            .disabled(working || address.trimmingCharacters(in: .whitespaces).isEmpty || (useKey ? apiKey.isEmpty : username.isEmpty))
            if let error {
                Text(error)
                    .font(KFont.bodySmall)
                    .foregroundStyle(theme.colors.danger)
            }
        } header: {
            Text("Seerr")
        } footer: {
            Text(store.needsSignIn
                 ? "Seerr signed you out. Sign in again to request and see your requests."
                 : "Jellyfin has no requests of its own. Kinema sends them to Jellyseerr or Seerr on your server (usually on port 5055), signed in with your Jellyfin account. An API key from Seerr's settings works too; requests then go in its owner's name.")
        }
    }

    private func key(_ request: SeerrRequest) -> String {
        "\(request.kind.rawValue)-\(request.tmdbId ?? 0)"
    }

    private func signIn(_ store: RequestsStore, allowPlain: Bool = false) {
        working = true
        error = nil
        Task {
            defer { working = false }
            do {
                if useKey {
                    try await store.useApiKey(address: address, key: apiKey, allowPlain: allowPlain)
                } else {
                    try await store.signIn(address: address, username: username, password: password, allowPlain: allowPlain)
                }
                password = ""
                apiKey = ""
                Haptics.success()
                AppGraph.shared.messages.show("Signed in to Seerr", .success)
            } catch let error as PlainConnection {
                plain = error
                askPlain = true
            } catch {
                self.error = error.localizedDescription
            }
        }
    }

    private func loadRequests() async {
        let store = AppGraph.shared.requests
        guard store.isSetUp else { return }
        loading = true
        defer { loading = false }
        do {
            requests = try await store.myRequests()
            loadError = nil
        } catch {
            if !Task.isCancelled { loadError = error.localizedDescription }
            return
        }
        // Requests carry only TMDB ids: fetch the names and posters.
        for request in requests where titles[key(request)] == nil {
            guard let tmdbId = request.tmdbId else { continue }
            if let title = try? await store.run({ try await $0.title(request.kind, tmdbId) }) {
                titles[key(request)] = title
            }
        }
    }

    private func withdraw(_ request: SeerrRequest) {
        Task {
            do {
                try await AppGraph.shared.requests.cancel(request)
                requests.removeAll { $0.id == request.id }
            } catch {
                AppGraph.shared.messages.error(error.localizedDescription)
            }
        }
    }
}

private struct RequestRow: View {
    @Environment(\.kinema) private var theme
    let request: SeerrRequest
    let title: SeerrTitle?

    var body: some View {
        HStack(spacing: 12) {
            RemoteImage(url: title?.posterURL(width: 154), pixelSize: 120)
                .frame(width: 40, height: 60)
                .background(theme.colors.glass)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title?.name ?? (request.kind == .movie ? "Film" : "Show"))
                    .font(KFont.titleSmall)
                    .foregroundStyle(theme.colors.ink)
                    .lineLimit(2)
                Text(detail)
                    .font(KFont.bodySmall)
                    .foregroundStyle(theme.colors.ink3)
                    .lineLimit(1)
                Text(request.label)
                    .font(KFont.labelMedium)
                    .foregroundStyle(color)
            }
        }
        .padding(.vertical, 2)
    }

    private var detail: String {
        var parts: [String] = []
        if let year = title?.year { parts.append(year) }
        if request.kind == .tv {
            parts.append(request.seasons.isEmpty ? "Show" : request.seasons.count == 1 ? "Season \(request.seasons[0])" : "Seasons \(request.seasons.map(String.init).joined(separator: ", "))")
        } else {
            parts.append("Film")
        }
        if let date = request.createdAt { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " · ")
    }

    private var color: Color {
        if request.mediaStatus == .available { return theme.colors.success }
        switch request.status {
        case .declined, .failed: return theme.colors.danger
        case .pending: return theme.colors.warning
        default: return theme.colors.accent
        }
    }
}

// ---------------------------------------------------------------- search --

/** Under search results: what Seerr found that isn't on the server, to request. */
struct RequestShelf: View {
    @Environment(\.kinema) private var theme
    let titles: [SeerrTitle]

    var body: some View {
        if !titles.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                SectionHeader("Not on Your Server", icon: "plus.circle.fill") {
                    Button("Your requests") { AppGraph.shared.actions.navigate(.settings(.requests)) }
                        .font(KFont.labelLarge)
                        .foregroundStyle(theme.colors.accent)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(titles) { title in
                            RequestCard(title: title)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
            .padding(.top, 10)
        }
    }
}

private struct RequestCard: View {
    @Environment(\.kinema) private var theme
    let title: SeerrTitle

    var body: some View {
        let width = theme.posterWidth
        Button {
            Haptics.tap()
            AppGraph.shared.ui.requesting = title
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                RemoteImage(url: title.posterURL(), pixelSize: Int(width * 3))
                    .frame(width: width, height: width * 1.5)
                    .background(theme.colors.glass)
                    .clipShape(RoundedRectangle(cornerRadius: theme.radii.sm, style: .continuous))
                    .overlay(alignment: .topLeading) {
                        if let label = title.status.label {
                            Text(label)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(theme.colors.onAccent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(theme.colors.accent))
                                .padding(6)
                        } else {
                            Image(systemName: "plus")
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(theme.colors.onAccent)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(theme.colors.accent))
                                .padding(6)
                        }
                    }
                Text(title.name)
                    .font(KFont.labelLarge)
                    .foregroundStyle(theme.colors.ink)
                    .lineLimit(2)
                Text([title.year, title.kind == .movie ? "Film" : "Show"].compactMap { $0 }.joined(separator: " · "))
                    .font(KFont.labelSmall)
                    .foregroundStyle(theme.colors.ink3)
            }
            .frame(width: width, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityLabel("Request \(title.name)")
    }
}

// ----------------------------------------------------------------- sheet --

/** Request a film, or choose which seasons of a show. */
struct RequestSheet: View {
    @Environment(\.kinema) private var theme
    let seed: SeerrTitle
    @State private var title: SeerrTitle?
    @State private var seasons: [SeerrShow.Season] = []
    @State private var unavailable: Set<Int> = []
    @State private var chosen: Set<Int> = []
    @State private var loading = true
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        let c = theme.colors
        let shown = title ?? seed
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 14) {
                    RemoteImage(url: shown.posterURL(), pixelSize: 300)
                        .frame(width: 96, height: 144)
                        .background(c.glass)
                        .clipShape(RoundedRectangle(cornerRadius: theme.radii.sm, style: .continuous))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(shown.name)
                            .font(KFont.titleLarge)
                            .foregroundStyle(c.ink)
                            .lineLimit(3)
                        Text([shown.year, shown.kind == .movie ? "Film" : "Show"].compactMap { $0 }.joined(separator: " · "))
                            .font(KFont.bodySmall)
                            .foregroundStyle(c.ink3)
                        if let label = shown.status.label {
                            Text(label)
                                .font(KFont.labelMedium)
                                .foregroundStyle(c.accent)
                        }
                    }
                    Spacer(minLength: 0)
                    Button { AppGraph.shared.ui.requesting = nil } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(c.ink2)
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(c.glass))
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel("Close")
                }
                if let overview = shown.overview, !overview.isEmpty {
                    Text(overview)
                        .font(KFont.bodyMedium)
                        .foregroundStyle(c.ink2)
                        .lineLimit(8)
                }
                if loading {
                    LoadingView()
                } else if shown.kind == .movie {
                    movieAction(shown)
                } else {
                    seasonChooser(shown)
                }
                if let error {
                    Text(error)
                        .font(KFont.bodySmall)
                        .foregroundStyle(c.danger)
                }
            }
            .padding(20)
        }
        .task { await load() }
    }

    @ViewBuilder
    private func movieAction(_ shown: SeerrTitle) -> some View {
        if shown.status.requestable {
            WideButton(title: sending ? "Requesting…" : "Request", icon: "plus", prominent: true, enabled: !sending) { send(shown, seasons: []) }
        } else {
            Text(note(shown.status))
                .font(KFont.bodyMedium)
                .foregroundStyle(theme.colors.ink3)
        }
    }

    @ViewBuilder
    private func seasonChooser(_ shown: SeerrTitle) -> some View {
        let c = theme.colors
        let missing = seasons.filter { !unavailable.contains($0.seasonNumber) }
        if seasons.isEmpty || missing.isEmpty {
            Text(seasons.isEmpty ? "Seerr doesn't list this show's seasons." : "Every season is on your server or requested already.")
                .font(KFont.bodyMedium)
                .foregroundStyle(c.ink3)
        } else {
            VStack(spacing: 4) {
                ForEach(seasons, id: \.seasonNumber) { season in
                    let taken = unavailable.contains(season.seasonNumber)
                    let on = chosen.contains(season.seasonNumber)
                    Button {
                        Haptics.select()
                        if on { chosen.remove(season.seasonNumber) } else { chosen.insert(season.seasonNumber) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(season.name ?? "Season \(season.seasonNumber)")
                                    .font(KFont.titleSmall)
                                    .foregroundStyle(c.ink)
                                Text(taken ? statusLabel(season.seasonNumber) : Format.count(season.episodeCount, "episode"))
                                    .font(KFont.bodySmall)
                                    .foregroundStyle(c.ink3)
                            }
                            Spacer()
                            Image(systemName: taken ? "checkmark.circle" : on ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20))
                                .foregroundStyle(taken ? c.ink4 : on ? c.accent : c.ink4)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: theme.radii.sm, style: .continuous).fill(on ? c.glassStrong : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                    .disabled(taken)
                }
            }
            let count = chosen.count
            WideButton(
                title: sending ? "Requesting…" : count == 0 ? "Choose Seasons" : count == missing.count ? "Request All \(count == 1 ? "" : "\(count) ")Missing Seasons" : "Request \(Format.count(count, "Season"))",
                icon: "plus",
                prominent: true,
                enabled: count > 0 && !sending
            ) {
                send(shown, seasons: Array(chosen))
            }
        }
    }

    private func statusLabel(_ number: Int) -> String {
        let status = title?.mediaInfo?.seasons.first { $0.seasonNumber == number }?.status ?? .unknown
        return status.label ?? "Requested"
    }

    private func note(_ status: SeerrMediaStatus) -> String {
        switch status {
        case .available: return "It's on your server already."
        case .pending: return "It's been requested and waits for approval."
        case .processing: return "It's been approved and is on its way."
        case .blocklisted: return "This one can't be requested on your server."
        default: return ""
        }
    }

    private func load() async {
        let store = AppGraph.shared.requests
        defer { loading = false }
        do {
            if seed.kind == .movie {
                title = try await store.run { try await $0.movie(seed.tmdbId) }
            } else {
                let show = try await store.run { try await $0.show(seed.tmdbId) }
                title = show.title
                seasons = show.seasons
                unavailable = show.unavailableSeasons
                chosen = Set(show.seasons.map(\.seasonNumber)).subtracting(unavailable)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func send(_ shown: SeerrTitle, seasons: [Int]) {
        sending = true
        error = nil
        Task {
            defer { sending = false }
            do {
                // Every missing season chosen: ask for the whole show, so new seasons follow.
                let missing = self.seasons.map(\.seasonNumber).filter { !unavailable.contains($0) }
                let all = shown.kind == .tv && unavailable.isEmpty && Set(seasons) == Set(missing)
                try await AppGraph.shared.requests.request(shown, seasons: all ? [] : seasons)
                Haptics.success()
                AppGraph.shared.ui.requesting = nil
                AppGraph.shared.messages.show("Requested “\(shown.name)”", .success)
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
