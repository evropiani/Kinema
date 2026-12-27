import SwiftUI

/**
 * Signing in: one card that grows. It asks for one thing at a time, and what
 * is settled stays above as a line that can be changed: the server, who you
 * are (from the server's list or typed), the password, or instead of that a
 * Quick Connect code to approve on another device. Also used to add a second
 * server, or to sign back in to a saved one.
 */
struct LoginScreen: View {
    private enum Step: Hashable {
        case server, user, password, code
    }

    @Environment(\.kinema) private var theme
    var title = "Sign in to Kinema"
    var prefillUrl = ""
    var prefillUser = ""
    var cancelTitle = "Cancel"
    var onCancel: (() -> Void)?
    var onDone: () -> Void = {}

    @State private var step = Step.server
    @State private var address = ""
    @State private var username = ""
    @State private var password = ""
    @State private var showPassword = false
    @State private var busy = false
    @State private var problem: (step: Step, text: String)?
    @State private var filled = false
    @State private var server: URL?
    @State private var system: PublicSystemInfo?
    @State private var users: [UserDto] = []
    @State private var codes = false
    /** Asking whether to sign in without HTTPS, outside the home network; asked once per server. */
    @State private var askPlain = false
    @State private var plainAccepted = false
    @State private var afterPlain: (() -> Void)?
    @FocusState private var field: Step?

    private static let demo = "https://demo.jellyfin.org/stable"

