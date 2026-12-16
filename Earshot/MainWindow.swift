import AVFoundation
import AppKit
import EarshotKit
import SwiftUI

/// Main window: questions to the assistant and the feed of each day.
struct MainWindow: View {
    @Environment(AppModel.self) private var model
    @State private var days: [Date] = []

    var body: some View {
        @Bindable var model = model
        NavigationSplitView {
            List(selection: $model.page) {
                Label("Ask", systemImage: "sparkles").tag(AppModel.Page.ask)
                Section("Transcript") {
                    ForEach(days, id: \.self) { day in
                        Label(Self.title(of: day), systemImage: "calendar").tag(AppModel.Page.day(day))
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200)
        } detail: {
            switch model.page {
            case .day(let day): DayView(day: day).id(day)
            case .ask, nil: AskView()
            }
        }
        .task(id: model.today.count) { days = await model.days() }
    }

    static func title(of day: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(day) { return String(localized: "Today") }
        if calendar.isDateInYesterday(day) { return String(localized: "Yesterday") }
        return day.formatted(.dateTime.day().month(.wide).weekday(.abbreviated))
    }
}

/// Plays saved phrase audio, one clip at a time.
@MainActor @Observable
final class ClipPlayer: NSObject, AVAudioPlayerDelegate {
    private(set) var playingID: UUID?
    private var player: AVAudioPlayer?

    func toggle(_ utterance: Utterance, url: URL) {
        player?.stop()
        guard playingID != utterance.id else {
            playingID = nil
            return
        }
        player = try? AVAudioPlayer(contentsOf: url)
        player?.delegate = self
        playingID = player?.play() == true ? utterance.id : nil
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in self.playingID = nil }
    }
}

/// The feed of one day.
private struct DayView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(DefaultsKey.echoFilter) private var echoFilter = true
    let day: Date
    @State private var stored: [Utterance] = []
    @State private var storedNames = SpeakerNames()
    @State private var player = ClipPlayer()
    @State private var search = ""
    @State private var confirmDelete = false
    /// Rows picked with click, ⇧/⌘-click or ⌘A: copied, saved as one audio file or deleted together.
    @State private var selection = Set<UUID>()

    private var isToday: Bool { day == model.day }

    private var shown: [Utterance] {
        let all = isToday ? model.today : stored
        let visible = echoFilter ? EchoFilter.removingEchoes(all) : all
        return search.isEmpty ? visible : visible.filter { $0.text.localizedStandardContains(search) }
    }

    var body: some View {
        let items = shown
        ScrollViewReader { proxy in
            List(items, selection: $selection) { utterance in
                HStack(alignment: .firstTextBaseline) {
                    UtteranceRow(utterance: utterance, speaker: model.speakerName(utterance, names: isToday ? nil : storedNames))
                    if model.clips.exists(utterance) {
                        let playing = player.playingID == utterance.id
                        Button(playing ? "Stop" : "Play", systemImage: playing ? "stop.fill" : "play.fill") {
                            player.toggle(utterance, url: model.clips.url(for: utterance))
                        }
                        .labelStyle(.iconOnly)
                        .buttonStyle(.borderless)
                    }
                }
            }
            .contextMenu(forSelectionType: UUID.self) { ids in
                let picked = items.filter { ids.contains($0.id) }
                Button("Copy") { copyToPasteboard(picked.count == 1 ? picked[0].text : plainText(picked)) }
                Button("Save audio…") { saveAudio(picked) }
                    .disabled(!picked.contains(where: model.clips.exists))
                Button("Delete", role: .destructive) {
                    Task {
                        for utterance in picked { await model.delete(utterance) }
                        stored.removeAll { ids.contains($0.id) }
                    }
                }
            }
            .onCopyCommand {
                let picked = items.filter { selection.contains($0.id) }
                return picked.isEmpty ? [] : [NSItemProvider(object: plainText(picked) as NSString)]
            }
            .onChange(of: items.last?.id, initial: true) { _, last in
                if let last, search.isEmpty { proxy.scrollTo(last, anchor: .bottom) }
            }
        }
        .overlay {
            if items.isEmpty {
                ContentUnavailableView(
                    search.isEmpty ? "No lines" : "Nothing found", systemImage: "waveform",
                    description: Text(search.isEmpty ? "The text of what was said nearby will appear here." : ""))
            }
        }
        .searchable(text: $search, prompt: "Search lines")
        .navigationTitle(MainWindow.title(of: day))
        .navigationSubtitle("\(items.count) lines")
        .toolbar {
            let transcript = plainText(items)
            Button("Copy", systemImage: "doc.on.doc") { copyToPasteboard(transcript) }
                .help("Copy the day’s lines")
                .disabled(items.isEmpty)
            ShareLink(item: transcript).disabled(items.isEmpty)
            let picked = selection.isEmpty ? items : items.filter { selection.contains($0.id) }
            Button("Save audio", systemImage: "waveform.badge.plus") { saveAudio(picked) }
                .help(selection.isEmpty ? "Join the audio of all lines into one .m4a file" : "Join the audio of the selected lines into one .m4a file")
                .disabled(!picked.contains(where: model.clips.exists))
            Menu("Delete", systemImage: "trash") {
                if isToday {
                    Button("Forget the last 5 minutes") { Task { await model.forget(minutes: 5) } }
                    Button("Forget the last 30 minutes") { Task { await model.forget(minutes: 30) } }
                    Divider()
                }
                Button("Delete the whole day…", role: .destructive) { confirmDelete = true }
            }
        }
        .confirmationDialog("Delete all lines of this day?", isPresented: $confirmDelete) {
            Button("Delete", role: .destructive) {
                Task {
                    await model.deleteDay(day)
                    stored = []
                }
            }
        } message: {
            Text("This can’t be undone.")
        }
        .task {
            if !isToday {
                stored = await model.store.utterances(in: AppModel.interval(of: day))
                storedNames = SpeakerNames.load(day: day)
            }
        }
    }

