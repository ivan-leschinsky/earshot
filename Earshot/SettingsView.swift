import AppKit
import EarshotKit
import ServiceManagement
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @AppStorage("settingsTab") private var tab = "general"

    var body: some View {
        TabView(selection: $tab) {
            Tab("General", systemImage: "gearshape", value: "general") { GeneralSettings() }
            Tab("Recognition", systemImage: "waveform", value: "speech") { SpeechSettings() }
            Tab("Speakers", systemImage: "person.2", value: "speakers") { SpeakerSettings() }
            Tab("Assistant", systemImage: "sparkles", value: "assistant") { AssistantSettings() }
            Tab("Data", systemImage: "externaldrive", value: "data") { DataSettings() }
        }
        .frame(width: 580, height: 560)
    }
}

private struct GeneralSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(DefaultsKey.microphoneEnabled) private var microphoneOn = true
    @AppStorage(DefaultsKey.microphoneUID) private var microphoneUID = ""
    @AppStorage(DefaultsKey.systemEnabled) private var systemOn = true
    @AppStorage(DefaultsKey.systemOnlyDuringCalls) private var systemOnlyDuringCalls = true
    @AppStorage(DefaultsKey.workdayStartHour) private var workdayStart = DefaultsValue.workdayStartHour
    @AppStorage(DefaultsKey.workdayEndHour) private var workdayEnd = DefaultsValue.workdayEndHour
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var language = AppLanguage.chosen
    /// What the running app was launched with.
    private let launchLanguage = AppLanguage.atLaunch
    @State private var devices = AudioDevices.inputs().filter { !$0.isBuiltIn }

    var body: some View {
        Form {
            Section {
                PermissionRow(source: .microphone)
                PermissionRow(source: .system)
            } header: {
                Text("Permissions")
            } footer: {
                Text("Earshot hears nothing without them. Sound never leaves this Mac, and is saved only if you turn that on in Data.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Picker("App language", selection: $language) {
                    Text("Same as the system").tag(AppLanguage?.none)
                    Text(verbatim: "English").tag(AppLanguage?.some(.en))
                    Text(verbatim: "Русский").tag(AppLanguage?.some(.ru))
                }
                .onChange(of: language) { _, new in AppLanguage.chosen = new }
                if language != launchLanguage {
                    HStack {
                        Text("The language changes after a restart.").font(.caption).foregroundStyle(.secondary)
                        Button("Restart Earshot") { relaunch() }.controlSize(.small)
                    }
                }
                Toggle("Open at login", isOn: launchAtLogin)
                if loginStatus == .requiresApproval {
                    HStack {
                        Text("macOS is waiting for your approval in Login Items").font(.caption)
                        Button("Open") { SMAppService.openSystemSettingsLoginItems() }.controlSize(.small)
                    }
                }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
            }
            if let updater = model.updater { UpdateSettings(updater: updater) }
            Section("What to listen to") {
                Toggle("Microphone", isOn: $microphoneOn)
                Picker("Device", selection: $microphoneUID) {
                    Text("Built-in microphone").tag("")
                    Text("Same as the system").tag("default")
                    if !devices.isEmpty { Divider() }
                    ForEach(devices) { Text($0.name).tag($0.uid) }
                }
                .disabled(!microphoneOn)
                Text(
                    "Listening through AirPods all the time switches them to headset mode and ruins their sound, so the built-in microphone is the default."
                )
                .font(.caption).foregroundStyle(.secondary)
                Toggle("System audio (the other side of calls)", isOn: $systemOn)
                Toggle("Only during calls", isOn: $systemOnlyDuringCalls)
                    .disabled(!systemOn)
                Text("System audio is transcribed only while another app holds the microphone (Zoom, Meet, Telegram, FaceTime). Videos and music stay out of the transcript. So does a webinar where you only listen, with no microphone.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Workday") {
                Picker("Start", selection: $workdayStart) {
                    ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
                }
                Picker("End", selection: $workdayEnd) {
                    ForEach(1...24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
                }
            }
        }
        .formStyle(.grouped)
    }

    private var launchAtLogin: Binding<Bool> {
        Binding {
            loginStatus == .enabled || loginStatus == .requiresApproval
        } set: { on in
            do {
                if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                loginError = nil
            } catch {
                loginError = error.localizedDescription
            }
            loginStatus = SMAppService.mainApp.status
        }
    }
}

/// Only in builds from the releases page: they carry the update feed (ADR-0019).
private struct UpdateSettings: View {
    let updater: Updater
    @State private var automatic = false

    var body: some View {
        Section("Updates") {
            Toggle("Check for updates every day", isOn: $automatic)
                .onChange(of: automatic) { _, on in updater.checksAutomatically = on }
            LabeledContent("Version \(Updater.version)") {
                Button("Check for Updates…") { updater.check() }.controlSize(.small)
            }
        }
        .onAppear { automatic = updater.checksAutomatically }
    }
}

/// Access to one source: state at a glance and the one button that fixes it.
private struct PermissionRow: View {
    @Environment(AppModel.self) private var model
    let source: Source

    var body: some View {
        let state = model.permissions[source] ?? Permissions.state(source)
        LabeledContent {
            HStack(spacing: 10) {
                Label(Self.title(state), systemImage: Self.symbol(state))
                    .foregroundStyle(Self.color(state))
                switch state {
                case .granted: EmptyView()
                case .notAsked: Button("Ask for access") { model.requestPermission(source) }
                case .denied, .unknown: Button("Open settings") { PrivacySettings.open(source) }
                }
            }
            .controlSize(.small)
        } label: {
            Label(source == .microphone ? "Microphone" : "System audio recording", systemImage: source.symbol)
        }
        // Access can change in System Settings at any time; poll while this row is on screen.
        .task {
            while !Task.isCancelled {
                model.refreshPermissions()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    static func title(_ state: PermissionState) -> String {
        switch state {
        case .granted: String(localized: "Allowed")
        case .denied: String(localized: "Denied")
        case .notAsked: String(localized: "Not asked")
        case .unknown: String(localized: "Could not check")
        }
    }

    static func symbol(_ state: PermissionState) -> String {
        switch state {
        case .granted: "checkmark.circle.fill"
        case .denied: "xmark.octagon.fill"
        case .notAsked: "questionmark.circle.fill"
        case .unknown: "questionmark.circle"
        }
    }

    static func color(_ state: PermissionState) -> Color {
        switch state {
        case .granted: .green
        case .denied: .red
        case .notAsked: .orange
        case .unknown: .secondary
        }
    }
}

private struct SpeechSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(DefaultsKey.speechModel) private var selected = SpeechModel.default.rawValue
    @AppStorage(DefaultsKey.language) private var language = LanguageHint.auto.rawValue
    @AppStorage(DefaultsKey.vadThreshold) private var threshold = DefaultsValue.vadThreshold
    @AppStorage(DefaultsKey.silenceSeconds) private var silence = DefaultsValue.silenceSeconds
    @AppStorage(DefaultsKey.echoFilter) private var echoFilter = true
    @AppStorage(DefaultsKey.micGate) private var micGate = true
    @AppStorage(DefaultsKey.minMicLevel) private var minMicLevel = DefaultsValue.minMicLevel

    var body: some View {
        Form {
            Section {
                LabeledContent(model.microphoneName ?? Source.microphone.title) {
                    LevelMeter(source: .microphone, threshold: micGate ? minMicLevel : nil, showsValue: true)
                        .frame(width: 260)
                }
                LabeledContent(Source.system.title) {
                    LevelMeter(source: .system, showsValue: true).frame(width: 260)
                }
                Toggle("Ignore quiet speech from the microphone", isOn: $micGate)
                Slider(value: $minMicLevel, in: -70 ... -25, step: 1) {
                    Text("Threshold: \(Int(minMicLevel)) dB")
                } minimumValueLabel: {
                    Text("quieter").font(.caption)
                } maximumValueLabel: {
                    Text("louder").font(.caption)
                }
                .disabled(!micGate)
            } header: {
                Text("Loudness")
            } footer: {
                Text("Say something in your normal voice: the bar should go past the mark. Phrases quieter than the threshold are ignored: far or quiet speech is mostly misheard and made up by the model. The threshold does not apply to system audio.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach(SpeechModel.allCases) { ModelRow(speech: $0, selected: $selected) }
                if case .loading(let text, let progress) = model.engine {
                    VStack(alignment: .leading) {
                        Text(text).font(.caption)
                        ProgressView(value: progress)
                    }
                }
                if let error = model.downloadError { Text(error).font(.caption).foregroundStyle(.red) }
                HStack {
                    Text(EarshotPaths.models.path(percentEncoded: false).abbreviatingWithTildeInPath)
                        .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Show in Finder") { reveal(EarshotPaths.models) }.controlSize(.small)
                }
            } header: {
                Text("Speech model")
            } footer: {
                Text("Models are downloaded from Hugging Face once, then work offline.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Recognition") {
                // Each model has its own languages; one it doesn't know shows as automatic, which is how it is used.
                let speechModel = SpeechModel(rawValue: selected) ?? .default
                Picker("Language", selection: Binding {
                    speechModel.supported(LanguageHint(rawValue: language))
                } set: {
                    language = $0.rawValue
                }) {
                    ForEach(speechModel.languageHints) { hint in
                        Text(hint.title).tag(hint)
                        if hint == .auto { Divider() }
                    }
                }
                Slider(value: $threshold, in: 0.3...0.8, step: 0.05) {
                    Text("Speech threshold")
                } minimumValueLabel: {
                    Text("sensitive").font(.caption)
                } maximumValueLabel: {
                    Text("strict").font(.caption)
                }
                Slider(value: $silence, in: 0.4...2.0, step: 0.1) {
                    Text("Pause that ends a phrase: \(silence, format: .number.precision(.fractionLength(1))) s")
                }
                Toggle("Hide the echo of the other side in the microphone", isOn: $echoFilter)
                Text("When a call plays through the speakers, the microphone hears the other side again. Such repeats are hidden from the transcript and are not sent to the assistant.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct ModelRow: View {
    @Environment(AppModel.self) private var model
    let speech: SpeechModel
    @Binding var selected: String

    var body: some View {
        let _ = model.modelsVersion
        DownloadableRow(
            title: speech.title, summary: speech.summary, isActive: selected == speech.rawValue,
            size: speech.isDownloaded() ? speech.sizeOnDisk() : nil, downloadMB: speech.downloadMB,
            progress: model.downloads[speech], download: { model.download(speech) }, cancel: nil,
            delete: { model.deleteFiles(of: speech) }, use: { selected = speech.rawValue })
    }
}

private struct AssistantModelRow: View {
    @Environment(AppModel.self) private var model
    let assistant: BuiltInModel
    @Binding var selected: String

    var body: some View {
        let _ = model.modelsVersion
        DownloadableRow(
            title: assistant.title, summary: assistant.summary, isActive: selected == assistant.rawValue,
            size: assistant.isDownloaded() ? assistant.sizeOnDisk() : nil, downloadMB: assistant.downloadMB,
            progress: model.assistantDownloads[assistant], download: { model.download(assistant) },
            cancel: { model.cancelDownload(assistant) }, delete: { model.deleteFile(of: assistant) },
            use: { selected = assistant.rawValue })
    }
}

/// A model that can be downloaded, chosen and deleted.
private struct DownloadableRow: View {
    let title: String
    let summary: String
    let isActive: Bool
    /// nil when it isn't on disk.
    let size: Int64?
    let downloadMB: Int
    let progress: Double?
    let download: () -> Void
    let cancel: (() -> Void)?
    let delete: () -> Void
    let use: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isActive ? Color.accentColor : .secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(summary).font(.caption).foregroundStyle(.secondary)
                Group {
                    if let size {
                        Text("Downloaded, \(size.formatted(.byteCount(style: .file)))")
                    } else {
                        Text("Not downloaded, ~\(downloadMB) MB")
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let progress {
                ProgressView(value: progress).frame(width: 80)
                if let cancel { Button("Cancel", action: cancel) }
            } else if size != nil {
                Button("Delete", role: .destructive, action: delete)
                    .disabled(isActive)
                    .help(isActive ? "Choose another model first" : "Delete the model’s files")
            } else {
                Button("Download", action: download)
            }
            Button("Use", action: use).disabled(isActive)
        }
        .controlSize(.small)
    }
}

private struct SpeakerSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(DefaultsKey.speakersEnabled) private var enabled = true
    @AppStorage(DefaultsKey.speakerThreshold) private var threshold = DefaultsValue.speakerThreshold
    @AppStorage(DefaultsKey.ownerNames) private var ownerNames = ""
    @AppStorage(DefaultsKey.autoSpeakerNames) private var autoNames = true
    @AppStorage(DefaultsKey.ownerVoice) private var ownerVoice: Data?

    var body: some View {
        Form {
            Section {
                Toggle("Tell speakers apart", isOn: $enabled)
                Slider(value: $threshold, in: 0.25...0.6, step: 0.05) {
                    Text("Voice similarity")
                } minimumValueLabel: {
                    Text("stricter").font(.caption)
                } maximumValueLabel: {
                    Text("looser").font(.caption)
                }
                .disabled(!enabled)
            } footer: {
                Text("Voices in a call are labelled “Speaker 1, 2…”, and people near you “Nearby 1, 2…” once your own voice is recorded. If one person is split into several labels, move towards “looser”; if different people share one label, towards “stricter”. All of it is computed on this Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("You") {
                TextField("My name", text: $ownerNames, prompt: Text("Alex, Alexander"))
                LabeledContent("Voice sample") {
                    HStack {
                        if let progress = model.voiceRecording {
                            ProgressView(value: progress).frame(width: 120)
                            Text("Speak…").foregroundStyle(.secondary)
                        } else {
                            Text(ownerVoice == nil ? "not recorded" : "recorded").foregroundStyle(.secondary)
                            Button(ownerVoice == nil ? "Record (8 s)" : "Record again") { model.recordOwnerVoice() }
                            if ownerVoice != nil {
                                Button("Delete", role: .destructive) { model.forgetOwnerVoice() }
                            }
                        }
                    }
                    .controlSize(.small)
                }
                .disabled(!enabled)
                if let error = model.voiceError { Text(error).font(.caption).foregroundStyle(.red) }
                Text("Press Record and speak in your normal voice for 8 seconds, for example about what you did today. The sample lets Earshot tell you from other people near the microphone. The name helps the assistant know who “Me” is and not mix you up with others.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Guess speakers’ names automatically", isOn: $autoNames)
                    .disabled(!enabled)
                let labels = model.todayLabels
                if labels.isEmpty {
                    Text("No other voices today yet.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(labels, id: \.self) { label in
                    SpeakerNameRow(label: label)
                }
            } header: {
                Text("Names today")
            } footer: {
                Text("From time to time the assistant reads the latest lines and names the labels when people address each other by name. The text goes only to the assistant from settings. It never changes a name you typed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct SpeakerNameRow: View {
    @Environment(AppModel.self) private var model
    let label: String
    @State private var name = ""

    var body: some View {
        let entry = model.speakerNames.entries[label]
        LabeledContent(SpeakerLabel.title(label)) {
            HStack {
                TextField("Name", text: $name, prompt: Text(entry?.name ?? String(localized: "unknown")))
                    .labelsHidden()
                    .onSubmit { model.rename(label, to: name) }
                if let entry, !entry.manual {
                    Text("guessed").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { name = entry?.manual == true ? entry?.name ?? "" : "" }
    }
}

private struct AssistantSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(DefaultsKey.llmProvider) private var provider = AssistantProvider.builtIn.rawValue
    @AppStorage(DefaultsKey.builtInModel) private var builtIn = BuiltInModel.recommended.rawValue
    @AppStorage(DefaultsKey.llmBaseURL) private var baseURL = DefaultsValue.llmBaseURL
    @AppStorage(DefaultsKey.llmModel) private var llmModel = ""
    @AppStorage(DefaultsKey.llmContextTokens) private var contextTokens = DefaultsValue.llmContextTokens
    @State private var apiKey = Keychain.read(Keychain.llmAPIKeyAccount) ?? ""
    @State private var models: [String] = []
    @State private var listError: String?
    @State private var check: (ok: Bool, text: String)?
    @State private var checking = false
    @AppStorage(DefaultsKey.workdaySummary) private var workdaySummary = true
    @AppStorage(DefaultsKey.workdayEndHour) private var workdayEnd = DefaultsValue.workdayEndHour
    @State private var notifications: UNAuthorizationStatus?

    var body: some View {
        let isBuiltIn = provider == AssistantProvider.builtIn.rawValue
        Form {
            Section {
                Picker("Assistant", selection: $provider) {
                    Text("Built-in").tag(AssistantProvider.builtIn.rawValue)
                    Text("Your own server").tag(AssistantProvider.server.rawValue)
                }
                .pickerStyle(.segmented)
            }
            if isBuiltIn {
                Section {
                    ForEach(BuiltInModel.allCases) { AssistantModelRow(assistant: $0, selected: $builtIn) }
                    if let error = model.assistantDownloadError { Text(error).font(.caption).foregroundStyle(.red) }
                } header: {
                    Text("Model")
                } footer: {
                    Text("Works on this Mac without a network: your conversations go nowhere. The model is in memory only while it answers and two minutes after.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            } else {
                Section {
                    TextField("Endpoint", text: $baseURL, prompt: Text(DefaultsValue.llmBaseURL))
                    if let host = remoteHost {
                        Label("The endpoint is not on this Mac: the text of your conversations will be sent to \(host).",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                    HStack {
                        Text("Presets:").foregroundStyle(.secondary)
                        Button("Ollama") { baseURL = "http://localhost:11434/v1" }
                        Button("LM Studio") { baseURL = "http://localhost:1234/v1" }
                    }
                    .controlSize(.small)
                    SecureField("API key", text: $apiKey, prompt: Text("not needed for Ollama and LM Studio"))
                        .onChange(of: apiKey) { _, key in Keychain.write(key, account: Keychain.llmAPIKeyAccount) }
                    HStack {
                        TextField("Model", text: $llmModel, prompt: Text("the first available"))
                        Menu("Models") {
                            ForEach(models, id: \.self) { name in Button(name) { llmModel = name } }
                        }
                        .fixedSize()
                        .disabled(models.isEmpty)
                        Button("Refresh the list", systemImage: "arrow.clockwise") { Task { await refresh() } }
                            .labelStyle(.iconOnly)
                    }
                    if let listError { Text(listError).font(.caption).foregroundStyle(.red) }
                    Picker("Model context", selection: $contextTokens) {
                        Text("8K: fast, ~4 GB").tag(8192)
                        Text("16K: ~5 GB").tag(16384)
                        Text("32K: ~7.5 GB, recommended").tag(32768)
                        Text("64K: ~12 GB, slower").tag(65536)
                        Text("128K: ~20 GB, slow").tag(131072)
                    }
                    Text("How much text fits in one request: 30 minutes of talk are about 14K tokens. If the period is longer, the assistant first condenses it into notes, part by part. Memory is given for qwen3:4b in Ollama: Earshot sets this size there by itself.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: {
                    Text("OpenAI-compatible server")
                }
            }
            Section {
                HStack {
                    Button("Test") { Task { await test() } }.disabled(checking || !model.assistantReady)
                    if checking { ProgressView().controlSize(.small) }
                    if let check {
                        Label(check.text, systemImage: check.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(check.ok ? .green : .red)
                            .lineLimit(2)
                    }
                }
                if !isBuiltIn { Text("Text goes only to this endpoint: when you ask a question, for the workday summary, and while speakers’ names are guessed. With Ollama or LM Studio on this Mac everything stays local.")
                    .font(.caption).foregroundStyle(.secondary) }
            }
            Section {
                Toggle("Workday summary at \(String(format: "%02d:00", workdayEnd % 24))", isOn: $workdaySummary)
                if workdaySummary, notifications == .denied {
                    HStack {
                        Text("Notifications for Earshot are off in System Settings.").font(.caption).foregroundStyle(.red)
                        Button("Open settings") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=one.vano.Earshot")!)
                        }
                        .controlSize(.small)
                    }
                }
                Text("At the end of the workday (set in General) the assistant writes a summary and sends a notification; a click opens the answer. If the Mac was asleep, the summary comes after it wakes up that day.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task(id: workdaySummary) { notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
        .task(id: provider + baseURL) { if provider == AssistantProvider.server.rawValue { await refresh() } }
        .onChange(of: provider + builtIn) { check = nil }
    }

    /// Host of the endpoint when it is outside this Mac and the local network (ADR-0008).
    private var remoteHost: String? {
        guard let host = URL(string: baseURL)?.host()?.lowercased() else { return nil }
        let local = ["localhost", "127.0.0.1", "::1"].contains(host) || host.hasSuffix(".local")
        return local ? nil : host
    }

    private func refresh() async {
        guard let url = URL(string: baseURL), url.host() != nil else { return }
        do {
            models = try await LLMClient(endpoint: LLMEndpoint(baseURL: url, model: "", apiKey: apiKey)).listModels()
            listError = nil
        } catch {
            models = []
            listError = String(localized: "Model list: \(error.localizedDescription)")
        }
    }

    private func test() async {
        checking = true
        defer { checking = false }
        do {
            let endpoint = try await model.endpoint()
            let reply = try await LLMClient(endpoint: endpoint).complete([.user(String(localized: "Answer in one word: does it work?"))])
            check = (true, "\(endpoint.model): \(reply.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))")
        } catch {
            check = (false, error.localizedDescription)
        }
    }
}

private struct DataSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(DefaultsKey.retentionDays) private var retention = DefaultsValue.retentionDays
    @AppStorage(DefaultsKey.keepAudio) private var keepAudio = false
    @AppStorage(DefaultsKey.audioRetentionDays) private var audioRetention = DefaultsValue.audioRetentionDays
    @State private var size: Int64 = 0
    @State private var audioSize: Int64 = 0
    @State private var confirm = false
    @State private var confirmAudio = false

    var body: some View {
        Form {
            Section("Transcript") {
                LabeledContent("Folder") {
                    Text(EarshotPaths.transcripts.path(percentEncoded: false).abbreviatingWithTildeInPath)
                        .font(.caption.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                }
                LabeledContent("Size", value: size.formatted(.byteCount(style: .file)))
                Picker("Keep for", selection: $retention) {
                    Text("7 days").tag(7)
                    Text("14 days").tag(14)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                    Text("A year").tag(365)
                    Text("Forever").tag(0)
                }
                HStack {
                    Button("Show in Finder") { reveal(EarshotPaths.transcripts) }
                    Spacer()
                    Button("Delete all lines…", role: .destructive) { confirm = true }
                }
            }
            Section {
                Toggle("Keep the audio of phrases", isOn: $keepAudio)
                Picker("Keep audio for", selection: $audioRetention) {
                    Text("1 day").tag(1)
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("As long as the text").tag(0)
                }
                .disabled(!keepAudio)
                LabeledContent("Size", value: audioSize.formatted(.byteCount(style: .file)))
                HStack {
                    Button("Show in Finder") { reveal(EarshotPaths.audio) }
                    Spacer()
                    Button("Delete all audio…", role: .destructive) { confirmAudio = true }
                        .disabled(audioSize == 0)
                }
            } header: {
                Text("Audio")
            } footer: {
                Text(keepAudio
                    ? "Only the audio of phrases that made it into the transcript is kept: AAC 48 kHz, about 8 KB per second of speech. Play it with ▶ in the transcript. Audio is deleted with its line and never kept longer than the text."
                    : "Audio is not saved: only the recognized text goes to disk, one JSONL file per day.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Delete all saved audio?", isPresented: $confirmAudio) {
            Button("Delete", role: .destructive) {
                model.clips.deleteAll()
                audioSize = model.clips.sizeOnDisk()
            }
        } message: {
            Text("The text stays. This can’t be undone.")
        }
        .confirmationDialog("Delete all lines?", isPresented: $confirm) {
            Button("Delete", role: .destructive) {
                Task {
                    await model.deleteAll()
                    size = await model.store.sizeOnDisk()
                    audioSize = model.clips.sizeOnDisk()
                }
            }
        } message: {
            Text("Saved audio, voices and names are deleted with the text. This can’t be undone.")
        }
        .task {
            size = await model.store.sizeOnDisk()
            audioSize = model.clips.sizeOnDisk()
        }
    }
}

/// Starts a new copy of the app, then quits this one.
@MainActor private func relaunch() {
    let configuration = NSWorkspace.OpenConfiguration()
    configuration.createsNewApplicationInstance = true
    NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { app, _ in
        guard app != nil else { return }
        Task { @MainActor in NSApp.terminate(nil) }
    }
}

private func reveal(_ folder: URL) {
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    NSWorkspace.shared.activateFileViewerSelecting([folder])
}

extension String {
    /// "~/Library/…" instead of the full home path.
    var abbreviatingWithTildeInPath: String { (self as NSString).abbreviatingWithTildeInPath }
}
