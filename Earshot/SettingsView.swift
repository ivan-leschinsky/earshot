import AppKit
import EarshotKit
import ServiceManagement
import SwiftUI
import UserNotifications

struct SettingsView: View {
    @AppStorage("settingsTab") private var tab = "general"

    var body: some View {
        TabView(selection: $tab) {
            Tab("Основные", systemImage: "gearshape", value: "general") { GeneralSettings() }
            Tab("Распознавание", systemImage: "waveform", value: "speech") { SpeechSettings() }
            Tab("Говорящие", systemImage: "person.2", value: "speakers") { SpeakerSettings() }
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
                Toggle("Различать говорящих", isOn: $enabled)
                Slider(value: $threshold, in: 0.25...0.6, step: 0.05) {
                    Text("Похожесть голосов")
                } minimumValueLabel: {
                    Text("строже").font(.caption)
                } maximumValueLabel: {
                    Text("мягче").font(.caption)
                }
                .disabled(!enabled)
            } footer: {
                Text("Голоса из звонка получают метки «Собеседник 1, 2…», голоса людей рядом «Рядом 1, 2…», если записан ваш голос. Если один человек дробится на несколько меток, сдвиньте к «мягче», если разные люди сливаются в одну, к «строже». Всё считается на этом Mac.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Вы") {
                TextField("Моё имя", text: $ownerNames, prompt: Text("Иван, Ваня, Ivan"))
                LabeledContent("Образец голоса") {
                    HStack {
                        if let progress = model.voiceRecording {
                            ProgressView(value: progress).frame(width: 120)
                            Text("Говорите…").foregroundStyle(.secondary)
                        } else {
                            Text(ownerVoice == nil ? "не записан" : "записан").foregroundStyle(.secondary)
                            Button(ownerVoice == nil ? "Записать (8 с)" : "Перезаписать") { model.recordOwnerVoice() }
                            if ownerVoice != nil {
                                Button("Удалить", role: .destructive) { model.forgetOwnerVoice() }
                            }
                        }
                    }
                    .controlSize(.small)
                }
                .disabled(!enabled)
                if let error = model.voiceError { Text(error).font(.caption).foregroundStyle(.red) }
                Text("Нажмите «Записать» и 8 секунд говорите обычным голосом, например расскажите, что делали сегодня. По образцу Earshot отличает вас от других людей рядом с микрофоном. Имя помогает ассистенту понять, кто «Я», и не путать вас с другими.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Определять имена говорящих автоматически", isOn: $autoNames)
                    .disabled(!enabled)
                let labels = model.todayLabels
                if labels.isEmpty {
                    Text("Сегодня других голосов ещё не было.").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(labels, id: \.self) { label in
                    SpeakerNameRow(label: label)
                }
            } header: {
                Text("Имена сегодня")
            } footer: {
                Text("Ассистент время от времени читает последние реплики и подписывает метки именами, если люди обращаются друг к другу по имени. Текст уходит на эндпоинт ассистента. Имя, которое вы ввели сами, он не меняет.")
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
        LabeledContent(label) {
            HStack {
                TextField("Имя", text: $name, prompt: Text(entry?.name ?? "неизвестно"))
                    .labelsHidden()
                    .onSubmit { model.rename(label, to: name) }
                if let entry, !entry.manual {
                    Text("угадано").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .onAppear { name = entry?.manual == true ? entry?.name ?? "" : "" }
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
    @AppStorage(DefaultsKey.workdaySummary) private var workdaySummary = true
    @AppStorage(DefaultsKey.workdayEndHour) private var workdayEnd = DefaultsValue.workdayEndHour
    @State private var notifications: UNAuthorizationStatus?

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
                    Text("8K: быстро, ~4 ГБ").tag(8192)
                    Text("16K: ~5 ГБ").tag(16384)
                    Text("32K: ~7.5 ГБ, рекомендуется").tag(32768)
                    Text("64K: ~12 ГБ, медленнее").tag(65536)
                    Text("128K: ~20 ГБ, медленно").tag(131072)
                }
                Text("Сколько текста помещается в один запрос: 30 минут разговора это около 14K токенов. Если окно длиннее, ассистент сначала сжимает его частями в заметки. Память указана для qwen3:4b в Ollama: Earshot сам задаёт ей этот размер.")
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
            Section {
                Toggle("Саммари рабочего дня в \(String(format: "%02d:00", workdayEnd % 24))", isOn: $workdaySummary)
                if workdaySummary, notifications == .denied {
                    HStack {
                        Text("Уведомления Earshot выключены в системе.").font(.caption).foregroundStyle(.red)
                        Button("Открыть настройки") {
                            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=one.vano.Earshot")!)
                        }
                        .controlSize(.small)
                    }
                }
                Text("В конце рабочего дня (время в «Основных») ассистент делает саммари и присылает уведомление; клик открывает ответ. Если Mac спал, саммари придёт после пробуждения в тот же день.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .task(id: workdaySummary) { notifications = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus }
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
                    Text(EarshotPaths.transcripts.path(percentEncoded: false).abbreviatingWithTildeInPath)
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
                    ? "Сохраняется только звук фраз с речью, которые попали в ленту: AAC 48 кГц, около 8 КБ на секунду речи. Послушать можно кнопкой ▶ в ленте. Звук удаляется вместе со своей репликой и не хранится дольше текста."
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

extension String {
    /// "~/Library/…" instead of the full home path.
    var abbreviatingWithTildeInPath: String { (self as NSString).abbreviatingWithTildeInPath }
}
