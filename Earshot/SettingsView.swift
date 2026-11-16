import AppKit
import EarshotKit
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            Tab("Основные", systemImage: "gearshape") { GeneralSettings() }
            Tab("Распознавание", systemImage: "waveform") { SpeechSettings() }
            Tab("Ассистент", systemImage: "sparkles") { AssistantSettings() }
            Tab("Данные", systemImage: "externaldrive") { DataSettings() }
        }
        .frame(width: 580, height: 560)
    }
}

private struct GeneralSettings: View {
    @AppStorage(DefaultsKey.microphoneEnabled) private var microphoneOn = true
    @AppStorage(DefaultsKey.microphoneUID) private var microphoneUID = ""
    @AppStorage(DefaultsKey.systemEnabled) private var systemOn = true
    @AppStorage(DefaultsKey.workdayStartHour) private var workdayStart = DefaultsValue.workdayStartHour
    @AppStorage(DefaultsKey.workdayEndHour) private var workdayEnd = DefaultsValue.workdayEndHour
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginError: String?
    @State private var devices = AudioDevices.inputs().filter { !$0.isBuiltIn }

    var body: some View {
        Form {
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
                HStack {
                    Text("Если индикатор системного звука стоит на месте во время звонка, проверьте разрешение.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Разрешения…") { PrivacySettings.open(.system) }.controlSize(.small)
                }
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

private struct SpeechSettings: View {
    @Environment(AppModel.self) private var model
    @AppStorage(DefaultsKey.speechModel) private var selected = SpeechModel.default.rawValue
    @AppStorage(DefaultsKey.language) private var language = LanguageHint.auto.rawValue
    @AppStorage(DefaultsKey.vadThreshold) private var threshold = DefaultsValue.vadThreshold
    @AppStorage(DefaultsKey.silenceSeconds) private var silence = DefaultsValue.silenceSeconds
    @AppStorage(DefaultsKey.echoFilter) private var echoFilter = true

    var body: some View {
        Form {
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
    @State private var size: Int64 = 0
    @State private var confirm = false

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
                Text("Звук не сохраняется никогда. На диск попадает только распознанный текст, по одному файлу JSONL на день.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("Удалить все реплики?", isPresented: $confirm) {
            Button("Удалить", role: .destructive) {
                Task {
                    await model.deleteAll()
                    size = await model.store.sizeOnDisk()
                }
            }
        } message: {
            Text("Это нельзя отменить.")
        }
        .task { size = await model.store.sizeOnDisk() }
    }
}

private func reveal(_ folder: URL) {
    try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    NSWorkspace.shared.activateFileViewerSelecting([folder])
}
