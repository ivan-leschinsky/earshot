import AppKit
import EarshotKit
import SwiftUI

/// The panel under the menu bar icon.
struct MenuView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @AppStorage(DefaultsKey.microphoneEnabled) private var microphoneOn = true
    @AppStorage(DefaultsKey.systemEnabled) private var systemOn = true
    @AppStorage(DefaultsKey.echoFilter) private var echoFilter = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            Divider()
            SourceRow(source: .microphone, name: model.microphoneName ?? Source.microphone.title, isOn: $microphoneOn)
            SourceRow(source: .system, name: Source.system.title, isOn: $systemOn)
            Divider()
            recent
            Divider()
            questions
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 340)
        .onAppear { model.refreshPermissions() }
    }

    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Earshot").font(.headline)
                switch model.engine {
                case .loading(let text, let progress):
                    Text(text).font(.caption).foregroundStyle(.secondary)
                    ProgressView(value: progress).controlSize(.small)
                case .failed(let message):
                    Text(message).font(.caption).foregroundStyle(.red)
                case .listening:
                    Label("Слушаю, всё остаётся на этом Mac", systemImage: "lock.fill")
                        .font(.caption).foregroundStyle(.secondary)
                case .paused:
                    Text("На паузе: ничего не слушаю").font(.caption).foregroundStyle(.secondary)
                case .starting:
                    Text("Запускаюсь…").font(.caption).foregroundStyle(.secondary)
                }
                ForEach(model.work) { work in
                    let status = work.answerID.flatMap { id in model.answers.first { $0.id == id }?.status }
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini)
                        Text([work.title, status].compactMap(\.self).joined(separator: " · ")).lineLimit(1)
                        Text(work.started, style: .timer).monospacedDigit()
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    .help("Запрос к модели ассистента")
                }
            }
            Spacer()
            Button(model.isPaused ? "Продолжить" : "Пауза", systemImage: model.isPaused ? "play.fill" : "pause.fill") {
                model.togglePause()
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .help(model.isPaused ? "Продолжить слушать" : "Поставить на паузу")
        }
    }

    private var recent: some View {
        // The echo filter only needs neighbours, so a short tail is enough here.
        let tail = Array(model.today.suffix(12))
        let shown = (echoFilter ? EchoFilter.removingEchoes(tail) : tail).suffix(3)
        return VStack(alignment: .leading, spacing: 6) {
            if shown.isEmpty {
                Text("Сегодня пока ничего не записано").font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(shown) { UtteranceRow(utterance: $0, speaker: model.speakerName($0), compact: true) }
            }
        }
    }

    private var questions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button("Что важного за 30 минут?", systemImage: "sparkles") {
                ask(AppModel.templates[1].question, .lastMinutes(30))
            }
            Button("Саммари рабочего дня", systemImage: "doc.text") {
                ask(AppModel.templates[0].question, .workday)
            }
            Button("Задать вопрос…", systemImage: "text.bubble") { show(.ask) }
        }
        .buttonStyle(.plain)
    }

    private var footer: some View {
        HStack {
            Button("Лента") { show(.day(model.day)) }
            Button("Настройки…") {
                NSApp.activate()
                openSettings()
            }
            Spacer()
            Button("Выйти") { NSApp.terminate(nil) }
        }
        .controlSize(.small)
    }

    private func ask(_ question: String, _ window: TimeWindow) {
        model.ask(question, window: window)
        show(.ask)
    }

    private func show(_ page: AppModel.Page) {
        model.page = page
        NSApp.activate()
        openWindow(id: "main")
    }
}

private struct SourceRow: View {
    @Environment(AppModel.self) private var model
    let source: Source
    let name: String
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: source.symbol).frame(width: 18)
                Text(name).lineLimit(1)
                if source == .system, model.waitingForCall {
                    Text("ждёт звонка").font(.caption).foregroundStyle(.secondary)
                        .help("Системный звук распознаётся, только пока другое приложение использует микрофон")
                }
                Spacer()
                if isOn, model.engine == .listening, model.captureProblems[source] == nil {
                    LevelMeter(source: source).frame(width: 64)
                }
                Toggle(source.title, isOn: $isOn).toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            if let problem = model.captureProblems[source] {
                HStack {
                    Text(problem).font(.caption).foregroundStyle(.red)
                    if model.blocked.contains(source) {
                        Button("Разрешить…") { model.requestPermission(source) }.controlSize(.small)
                    }
                }
            }
        }
    }
}

/// Live input level in dBFS; polls the router a few times a second only while visible.
struct LevelMeter: View {
    @Environment(AppModel.self) private var model
    let source: Source
    /// Marker for the microphone gate, dBFS.
    var threshold: Double?
    var showsValue = false

    static let floor = -70.0

    static func fraction(_ decibels: Double) -> Double { min(max((decibels - floor) / -floor, 0), 1) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.1)) { _ in
            let decibels = Double(20 * log10(max(model.router.level(source), 1e-6)))
            let below = threshold.map { decibels < $0 } ?? false
            HStack(spacing: 8) {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(below ? Color.secondary : Color.green)
                            .frame(width: geometry.size.width * Self.fraction(decibels))
                        if let threshold {
                            Rectangle().fill(.primary).frame(width: 2)
                                .offset(x: geometry.size.width * Self.fraction(threshold) - 1)
                        }
                    }
                }
                .frame(height: 6)
                if showsValue {
                    Text(decibels <= Self.floor ? "тишина" : "\(Int(decibels.rounded())) дБ")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: 56, alignment: .trailing)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Уровень: \(source.title)")
            .accessibilityValue("\(Int(decibels.rounded())) дБ")
        }
    }
}

enum PrivacySettings {
    /// Opens the privacy pane where the owner grants microphone or system audio recording.
    static func open(_ source: Source) {
        let pane = source == .microphone ? "Privacy_Microphone" : "Privacy_AudioCapture"
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

struct UtteranceRow: View {
    let utterance: Utterance
    /// Speaker name or label to show before the text.
    var speaker: String?
    var compact = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(utterance.start, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                .monospacedDigit()
                .foregroundStyle(.secondary)
            Image(systemName: utterance.source.symbol)
                .foregroundStyle(utterance.source == .microphone ? Color.accentColor : Color.orange)
                .frame(width: 16)
                .help(utterance.source.title)
            Group {
                if let speaker {
                    Text("\(Text(speaker).fontWeight(.semibold).foregroundStyle(.secondary))  \(utterance.text)")
                } else {
                    Text(utterance.text)
                }
            }
                .lineLimit(compact ? 2 : nil)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(compact ? .callout : .body)
        .accessibilityElement(children: .combine)
    }
}