    var body: some View {
        let c = theme.colors
        ZStack {
            PlainBackdrop()
            ScrollView {
                VStack(spacing: 0) {
                    PlayMark(size: 58)
                        .padding(.top, 12)
                    Text(title)
                        .font(.system(size: 28, weight: .bold))
                        .foregroundStyle(c.ink)
                        .multilineTextAlignment(.center)
                        .padding(.top, 16)
                        .padding(.bottom, 22)
                    card
                    if let onCancel {
                        Button(action: onCancel) {
                            Text(cancelTitle)
                                .font(KFont.labelLarge)
                                .foregroundStyle(c.ink2)
                                .padding(.vertical, 10)
                                .padding(.horizontal, 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(PressableStyle())
                        .padding(.top, 12)
                    }
                }
                .frame(maxWidth: 460)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .onAppear(perform: fill)
        .alert(PlainConnection.title, isPresented: $askPlain) {
            Button("Sign In Anyway", role: .destructive) {
                plainAccepted = true
                afterPlain?()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(PlainConnection(host: server?.host ?? "this server").message)
        }
        #if DEBUG
        .task { await pose() }
        #endif
    }

    private var card: some View {
        let shape = RoundedRectangle(cornerRadius: theme.radii.lg, style: .continuous)
        return VStack(spacing: 0) {
            Settled(shown: server != nil && step != .server, text: spoken, hint: about) { go(.server) }
            Settled(shown: step == .password, text: username.trimmingCharacters(in: .whitespaces), hint: "Username") { go(.user) }
            Fold(open: step == .server) { serverStep }
            Fold(open: step == .user) { userStep }
            Fold(open: step == .password) { passwordStep }
            Fold(open: step == .code) {
                if step == .code, let server {
                    SignInCode(server: server, onSignedIn: finish) { go(username.isEmpty || prefillUser.isEmpty ? .user : .password) }
                        .padding(20)
                }
            }
        }
        .background(shape.fill(theme.colors.elevated))
        .clipShape(shape)
        .overlay(shape.strokeBorder(theme.colors.line, lineWidth: 1))
    }

    /** The server's address as people say it. */
    private var spoken: String {
        let address = server?.absoluteString ?? ""
        return address.range(of: "://").map { String(address[$0.upperBound...]) } ?? address
    }

    private var about: String {
        let name = system?.version.map { "Jellyfin, version \($0)" } ?? "Jellyfin"
        guard let server, !LocalAddress.isSafe(server) else { return name }
        return name + " · not encrypted"
    }

    // ------------------------------------------------------------ questions --

    private var serverStep: some View {
        Question("What’s your server’s address?") {
            Box {
                TextField("", text: $address, prompt: Text("films.example.com").foregroundStyle(theme.colors.ink3))
                    .keyboardType(.URL)
                    .textContentType(.URL)
                    .submitLabel(.continue)
                    .focused($field, equals: .server)
                    .onSubmit(submit)
                    .accessibilityLabel("Server address")
            }
            wrong(.server)
            Go(title: "Continue", busy: busy, doing: "Looking for it…", action: submit)
            LinkButton("No server yet? Try Jellyfin’s demo") {
                address = Self.demo
                find { await signIn(as: "demo", password: "") }
            }
        }
    }

    private var userStep: some View {
        Question("Who’s watching?") {
            if !users.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(users) { user in userButton(user) }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.horizontal, -20)
            }
            Box {
                TextField("", text: $username, prompt: Text("Username").foregroundStyle(theme.colors.ink3))
                    .textContentType(.username)
                    .submitLabel(.continue)
                    .focused($field, equals: .user)
                    .onSubmit(submit)
                    .accessibilityLabel("Username")
            }
            wrong(.user)
            Go(title: "Continue", busy: busy, doing: "Signing in…", action: submit)
            if codes { useCode }
        }
    }

    private var passwordStep: some View {
        Question("Your password") {
            Box {
                Group {
                    if showPassword {
                        TextField("", text: $password, prompt: Text("Password").foregroundStyle(theme.colors.ink3))
                    } else {
                        SecureField("", text: $password, prompt: Text("Password").foregroundStyle(theme.colors.ink3))
                    }
                }
                .textContentType(.password)
                .submitLabel(.go)
                .focused($field, equals: .password)
                .onSubmit(submit)
                .accessibilityLabel("Password")
                Button(showPassword ? "Hide" : "Show") {
                    let typing = field == .password
                    showPassword.toggle()
                    // The field is another one now.
                    if typing { Task { field = .password } }
                }
                .font(KFont.labelLarge)
                .foregroundStyle(theme.colors.accent)
                .accessibilityLabel(showPassword ? "Hide password" : "Show password")
            }
            wrong(.password)
            Go(title: "Sign in", busy: busy, doing: "Signing in…", action: submit)
            Text("Your password is only ever sent to your own server. Kinema doesn’t keep it.")
                .font(KFont.bodySmall)
                .foregroundStyle(theme.colors.ink3)
                .fixedSize(horizontal: false, vertical: true)
            // Signing back in starts here, so this is where a code would be looked for.
            if codes, !prefillUser.isEmpty { useCode }
        }
    }

    private var useCode: some View {
        LinkButton("Signed in on another device? Use a code") {
            ifEncrypted { go(.code) }
        }
    }

    private func userButton(_ user: UserDto) -> some View {
        let chosen = user.name == username
        let picture = server.flatMap { AppGraph.shared.auth.anonymousClient($0).userImageURL(user) }
        return Button {
            Haptics.tap()
            username = user.name
            submit()
        } label: {
            VStack(spacing: 8) {
                ZStack {
                    Circle().fill(theme.colors.accentSoft)
                    // One or the other: a picture can be see-through.
                    if let picture {
                        RemoteImage(url: picture, pixelSize: 200).clipShape(Circle())
                    } else {
                        Text(Format.initials(user.name))
                            .font(.system(size: 20, weight: .bold))
                            .foregroundStyle(theme.colors.accent)
                    }
                }
                .frame(width: 64, height: 64)
                .overlay(Circle().strokeBorder(chosen ? theme.colors.accent : theme.colors.edge, lineWidth: chosen ? 3 : 1))
                Text(user.name)
                    .font(KFont.labelMedium)
                    .foregroundStyle(theme.colors.ink)
                    .lineLimit(1)
            }
            .frame(width: 76)
        }
        .buttonStyle(PressScaleStyle())
        .disabled(busy)
    }

    @ViewBuilder private func wrong(_ at: Step) -> some View {
        if let problem, problem.step == at {
            Text(problem.text)
                .font(KFont.bodyMedium)
                .foregroundStyle(theme.colors.danger)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // ---------------------------------------------------------------- steps --

    /** Signing back in to a saved server only takes the password. */
    private func fill() {
        guard !filled else { return }
        filled = true
        address = prefillUrl
        username = prefillUser
        guard let known = URL(string: prefillUrl), !prefillUrl.isEmpty else { return }
        server = known
        step = prefillUser.isEmpty ? .user : .password
        Task {
            // What it is, for the line that names it, and whether it gives codes.
            let client = AppGraph.shared.auth.anonymousClient(known)
            let about = try? await client.publicInfo(timeout: 8)
            let quick = await client.quickConnectEnabled()
            guard server == known else { return }
            system = about
            withAnimation(theme.ease) { codes = quick }
        }
    }

    private func go(_ next: Step) {
        withAnimation(theme.spring) {
            problem = nil
            step = next
        }
        // In the same moment, so the keyboard stays where it is. With people
        // to choose from, nobody has to type a name.
        field = next == .code || next == .user && !users.isEmpty ? nil : next
    }

    private func fail(_ at: Step, _ error: Error) {
        let text = JellyfinError.from(error).localizedDescription
        withAnimation(theme.ease) { problem = (at, text) }
        UIAccessibility.post(notification: .announcement, argument: text)
    }

    private func submit() {
        guard !busy else { return }
        problem = nil
        let name = username.trimmingCharacters(in: .whitespaces)
        switch step {
        case .server: find { go(.user) }
        case .user:
            if name.isEmpty { return fail(.user, JellyfinError.network("Type your username.")) }
            if users.first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame })?.hasPassword == false {
                ifEncrypted { Task { await signIn(as: name, password: "") } }
            } else {
                go(.password)
            }
        case .password: ifEncrypted { Task { await signIn(as: name, password: password) } }
        case .code: break
        }
    }

    /** Looks for the server at what was typed, and then goes on. */
    private func find(then next: @escaping () async -> Void) {
        let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return fail(.server, JellyfinError.network("Type your server’s address.")) }
        busy = true
        Task {
            do {
                let auth = AppGraph.shared.auth
                let (url, info) = try await JellyfinClient.probe(text, info: auth.info)
                let client = auth.anonymousClient(url)
                async let people = client.publicUsers()
                async let quick = client.quickConnectEnabled()
                if url != server { plainAccepted = false }
                system = info
                users = (try? await people) ?? []
                codes = await quick
                server = url
                busy = false
                await next()
            } catch {
                busy = false
                fail(.server, error)
            }
        }
    }

    /** Goes on, but asks first when others could read the password on the way. */
    private func ifEncrypted(_ next: @escaping () -> Void) {
        guard let server else { return }
        if plainAccepted || LocalAddress.isSafe(server) { return next() }
        field = nil
        afterPlain = next
        askPlain = true
    }

    private func signIn(as name: String, password: String) async {
        guard let server, !busy else { return }
        let from = step
        busy = true
        do {
            let result = try await AppGraph.shared.auth.anonymousClient(server).authenticate(username: name, password: password)
            busy = false
            finish(result)
        } catch {
            busy = false
            fail(from, error)
        }
    }

    /** Signed in: this page is done, and Kinema says welcome. */
    private func finish(_ result: AuthenticationResult) {
        guard let server else { return }
        let graph = AppGraph.shared
        field = nil
        graph.auth.signedIn(result, server: server, system: system)
        graph.ui.greeting = result.user.name
        Haptics.success()
        onDone()
    }

    #if DEBUG
    /** For CI's pictures: one of the steps, as if somebody had got there. */
    private func pose() async {
        guard let pose = ScreenshotDriver.signIn, prefillUrl.isEmpty else { return }
        address = pose.url
        username = pose.user
        if pose.step != "server" {
            find {
                switch pose.step {
                case "user": go(.user)
                case "password": go(.password)
                default: go(.code)
                }
                // The code comes from the server, too.
                if pose.step == "code" { try? await Task.sleep(nanoseconds: 3_000_000_000) }
                ScreenshotDriver.noteLoaded("signin")
            }
        } else {
            ScreenshotDriver.noteLoaded("signin")
        }
    }
    #endif
}

// ----------------------------------------------------------- the card's parts --

/**
 * Keeps what is in it while it is closed: a password manager fills in both
 * fields at once, and the keyboard can move on without going down.
 */
private struct Fold<Content: View>: View {
    let open: Bool
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(height: open ? nil : 0, alignment: .top)
            .clipped()
            .opacity(open ? 1 : 0)
            .allowsHitTesting(open)
            .accessibilityHidden(!open)
    }
}

private struct Question<Content: View>: View {
    @Environment(\.kinema) private var theme
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(KFont.titleLarge)
                .foregroundStyle(theme.colors.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .padding(20)
    }
}

/** A finished step: what it was answered with, and a tap to change it. */
private struct Settled: View {
    @Environment(\.kinema) private var theme
    let shown: Bool
    let text: String
    let hint: String
    let onChange: () -> Void

