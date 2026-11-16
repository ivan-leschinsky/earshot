import AppKit
import EarshotKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @AppStorage("settingsTab") private var tab = "general"

    var body: some View {
        TabView(selection: $tab) {
            Tab("Основные", systemImage: "gearshape", value: "general") { GeneralSettings() }
            Tab("Распознавание", systemImage: "waveform", value: "speech") { SpeechSettings() }
            Tab("Ассистент", systemImage: "sparkles", value: "assistant") { AssistantSettings() }
            Tab("Данные", systemImage: "externaldrive", value: "data") { DataSettings() }
        }
        .frame(width: 580, height: 560)
    }
}

private struct GeneralSettings: View {
    @AppStorage(DefaultsKey.microphoneEnabled) private var microphoneOn = true
    @AppStorage(DefaultsKey.microphoneUID) private var microphoneUID = ""
    @AppStorage(DefaultsKey.systemEnabled) private var systemOn = true
    @AppStorage(DefaultsKey.systemOnlyDuringCalls) private var systemOnlyDuringCalls = true
    @AppStorage(DefaultsKey.workdayStartHour) private var workdayStart = DefaultsValue.workdayStartHour
    @AppStorage(DefaultsKey.workdayEndHour) private var workdayEnd = DefaultsValue.workdayEndHour
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var devices = AudioDevices.inputs().filter { !$0.isBuiltIn }