    /// The feed as plain text, one phrase per line: "09:41 Name: text".
    private func plainText(_ items: [Utterance]) -> String {
        let names = isToday ? nil : storedNames
        return items.map { utterance in
            let time = utterance.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
            let speaker = model.speakerName(utterance, names: names).map { "\($0): " } ?? ""
            return "\(time) \(speaker)\(utterance.text)"
        }.joined(separator: "\n")
    }

    /// Asks where to save, then joins the saved sound of `picked` into one .m4a there.
    private func saveAudio(_ picked: [Utterance]) {
        guard let first = picked.first, let last = picked.last else { return }
        let time = Date.VerbatimFormatStyle(
            format: "\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased)).\(minute: .twoDigits)",
            timeZone: .current, calendar: .current)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Audio]
        panel.nameFieldStringValue =
            "Earshot \(SpeakerNames.dayName(day)) \(first.start.formatted(time))–\(last.end.formatted(time)).m4a"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let clips = model.clips
        Task {
            do {
                _ = try await Task.detached { try clips.merge(picked, to: url) }.value
                NSWorkspace.shared.activateFileViewerSelecting([url])
            } catch {
                NSAlert(error: error).runModal()
            }
        }
    }
}

func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

/// Questions about a time window and the assistant's answers.
private struct AskView: View {
    @Environment(AppModel.self) private var model
    // Read so the page redraws when the assistant changes in settings.
    @AppStorage(DefaultsKey.llmProvider) private var provider = ""
    @AppStorage(DefaultsKey.builtInModel) private var builtIn = ""
    @State private var question = ""
    @State private var window = TimeWindow.lastMinutes(30)
    @FocusState private var focused: Bool

    var body: some View {
        let _ = (provider, builtIn)
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(model.answers) { AnswerView(answer: $0) }
                }
                .padding()
            }
            .defaultScrollAnchor(.bottom)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .overlay {
                if model.answers.isEmpty {
                    ContentUnavailableView(
                        "Ask about your day", systemImage: "sparkles",
                        description: Text(
                            "The assistant answers from the lines of the chosen period. The text goes only to the assistant from settings."))
                }
            }
            Divider()
            if model.assistantReady { composer } else { AssistantSetup().padding() }
        }
        .navigationTitle("Ask")
        .toolbar {
            Button("Clear", systemImage: "eraser") { model.answers.removeAll() }
                .disabled(model.answers.isEmpty || model.isAsking)
        }
        .onAppear { focused = true }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Picker("Period", selection: $window) {
                    ForEach(TimeWindow.presets) { Text($0.title).tag($0) }
                }
                .fixedSize()
                Spacer()
                ForEach(AppModel.templates) { template in
                    Button(template.title) { model.ask(template.question, window: window) }
                }
            }
            .disabled(model.isAsking)
            HStack(alignment: .bottom) {
                TextField("A question about this period…", text: $question, axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onSubmit(send)
                if model.isAsking {
                    Button("Stop", systemImage: "stop.fill") { model.stopAsking() }
                } else {
                    Button("Ask", systemImage: "arrow.up", action: send)
                        .keyboardShortcut(.return, modifiers: .command)
                        .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        .padding()
    }

    private func send() {
        guard !model.isAsking else { return }
        model.ask(question, window: window)
        question = ""
    }
}

/// In place of the question field until the built-in assistant has its model.
private struct AssistantSetup: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openSettings) private var openSettings
    @AppStorage(DefaultsKey.builtInModel) private var selected = BuiltInModel.recommended.rawValue

    var body: some View {
        let assistant = BuiltInModel(rawValue: selected) ?? .recommended
        VStack(alignment: .leading, spacing: 8) {
            Text("Download the assistant to ask questions").font(.headline)
            Text("\(assistant.title) works on this Mac without a network. One download of \(Text(Int64(assistant.downloadMB) * 1_000_000, format: .byteCount(style: .file))).")
                .foregroundStyle(.secondary)
            HStack {
                if let progress = model.assistantDownloads[assistant] {
                    ProgressView(value: progress).frame(maxWidth: 260)
                    Text(progress, format: .percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(.secondary)
                    Button("Cancel") { model.cancelDownload(assistant) }
                } else {
                    Button("Download") { model.download(assistant) }.buttonStyle(.borderedProminent)
                    Button("Other options…") {
                        UserDefaults.standard.set("assistant", forKey: "settingsTab")
                        openSettings()
                    }
                }
            }
            if let error = model.assistantDownloadError { Text(error).font(.caption).foregroundStyle(.red) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct AnswerView: View {
    let answer: AppModel.Answer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(answer.question).font(.headline).textSelection(.enabled)
                Spacer()
                Text(answer.window).font(.caption).foregroundStyle(.secondary)
                if !answer.text.isEmpty, answer.status == nil {
                    let text = "\(answer.question)\n\n\(answer.text)"
                    Button("Copy", systemImage: "doc.on.doc") { copyToPasteboard(text) }
                        .help("Copy the answer")
                    ShareLink(item: text)
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.borderless)
            if !answer.text.isEmpty {
                Text(Self.markdown(answer.text)).textSelection(.enabled)
            }
            if let status = answer.status {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(status).foregroundStyle(.secondary)
                }
            }
            if let error = answer.error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.red).textSelection(.enabled)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: .rect(cornerRadius: 10))
    }

    static func markdown(_ text: String) -> AttributedString {
        // Inline markdown only, so list markers are drawn here.
        let text = text.replacing(/(?m)^(\s*)[*-]\s+/) { "\($0.output.1)• " }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
