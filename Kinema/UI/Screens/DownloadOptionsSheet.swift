import SwiftUI

/** Before downloading: the quality, with what each means, and the audio language where it matters. */
struct DownloadOptionsSheet: View {
    @Environment(\.kinema) private var theme
    let items: [Item]
    var replacing = false
    let onDone: () -> Void
    @State private var quality: DownloadQuality = AppGraph.shared.settings.settings.downloadQuality
    @State private var audio: String = AppGraph.shared.settings.settings.downloadAudioLanguage

    var body: some View {
        let c = theme.colors
        let runtime = items.reduce(0) { $0 + $1.runtime }
        let languages = DownloadAudio.languages(items)
        // The original file keeps every language; a copy the server makes (MKV and the like, or a lower quality) keeps one.
        let copies = items.filter { quality != .original || !($0.primarySource.map(StreamResolver.offlinePlayable) ?? false) }
        ScrollView {
        VStack(alignment: .leading, spacing: 14) {
            Text(items.count == 1 ? "Download “\(items[0].name)”" : "Download \(Format.count(items.count, "episode"))")
                .font(KFont.titleLarge)
                .foregroundStyle(c.ink)
                .lineLimit(2)
            VStack(spacing: 4) {
                ForEach(DownloadQuality.allCases, id: \.self) { option in
                    Button {
                        Haptics.select()
                        quality = option
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.label).font(KFont.titleSmall).foregroundStyle(c.ink)
                                Text(hint(option, runtime: runtime)).font(KFont.bodySmall).foregroundStyle(c.ink3)
                            }
                            Spacer()
                            Image(systemName: quality == option ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20))
                                .foregroundStyle(quality == option ? c.accent : c.ink4)
                        }
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: theme.radii.sm, style: .continuous).fill(quality == option ? c.glassStrong : .clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(PressableStyle())
                }
            }
            if languages.count > 1 && !copies.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Audio").font(KFont.titleSmall).foregroundStyle(c.ink)
                        Spacer()
                        Menu {
                            Picker("Audio", selection: $audio) {
                                Text("Usual language").tag("")
                                ForEach(languages, id: \.self) { code in
                                    Text(Format.languageName(code) ?? code).tag(code)
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(audio.isEmpty ? "Usual language" : Format.languageName(audio) ?? audio)
                                Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
                            }
                            .font(KFont.labelLarge)
                            .foregroundStyle(c.accent)
                        }
                    }
                    Text(copies.count == items.count
                         ? "The server repackages \(items.count == 1 ? "this file" : "these files") for iOS, and its copy keeps one language."
                         : "\(Format.count(copies.count, "file")) of these are repackaged by the server, keeping one language; the others keep them all.")
                        .font(KFont.bodySmall)
                        .foregroundStyle(c.ink3)
                }
                .padding(12)
                .background(RoundedRectangle(cornerRadius: theme.radii.sm, style: .continuous).fill(c.glassStrong))
            }
            WideButton(title: replacing ? "Download Again" : "Download", icon: "arrow.down.circle.fill", prominent: true) {
                let graph = AppGraph.shared
                if languages.count > 1 { graph.settings.update { $0.downloadAudioLanguage = audio } }
                if replacing { for item in items { graph.downloads.remove(item.id) } }
                graph.downloads.download(items, quality: quality, audioLanguage: audio)
                onDone()
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onAppear {
            // A language these files don't have falls back to the usual one.
            let languages = DownloadAudio.languages(items)
            if !audio.isEmpty && !languages.isEmpty && !languages.contains(where: { Languages.same($0, audio) }) { audio = "" }
        }
    }

    private func hint(_ option: DownloadQuality, runtime: Double) -> String {
        guard let bitrate = option.maxBitrate else {
            return "The file as it is (MKV and other formats are repackaged by the server, without losing quality)."
        }
        let bytes = Int64(Double(bitrate) / 8 * runtime)
        return runtime > 0 ? "Converted by the server · about \(Format.fileSize(bytes))" : "Converted by the server"
    }
}