    var body: some View {
        Form {
            Section {
                PermissionRow(source: .microphone)
                PermissionRow(source: .system)
            } header: {
                Text("Разрешения")
            } footer: {
                Text("Без них Earshot ничего не слышит. Звук не покидает Mac и не сохраняется.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Запускать при входе в систему", isOn: launchAtLogin)
                if loginStatus == .requiresApproval {
                    HStack {
                        Text("macOS ждёт подтверждения в «Объектах входа»").font(.caption)
                        Button("Открыть") { SMAppService.openSystemSettingsLoginItems() }.controlSize(.small)
                    }
                }
                if let loginError { Text(loginError).font(.caption).foregroundStyle(.red) }
            }
            Section("Что слушать") {
                Toggle("Микрофон", isOn: $microphoneOn)
                Picker("Устройство", selection: $microphoneUID) {
                    Text("Встроенный микрофон").tag("")
                    Text("Как в системе").tag("default")
                    if !devices.isEmpty { Divider() }
                    ForEach(devices) { Text($0.name).tag($0.uid) }
                }
                .disabled(!microphoneOn)
                Text(
                    "Постоянная запись с микрофона AirPods переключает их в режим гарнитуры и портит звук, поэтому по умолчанию слушаем встроенный."
                )
                .font(.caption).foregroundStyle(.secondary)
                Toggle("Системный звук (собеседники в звонках)", isOn: $systemOn)
                Toggle("Только во время звонков", isOn: $systemOnlyDuringCalls)
                    .disabled(!systemOn)
                Text("Системный звук распознаётся, только пока другое приложение держит микрофон (Zoom, Meet, Telegram, FaceTime). Видео и музыка в ленту не попадут. Вебинар, где вы только слушаете без микрофона, тоже не попадёт.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Рабочий день") {
                Picker("Начало", selection: $workdayStart) {
                    ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) }
                }
                Picker("Конец", selection: $workdayEnd) {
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
                case .notAsked: Button("Запросить") { model.requestPermission(source) }
                case .denied, .unknown: Button("Открыть настройки") { PrivacySettings.open(source) }
                }
            }
            .controlSize(.small)
        } label: {
            Label(source == .microphone ? "Микрофон" : "Запись системного звука", systemImage: source.symbol)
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
        case .granted: "Разрешено"
        case .denied: "Запрещено"
        case .notAsked: "Не запрошено"
        case .unknown: "Не удалось проверить"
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
                Toggle("Не распознавать тихую речь с микрофона", isOn: $micGate)
                Slider(value: $minMicLevel, in: -70 ... -25, step: 1) {
                    Text("Порог: \(Int(minMicLevel)) дБ")
                } minimumValueLabel: {
                    Text("тише").font(.caption)
                } maximumValueLabel: {
                    Text("громче").font(.caption)
                }
                .disabled(!micGate)
            } header: {
                Text("Громкость")
            } footer: {
                Text("Скажите что-нибудь обычным голосом: полоса должна уходить правее отметки. Фразы, которые тише порога, не распознаются: это далёкая или тихая речь, которую модель чаще всего слышит неверно и додумывает. Системный звук порог не режет.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if model.engine != .listening {
                Text("Уровни видны, пока Earshot слушает.").font(.caption).foregroundStyle(.secondary)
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
                    Text(EarshotPaths.models.path(percentEncoded: false))
                        .font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Button("Показать в Finder") { reveal(EarshotPaths.models) }.controlSize(.small)
                }
            } header: {
                Text("Модель распознавания")
            } footer: {
                Text("Модели скачиваются с HuggingFace один раз и дальше работают без сети.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Распознавание") {
                Picker("Язык", selection: $language) {
                    ForEach(LanguageHint.allCases) { Text($0.title).tag($0.rawValue) }
                }
                Slider(value: $threshold, in: 0.3...0.8, step: 0.05) {
                    Text("Порог речи")
                } minimumValueLabel: {
                    Text("чутко").font(.caption)
                } maximumValueLabel: {
                    Text("строго").font(.caption)
                }
                Slider(value: $silence, in: 0.4...2.0, step: 0.1) {
                    Text("Пауза конца фразы: \(silence, format: .number.precision(.fractionLength(1))) с")
                }
                Toggle("Скрывать эхо собеседника в микрофоне", isOn: $echoFilter)
                Text("Если звонок идёт через динамики, микрофон слышит собеседника второй раз. Такие повторы скрываются в ленте и не уходят ассистенту.")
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
        let isActive = selected == speech.rawValue
        let onDisk = speech.isDownloaded()
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: isActive ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(isActive ? Color.accentColor : .secondary)
                .font(.title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(speech.title).fontWeight(.medium)
                Text(speech.summary).font(.caption).foregroundStyle(.secondary)
                Text(onDisk ? "Скачана, \(speech.sizeOnDisk().formatted(.byteCount(style: .file)))" : "Не скачана, ~\(speech.downloadMB) МБ")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if let progress = model.downloads[speech] {
                ProgressView(value: progress).frame(width: 80)
            } else if onDisk {
                Button("Удалить", role: .destructive) { model.deleteFiles(of: speech) }
                    .disabled(isActive)
                    .help(isActive ? "Сначала выберите другую модель" : "Удалить файлы модели")
            } else {
                Button("Скачать") { model.download(speech) }
            }
            Button("Выбрать") { selected = speech.rawValue }
                .disabled(isActive)
        }
        .controlSize(.small)
    }
}

private struct AssistantSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(DefaultsKey.llmBaseURL) private var baseURL = DefaultsValue.llmBaseURL
    @AppStorage(DefaultsKey.llmModel) private var llmModel = ""
    @AppStorage(DefaultsKey.llmContextTokens) private var contextTokens = DefaultsValue.llmContextTokens
    @State private var apiKey = Keychain.read(Keychain.llmAPIKeyAccount) ?? ""
    @State private var models: [String] = []
    @State private var listError: String?
    @State private var check: (ok: Bool, text: String)?
    @State private var checking = false