    var body: some View {
        let c = theme.colors
        Fold(open: shown) {
            VStack(spacing: 0) {
                Button {
                    Haptics.tap()
                    onChange()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(c.accent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(text)
                                .font(.body.weight(.semibold))
                                .foregroundStyle(c.ink)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            // Two lines, so "not encrypted" at its end is never cut off.
                            Text(hint)
                                .font(.footnote)
                                .foregroundStyle(c.ink3)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text("Change")
                            .font(KFont.labelLarge)
                            .foregroundStyle(c.accent)
                    }
                    .padding(.horizontal, 20)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                Rule()
            }
        }
    }
}

/** The box around a text field; nothing typed in it is corrected or capitalised. */
private struct Box<Content: View>: View {
    @Environment(\.kinema) private var theme
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 10) { content }
            .font(.body)
            .foregroundStyle(theme.colors.ink)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .padding(.horizontal, 16)
            .frame(minHeight: 50)
            .background(RoundedRectangle(cornerRadius: theme.radii.sm, style: .continuous).fill(theme.colors.sand))
    }
}

/** The one button that leads on; while it works it says at what. */
private struct Go: View {
    @Environment(\.kinema) private var theme
    let title: String
    var busy = false
    var doing = ""
    let action: () -> Void

    var body: some View {
        let c = theme.colors
        let shape = RoundedRectangle(cornerRadius: theme.radii.sm, style: .continuous)
        Button {
            Haptics.tap()
            action()
        } label: {
            HStack(spacing: 10) {
                if busy { ProgressView().tint(c.onAccent) }
                Text(busy ? doing : title)
            }
            .font(.headline)
            .foregroundStyle(c.onAccent)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 50)
            .background(shape.fill(c.accent))
            .contentShape(shape)
        }
        .buttonStyle(PressScaleStyle())
        .disabled(busy)
    }
}