    var body: some View {
        Form {
            Section {
                TextField("Эндпоинт", text: $baseURL, prompt: Text(DefaultsValue.llmBaseURL))
                if let host = remoteHost {
                    Label("Эндпоинт не на этом Mac: текст окна, о котором вы спрашиваете, уйдёт на \(host).",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                HStack {
                    Text("Готовые:").foregroundStyle(.secondary)
                    Button("Ollama") { baseURL = "http://localhost:11434/v1" }
                    Button("LM Studio") { baseURL = "http://localhost:1234/v1" }
                }
                .controlSize(.small)
                SecureField("API-ключ", text: $apiKey, prompt: Text("не нужен для Ollama и LM Studio"))
                    .onChange(of: apiKey) { _, key in Keychain.write(key, account: Keychain.llmAPIKeyAccount) }
                HStack {
                    TextField("Модель", text: $llmModel, prompt: Text("первая доступная"))
                    Menu("Модели") {
                        ForEach(models, id: \.self) { name in Button(name) { llmModel = name } }
                    }
                    .fixedSize()
                    .disabled(models.isEmpty)
                    Button("Обновить список", systemImage: "arrow.clockwise") { Task { await refresh() } }
                        .labelStyle(.iconOnly)
                }
                if let listError { Text(listError).font(.caption).foregroundStyle(.red) }
                Picker("Контекст модели", selection: $contextTokens) {
                    ForEach([4096, 8192, 16384, 32768, 65536, 131072], id: \.self) { Text("\($0 / 1024)K токенов").tag($0) }
                }
                Text("Сколько текста помещается в один запрос. Если окно длиннее, ассистент сначала сжимает его частями в заметки.")
                    .font(.caption).foregroundStyle(.secondary)
            } header: {
                Text("OpenAI-совместимый сервер")
            }
            Section {
                HStack {
                    Button("Проверить") { Task { await test() } }.disabled(checking)
                    if checking { ProgressView().controlSize(.small) }
                    if let check {
                        Label(check.text, systemImage: check.ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                            .foregroundStyle(check.ok ? .green : .red)
                            .lineLimit(2)
                    }
                }
                Text("Реплики уходят только на этот эндпоинт и только когда вы задаёте вопрос. С Ollama или LM Studio на этом Mac всё остаётся локально.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task(id: baseURL) { await refresh() }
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
            listError = "Список моделей: \(error.localizedDescription)"
        }
    }

    private func test() async {
        checking = true
        defer { checking = false }
        do {
            let endpoint = try await model.endpoint()
            let reply = try await LLMClient(endpoint: endpoint).complete([.user("Ответь одним словом: работает?")])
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
            Section("Реплики") {
                LabeledContent("Папка") {
                    Text(EarshotPaths.transcripts.path(percentEncoded: false))
                        .font(.caption.monospaced()).textSelection(.enabled).lineLimit(1).truncationMode(.middle)
                }
                LabeledContent("Занимают", value: size.formatted(.byteCount(style: .file)))
                Picker("Хранить", selection: $retention) {
                    Text("7 дней").tag(7)
                    Text("14 дней").tag(14)
                    Text("30 дней").tag(30)
                    Text("90 дней").tag(90)
                    Text("Год").tag(365)
                    Text("Всегда").tag(0)
                }
                HStack {
                    Button("Показать в Finder") { reveal(EarshotPaths.transcripts) }
                    Spacer()
                    Button("Удалить все реплики…", role: .destructive) { confirm = true }
                }
            }
            Section {
                Toggle("Сохранять звук фраз", isOn: $keepAudio)
                Picker("Хранить звук", selection: $audioRetention) {
                    Text("1 день").tag(1)
                    Text("7 дней").tag(7)
                    Text("30 дней").tag(30)
                    Text("Пока хранится текст").tag(0)
                }
                .disabled(!keepAudio)
                LabeledContent("Занимает", value: audioSize.formatted(.byteCount(style: .file)))
                HStack {
                    Button("Показать в Finder") { reveal(EarshotPaths.audio) }
                    Spacer()
                    Button("Удалить весь звук…", role: .destructive) { confirmAudio = true }
                        .disabled(audioSize == 0)
                }
            } header: {
                Text("Звук")
            } footer: {
                Text(keepAudio
                    ? "Сохраняется только звук фраз с речью, которые попали в ленту: AAC, около 4 КБ на секунду речи. Послушать можно кнопкой ▶ в ленте. Звук удаляется вместе со своей репликой и не хранится дольше текста."
                    : "Звук не сохраняется: на диск попадает только распознанный текст, по одному файлу JSONL на день.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Удалить весь сохранённый звук?", isPresented: $confirmAudio) {
            Button("Удалить", role: .destructive) {
                model.clips.deleteAll()
                audioSize = model.clips.sizeOnDisk()
            }
        } message: {
            Text("Текст реплик останется. Это нельзя отменить.")
        }
        .confirmationDialog("Удалить все реплики?", isPresented: $confirm) {
            Button("Удалить", role: .destructive) {
                Task {
                    await model.deleteAll()
                    size = await model.store.sizeOnDisk()
                    audioSize = model.clips.sizeOnDisk()
                }
            }
        } message: {
            Text("Вместе с текстом удалится и сохранённый звук. Это нельзя отменить.")
        }
        .task {
            size = await model.store.sizeOnDisk()
            audioSize = model.clips.sizeOnDisk()
        }
    }
}

private func reveal(_ folder: URL) {
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    NSWorkspace.shared.activateFileViewerSelecting([folder])
}