private struct LinkButton: View {
    @Environment(\.kinema) private var theme
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(KFont.labelLarge)
                .foregroundStyle(theme.colors.accent)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
    }
}

/** A code from the server's Quick Connect, to approve on a device that is signed in. */
private struct SignInCode: View {
    @Environment(\.kinema) private var theme
    let server: URL
    let onSignedIn: (AuthenticationResult) -> Void
    let onPassword: () -> Void
    @State private var code: String?
    @State private var failed: String?
    @State private var turn = 0

    var body: some View {
        let c = theme.colors
        VStack(spacing: 14) {
            Text("Sign in with a code")
                .font(KFont.titleLarge)
                .foregroundStyle(c.ink)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            if let failed {
                Text(failed)
                    .font(KFont.bodyMedium)
                    .foregroundStyle(c.danger)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Go(title: "New code") { turn += 1 }
            } else {
                Group {
                    if let code {
                        Text(Self.show(code))
                            .font(.system(size: 44, weight: .bold, design: .rounded).monospacedDigit())
                            .kerning(5)
                            .foregroundStyle(c.accent)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .textSelection(.enabled)
                            .accessibilityLabel(code.map(String.init).joined(separator: " "))
                    } else {
                        ProgressView().tint(c.accent)
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: 76)
                Text("On a device that is signed in, open Quick Connect and type this. In Kinema it’s in Settings, under your account.")
                    .font(KFont.bodyMedium)
                    .foregroundStyle(c.ink2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            LinkButton("Use a password instead", action: onPassword)
        }
        .task(id: turn) { await run() }
        // An iPhone that goes to sleep would leave the other device waiting.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    /** "482 917" is easier to read and type than "482917". */
    private static func show(_ code: String) -> String {
        guard code.count == 6 else { return code }
        return "\(code.prefix(3)) \(code.suffix(3))"
    }

    /** Asks for a code, then every three seconds whether somebody approved it. */
    private func run() async {
        code = nil
        failed = nil
        let client = AppGraph.shared.auth.anonymousClient(server)
        do {
            let started = try await client.quickConnectInitiate()
            withAnimation(theme.ease) { code = started.code }
            var missed = 0
            while !Task.isCancelled {
                try await Task.sleep(nanoseconds: 3_000_000_000)
                do {
                    let state = try await client.quickConnectState(secret: started.secret)
                    missed = 0
                    guard state.authenticated else { continue }
                } catch JellyfinError.notFound {
                    return fail("The code ran out before it was used.")
                } catch let error where missed < 5 && !(error is CancellationError) {
                    // The connection may be gone for a moment.
                    missed += 1
                    continue
                }
                return onSignedIn(try await client.authenticate(quickConnectSecret: started.secret))
            }
        } catch {
            if !Task.isCancelled { fail(JellyfinError.from(error).localizedDescription) }
        }
    }

    private func fail(_ text: String) {
        withAnimation(theme.ease) { failed = text }
        UIAccessibility.post(notification: .announcement, argument: text)
    }
}
