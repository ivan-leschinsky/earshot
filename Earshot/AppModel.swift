import AppKit
import EarshotKit
import FluidAudio
import Foundation
import Observation
import Synchronization
import UserNotifications
import os

/// Hands live audio to the current pipeline, keeps the last level per source for the meters and, while phrase
/// audio is saved, the last minute of each source at 48 kHz.
/// Called from audio threads; the UI polls `level` only while a meter is on screen.
final class AudioRouter: Sendable {
    private struct State {
        var pipeline: SpeechPipeline?
        /// Sources whose audio reaches the pipeline as silence (system audio outside calls).
        var muted: Set<Source> = []
        /// Microphone samples collected for the owner's voice sample, while recording.
        var voiceSample: [Float]?
        /// Last level per source and when it was measured; it decays between buffers so meters don't flicker.
        var levels: [Source: (value: Float, time: TimeInterval)] = [:]
        /// 48 kHz audio phrases are cut from once recognized; only while "Keep the audio of phrases" is on.
        var recent: [Source: RecentAudio] = [:]
    }

    /// Half-life of the meter's fall, seconds.
    private static let halfLife = 0.15

    private static func decayed(_ level: (value: Float, time: TimeInterval)?, at now: TimeInterval) -> Float {
        guard let level else { return 0 }
        return level.value * Float(pow(0.5, (now - level.time) / halfLife))
    }

    private let state = Mutex(State())

    func connect(_ pipeline: SpeechPipeline?) {
        state.withLock {
            $0.pipeline = pipeline
            $0.levels = [:]
            $0.muted = []
            $0.recent = [:]
        }
    }

    /// Starts collecting microphone samples; `voiceSample` returns what was collected so far.
    func startVoiceSample() {
        state.withLock { $0.voiceSample = [] }
    }

    func voiceSample(stop: Bool) -> [Float] {
        state.withLock {
            let samples = $0.voiceSample ?? []
            if stop { $0.voiceSample = nil }
            return samples
        }
    }

    func mute(_ source: Source, _ muted: Bool) {
        state.withLock {
            if muted { $0.muted.insert(source) } else { $0.muted.remove(source) }
        }
    }

    /// `samples` at 16 kHz go to the pipeline, `clip` (the same audio at 48 kHz) to the recent audio.
    func feed(_ samples: [Float], clip: [Float], from source: Source, start: Date) {
        let level = AudioLevel.rms(samples)
        let now = ProcessInfo.processInfo.systemUptime
        let keepAudio = UserDefaults.standard.bool(forKey: DefaultsKey.keepAudio)
        let (pipeline, muted) = state.withLock {
            $0.levels[source] = (max(level, Self.decayed($0.levels[source], at: now)), now)
            if source == .microphone { $0.voiceSample?.append(contentsOf: samples) }
            let muted = $0.muted.contains(source)
            if keepAudio, !muted {
                $0.recent[source, default: RecentAudio()].append(clip, start: start)
            } else {
                $0.recent[source] = nil
            }
            return ($0.pipeline, muted)
        }
        // Silence instead of nothing: the phrase in progress ends the usual way.
        pipeline?.feed(muted ? [Float](repeating: 0, count: samples.count) : samples, from: source, start: start)
    }

    /// 48 kHz audio of `source` between two times, nil when it is no longer kept.
    func clip(_ source: Source, from start: Date, to end: Date) -> [Float]? {
        state.withLock { $0.recent[source]?.samples(from: start, to: end) }
    }

    /// Current level, 0...1 RMS.
    func level(_ source: Source) -> Float {
        let now = ProcessInfo.processInfo.systemUptime
        return state.withLock { Self.decayed($0.levels[source], at: now) }
    }
}

/// Everything the app does: listening (capture -> pipeline -> store), today's utterances, questions, models.
@MainActor @Observable
final class AppModel {
    enum Engine: Equatable {
        case starting
        /// Loading the speech model; progress is nil while compiling or loading from disk.
        case loading(String, progress: Double?)
        case listening
        case paused
        case failed(String)
    }

    enum Page: Hashable {
        case ask
        case day(Date)
    }

    struct Answer: Identifiable {
        let id = UUID()
        let question: String
        let window: String
        var text = ""
        var status: String?
        var error: String?
    }

    /// A request to the LLM in flight, shown in the menu: background ones are otherwise invisible.
    struct Work: Identifiable {
        let id = UUID()
        let title: String
        /// The answer it fills, whose status tells the step ("Condensing part 2 of 5…").
        var answerID: UUID?
        let started = Date()
    }

    struct Template: Identifiable {
        var id: String { title }
        let title: String
        let question: String
    }

    static let templates = [
        Template(title: String(localized: "Summary"), question: String(localized: "Give a short summary: what was discussed and what was decided.")),
        Template(title: String(localized: "What matters"), question: String(localized: "What was important? Only what is worth remembering or doing.")),
        Template(
            title: String(localized: "Tasks"),
            question: String(localized: "What tasks, requests and agreements came up? Who does what, and by when.")),
    ]

    private(set) var engine = Engine.starting
    private(set) var isPaused = false
    /// Start of the day `today` belongs to.
    private(set) var day = Calendar.current.startOfDay(for: Date())
    /// Utterances of `day`, oldest first, updated live.
    private(set) var today: [Utterance] = []
    private(set) var captureProblems: [Source: String] = [:]
    /// Access to each source; refreshed by `refreshPermissions()`.
    private(set) var permissions: [Source: PermissionState] = [:]
    private(set) var microphoneName: String?
    /// System audio is captured but not recognized until a call starts (`systemOnlyDuringCalls`).
    private(set) var waitingForCall = false
    /// Names for today's speaker labels (ADR-0017).
    private(set) var speakerNames = SpeakerNames()
    /// Progress 0...1 while recording the owner's voice sample.
    private(set) var voiceRecording: Double?
    private(set) var voiceError: String?
    var page: Page? = .ask
    var answers: [Answer] = []
    private(set) var askingID: UUID?
    private(set) var work: [Work] = []
    /// Download progress of models being fetched from settings.
    private(set) var downloads: [SpeechModel: Double] = [:]
    private(set) var downloadError: String?
    private(set) var assistantDownloads: [BuiltInModel: Double] = [:]
    private(set) var assistantDownloadError: String?
    /// Bumped when model files change on disk, so views re-read sizes.
    private(set) var modelsVersion = 0

    var isAsking: Bool { askingID != nil }

    let store = TranscriptStore()
    let clips = AudioClipStore()
    let router = AudioRouter()
    /// nil in local builds.
    let updater = Updater()
    private let server = AssistantServer(executable: Bundle.main.bundleURL.appending(path: "Contents/Helpers/llama-server"))
    private var serverStop: Task<Void, Never>?
    private var assistantDownloadTasks: [BuiltInModel: Task<Void, Never>] = [:]
    private let transcriber = Transcriber()
    private let defaults = UserDefaults.standard
    private let log = Logger(subsystem: "one.vano.Earshot", category: "app")
    private var vad: VadManager?
    private var pipeline: SpeechPipeline?
    private var microphone: MicrophoneCapture?
    private var system: SystemAudioCapture?
    private var restartTask: Task<Void, Never>?
    private var restartPending = false
    private var applied: EngineSettings?
    private var appliedRetention: [Int]?
    private var askTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var callWatch: Task<Void, Never>?
    private var speakers: SpeakerIdentifier?
    private var appliedVoice: (threshold: Double, voice: [Float]?)?
    private var labeledSinceGuess = 0
    private var lastGuess: Date?
    private var guessTask: Task<Void, Never>?
    private var summaryTask: Task<Void, Never>?
    private var appliedSummary: [Int]?
    /// Sources not started because access is missing.
    private(set) var blocked: Set<Source> = []

    /// Settings that need the capture or the pipeline rebuilt.
    private struct EngineSettings: Equatable {
        var microphone: Bool
        var system: Bool
        var microphoneUID: String
        var systemOnlyDuringCalls: Bool
        var speakers: Bool
        var model: String

        init(_ defaults: UserDefaults) {
            microphone = defaults.bool(forKey: DefaultsKey.microphoneEnabled)
            system = defaults.bool(forKey: DefaultsKey.systemEnabled)
            microphoneUID = defaults.string(forKey: DefaultsKey.microphoneUID) ?? ""
            systemOnlyDuringCalls = defaults.bool(forKey: DefaultsKey.systemOnlyDuringCalls)
            speakers = defaults.bool(forKey: DefaultsKey.speakersEnabled)
            model = defaults.string(forKey: DefaultsKey.speechModel) ?? ""
        }
    }

    init() {
        defaults.chooseAssistant(usedBefore: FileManager.default.fileExists(atPath: EarshotPaths.transcripts.path))
        DefaultsValue.register(in: defaults)
    }

    func start() {
        NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.settingsChanged() }
        }
        // The built-in assistant's process must not outlive the app.
        let server = server
        NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: nil
        ) { _ in server.terminateNow() }
        settingsChanged()
        Task { await reloadToday() }
        #if DEBUG
        // Screenshots without clicking: open a page or ask right away.
        let environment = ProcessInfo.processInfo.environment
        if environment["EARSHOT_PAGE"] == "feed" { page = .day(day) }
        if let question = environment["EARSHOT_ASK"] { ask(question, window: .lastMinutes(60)) }
        #endif
    }

    func togglePause() {
        isPaused.toggle()
        restart()
    }

    // MARK: - Listening

    private func settingsChanged() {
        if EngineSettings(defaults) != applied { restart() }
        // Thresholds, pause and language change on the fly: no restart, nothing jumps in the UI.
        pipeline?.update(defaults.pipelineSettings)
        let voice = (threshold: defaults.double(forKey: DefaultsKey.speakerThreshold), voice: defaults.ownerVoice)
        if let speakers, appliedVoice.map({ $0.threshold != voice.threshold || $0.voice != voice.voice }) ?? true {
            appliedVoice = voice
            Task { await speakers.update(threshold: Float(voice.threshold), ownerVoice: voice.voice) }
        }
        let summary = [defaults.bool(forKey: DefaultsKey.workdaySummary) ? 1 : 0, defaults.workdayHours.upperBound]
        if summary != appliedSummary {
            appliedSummary = summary
            scheduleWorkdaySummary()
        }
        let retention = [DefaultsKey.retentionDays, DefaultsKey.audioRetentionDays].map(defaults.integer(forKey:))
        if retention != appliedRetention {
            appliedRetention = retention
            purge()
        }
    }

    /// Rebuilds capture and pipeline from settings. Calls during a rebuild coalesce into one more.
    func restart() {
        restartPending = true
        guard restartTask == nil else { return }
        restartTask = Task {
            while restartPending {
                restartPending = false
                await reconfigure()
            }
            restartTask = nil
        }
    }

    private func reconfigure() async {
        let settings = EngineSettings(defaults)
        applied = settings
        retryTask?.cancel()
        retryTask = nil
        callWatch?.cancel()
        callWatch = nil
        waitingForCall = false
        microphone?.stop()
        microphone = nil
        system?.stop()
        system = nil
        router.connect(nil)
        if let old = pipeline {
            pipeline = nil
            await old.finish()
        }
        captureProblems = [:]
        blocked = []
        guard !isPaused else {
            engine = .paused
            return
        }

        let model = SpeechModel(rawValue: settings.model) ?? .default
        do {
            if vad == nil { vad = try await SpeechPipeline.loadVAD() }
            try await load(model)
            if settings.speakers, speakers == nil {
                engine = .loading(String(localized: "Loading the voice model…"), progress: nil)
                let threshold = defaults.double(forKey: DefaultsKey.speakerThreshold)
                speakers = try await SpeakerIdentifier.load(threshold: Float(threshold), ownerVoice: defaults.ownerVoice)
                appliedVoice = (threshold, defaults.ownerVoice)
            } else if !settings.speakers {
                speakers = nil
            }
        } catch {
            engine = .failed(String(localized: "Could not load \(model.title): \(error.localizedDescription)"))
            log.error("Model load failed: \(error)")
            return
        }
        guard let vad else { return }

        let store = store
        let clips = clips
        let router = router
        let speakers = speakers
        let log = log
        let pipeline = SpeechPipeline(transcriber: transcriber, vad: vad, settings: defaults.pipelineSettings) {
            [weak self] utterance, samples in
            var utterance = utterance
            if let speakers {
                utterance.speaker = await speakers.identify(samples, source: utterance.source, at: utterance.start)
            }
            do { try await store.append(utterance) } catch { log.error("Saving utterance failed: \(error)") }
            if UserDefaults.standard.bool(forKey: DefaultsKey.keepAudio) {
                // The phrase at 48 kHz; the 16 kHz samples it was recognized from if that audio is already gone.
                let clip = router.clip(utterance.source, from: utterance.start, to: utterance.end)
                do {
                    if let clip {
                        try clips.save(clip, for: utterance)
                    } else {
                        try clips.save(samples, sampleRate: Phrase.sampleRate, for: utterance)
                    }
                } catch {
                    log.error("Saving audio failed: \(error)")
                }
            }
            await self?.received(utterance)
        }
        self.pipeline = pipeline
        router.connect(pipeline)
        await startCapture(settings)
        if settings.system, settings.systemOnlyDuringCalls { watchCalls() }
        engine = .listening
    }

    private func load(_ model: SpeechModel) async throws {
        let onDisk = model.isDownloaded()
        engine = .loading(onDisk ? String(localized: "Loading \(model.title)…") : String(localized: "Downloading \(model.title)…"), progress: onDisk ? nil : 0)
        try await transcriber.load(model) { [weak self] phase in
            Task { @MainActor in self?.loadProgress(phase, model) }
        }
    }

    private func loadProgress(_ phase: Transcriber.LoadPhase, _ model: SpeechModel) {
        guard case .loading = engine else { return }
        switch phase {
        case .downloading(let fraction): engine = .loading(String(localized: "Downloading \(model.title)…"), progress: fraction)
        case .compiling: engine = .loading(String(localized: "Preparing \(model.title)…"), progress: nil)
        }
    }

    private func startCapture(_ settings: EngineSettings) async {
        #if DEBUG
        // Demo data for screenshots: real speech must not get into it.
        if ProcessInfo.processInfo.environment["EARSHOT_DATA"] != nil { return }
        #endif
        if settings.microphone { await start(.microphone, settings) }
        if settings.system { await start(.system, settings) }
        if captureProblems.keys.contains(where: { !blocked.contains($0) }) { retryCapture(settings) }
    }

    /// Starts one source and records why it could not start.
    private func start(_ source: Source, _ settings: EngineSettings) async {
        captureProblems[source] = nil
        guard await allowed(source) else {
            captureProblems[source] =
                source == .microphone ? String(localized: "No access to the microphone") : String(localized: "No access to system audio recording")
            blocked.insert(source)
            return
        }
        let router = router
        let feed: MicrophoneCapture.Handler = { router.feed($0, clip: $1, from: source, start: $2) }
        do {
            switch source {
            case .microphone:
                let capture = microphone ?? MicrophoneCapture(deviceSetting: settings.microphoneUID, onSamples: feed)
                microphone = capture
                let id = AudioDevices.resolveInput(settings.microphoneUID)
                microphoneName = AudioDevices.inputs().first { $0.id == id }?.name
                try capture.start()
            case .system:
                let capture = system ?? SystemAudioCapture(onSamples: feed)
                system = capture
                try capture.start()
            }
        } catch {
            captureProblems[source] = String(localized: "Could not start: \(error.localizedDescription)")
            log.error("\(source.rawValue, privacy: .public) capture failed: \(error)")
        }
    }

    /// Lets system audio through only while another app uses the microphone (ADR-0015).
    private func watchCalls() {
        callWatch = Task {
            while !Task.isCancelled {
                let waiting = !AudioProcesses.otherAppUsesMicrophone()
                if waiting != waitingForCall {
                    waitingForCall = waiting
                    router.mute(.system, waiting)
                    log.info("System audio \(waiting ? "muted: no call" : "on: a call started", privacy: .public)")
                }
                // ponytail: 1 s poll; Core Audio process-object listeners if this ever shows up in a profile.
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Core Audio sometimes refuses to start for a while (coreaudiod out of locked memory: 'what').
    /// Failed sources are retried after 2, 4, … 64 s; the working one keeps running.
    private func retryCapture(_ settings: EngineSettings) {
        retryTask?.cancel()
        retryTask = Task {
            for attempt in 0..<6 {
                try? await Task.sleep(for: .seconds(2 << attempt))
                guard !Task.isCancelled else { return }
                let failed = captureProblems.keys.filter { !blocked.contains($0) }
                guard !failed.isEmpty else { return }
                log.info("Retrying capture: \(failed.map(\.rawValue), privacy: .public)")
                for source in failed { await start(source, settings) }
            }
        }
    }

    /// Asks once if the owner was never asked; false when access is denied.
    private func allowed(_ source: Source) async -> Bool {
        let granted: Bool
        switch Permissions.state(source) {
        case .granted, .unknown: granted = true
        case .notAsked: granted = await Permissions.request(source)
        case .denied: granted = false
        }
        refreshPermissions()
        return granted
    }

    /// Re-reads access; restarts listening when a source that was blocked is allowed now.
    func refreshPermissions() {
        for source in Source.allCases {
            permissions[source] = Permissions.state(source)
        }
        if blocked.contains(where: { permissions[$0] == .granted }), restartTask == nil { restart() }
    }

    /// The "Allow" button: the system prompt if never asked, otherwise the privacy pane.
    func requestPermission(_ source: Source) {
        guard Permissions.state(source) == .notAsked else {
            PrivacySettings.open(source)
            return
        }
        Task {
            _ = await Permissions.request(source)
            refreshPermissions()
        }
    }

    // MARK: - Utterances

    private func received(_ utterance: Utterance) {
        let utteranceDay = Calendar.current.startOfDay(for: utterance.start)
        // A phrase that began before midnight is already in yesterday's file.
        guard utteranceDay >= day else { return }
        if utteranceDay > day {
            day = utteranceDay
            today = []
            speakerNames = SpeakerNames.load(day: day)
            labeledSinceGuess = 0
            purge()
        }
        let index = today.lastIndex { $0.start <= utterance.start }.map { $0 + 1 } ?? 0
        today.insert(utterance, at: index)
        if let label = utterance.speaker, label != SpeakerLabel.owner {
            labeledSinceGuess += 1
            guessNamesIfDue()
        }
    }

    private func reloadToday() async {
        day = Calendar.current.startOfDay(for: Date())
        speakerNames = SpeakerNames.load(day: day)
        today = await store.utterances(in: Self.interval(of: day))
    }

    // MARK: - Speakers

    /// "Masha" for a guessed or typed name, else the label ("Speaker 2"), nil when unknown.
    func speakerName(_ utterance: Utterance, names: SpeakerNames? = nil) -> String? {
        utterance.speaker.map { (names ?? speakerNames).display($0) }
    }

    /// Labels heard today, in order of first appearance.
    var todayLabels: [String] {
        var seen: [String] = []
        for label in today.compactMap(\.speaker) where label != SpeakerLabel.owner && !seen.contains(label) {
            seen.append(label)
        }
        return seen
    }

    /// The owner's own name for a label; empty clears it and lets the assistant guess again.
    func rename(_ label: String, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        speakerNames.entries[label] = name.isEmpty ? nil : .init(name: name, manual: true)
        try? speakerNames.save(day: day)
    }

    /// Asks the assistant for names after a few new labeled phrases, at most every 3 minutes.
    private func guessNamesIfDue() {
        guard defaults.bool(forKey: DefaultsKey.autoSpeakerNames), assistantReady, guessTask == nil, labeledSinceGuess >= 6,
            lastGuess.map({ Date().timeIntervalSince($0) > 180 }) ?? true
        else { return }
        labeledSinceGuess = 0
        lastGuess = Date()
        let recent = Array(today.suffix(80))
        let day = day
        guessTask = Task {
            let workID = begin(Work(title: String(localized: "Looking for speakers’ names")))
            defer {
                guessTask = nil
                end(workID)
            }
            do {
                let assistant = Assistant(
                    client: LLMClient(endpoint: try await endpoint()), contextTokens: defaults.assistantContextTokens,
                    ownerNames: defaults.string(forKey: DefaultsKey.ownerNames) ?? "")
                let guessed = try await assistant.guessSpeakerNames(recent)
                guard day == self.day, !guessed.isEmpty else { return }
                speakerNames.merge(guessed: guessed)
                try speakerNames.save(day: day)
                log.info("Speaker names guessed: \(guessed.count)")
            } catch {
                log.error("Guessing speaker names failed: \(error)")
            }
        }
    }

    /// Records ~8 s of the owner's speech from the running microphone and keeps its voiceprint.
    func recordOwnerVoice() {
        guard voiceRecording == nil else { return }
        voiceError = nil
        guard let speakers, microphone?.isRunning == true else {
            voiceError = String(localized: "Turn on the microphone and “Tell speakers apart” first")
            return
        }
        voiceRecording = 0
        router.startVoiceSample()
        Task {
            let target = 8.0 * 16_000
            let deadline = Date().addingTimeInterval(20)
            while Double(router.voiceSample(stop: false).count) < target, Date() < deadline {
                try? await Task.sleep(for: .milliseconds(200))
                voiceRecording = min(Double(router.voiceSample(stop: false).count) / target, 1)
            }
            let samples = router.voiceSample(stop: true)
            do {
                guard Double(samples.count) >= target else { throw SettingsError(String(localized: "the microphone sent no sound")) }
                defaults.ownerVoice = try await speakers.voiceprint(samples)
            } catch {
                voiceError = String(localized: "It didn’t work: \(error.localizedDescription)")
            }
            voiceRecording = nil
        }
    }

    func forgetOwnerVoice() {
        defaults.ownerVoice = nil
    }

    /// Utterances with labels replaced by names, for the assistant.
    private func named(_ utterances: [Utterance]) -> [Utterance] {
        var namesByDay: [Date: SpeakerNames] = [:]
        return utterances.map { utterance in
            guard let label = utterance.speaker else { return utterance }
            let day = Calendar.current.startOfDay(for: utterance.start)
            let names = day == self.day ? speakerNames : namesByDay[day] ?? SpeakerNames.load(day: day)
            namesByDay[day] = names
            var named = utterance
            named.speaker = names.display(label)
            return named
        }
    }

    static func interval(of day: Date) -> DateInterval {
        DateInterval(start: day, end: Calendar.current.date(byAdding: .day, value: 1, to: day)!)
    }

    /// Days that have utterances, newest first; today is always there.
    func days() async -> [Date] {
        var days = await store.days()
        if !days.contains(day) { days.insert(day, at: 0) }
        return days
    }

    func delete(_ utterance: Utterance) async {
        do { try await store.delete(utterance) } catch { log.error("Delete failed: \(error)") }
        clips.delete(utterance)
        today.removeAll { $0.id == utterance.id }
    }

    /// "Forget the last N minutes".
    func forget(minutes: Int) async {
        let now = Date()
        let interval = DateInterval(start: now.addingTimeInterval(-Double(minutes) * 60), end: now)
        for utterance in await store.utterances(in: interval) { clips.delete(utterance) }
        do { try await store.delete(in: interval) } catch { log.error("Forget failed: \(error)") }
        today.removeAll { interval.contains($0.start) }
    }

    func deleteDay(_ day: Date) async {
        do { try await store.delete(in: Self.interval(of: day)) } catch { log.error("Delete day failed: \(error)") }
        clips.delete(day: day)
        await deleteVoices { try SpeakerFiles.delete(day: day) }
        if day == self.day {
            today = []
            speakerNames = SpeakerNames()
        }
    }

    func deleteAll() async {
        do { try await store.deleteAll() } catch { log.error("Delete all failed: \(error)") }
        clips.deleteAll()
        await deleteVoices { try SpeakerFiles.deleteAll() }
        today = []
        speakerNames = SpeakerNames()
    }

    /// Voiceprints and names go with the text they belong to; the ones in memory too, or they would be saved again.
    private func deleteVoices(_ deleteFiles: () throws -> Void) async {
        await speakers?.forget()
        do { try deleteFiles() } catch { log.error("Deleting voices failed: \(error)") }
    }

    private func purge() {
        let days = defaults.integer(forKey: DefaultsKey.retentionDays)
        let audioDays = defaults.integer(forKey: DefaultsKey.audioRetentionDays)
        // Sound without its text can't be found in the feed: never keep it longer than the text (0 = forever).
        let clipDays = [days, audioDays].filter { $0 > 0 }.min() ?? 0
        let store = store
        let clips = clips
        Task {
            try? await store.purge(keepingDays: days)
            try? clips.purge(keepingDays: clipDays)
            try? SpeakerFiles.purge(keepingDays: days)
        }
    }

    // MARK: - Questions

    func ask(_ question: String, window: TimeWindow) {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        // Without its model the assistant can't answer: the Ask page offers the download instead.
        guard !question.isEmpty, assistantReady else { return }
        askTask?.cancel()
        let answer = Answer(question: question, window: window.title)
        answers.append(answer)
        askingID = answer.id
        askTask = Task {
            await run(answer.id, question: question, window: window)
            if askingID == answer.id { askingID = nil }
        }
    }

    func stopAsking() {
        askTask?.cancel()
        askingID = nil
    }

    /// False while the built-in assistant has no model yet.
    var assistantReady: Bool {
        _ = modelsVersion
        return defaults.assistantProvider == .server || defaults.builtInModel.isDownloaded()
    }

    func endpoint() async throws -> LLMEndpoint {
        if defaults.assistantProvider == .builtIn {
            let model = defaults.builtInModel
            guard model.isDownloaded() else {
                throw SettingsError(String(localized: "Download the assistant’s model first: Settings → Assistant."))
            }
            defer { stopServerWhenIdle() }
            return try await server.endpoint(model: model.file(), contextTokens: model.contextTokens)
        }
        return try await LLMEndpoint.resolve(
            baseURL: defaults.llmBaseURL, model: defaults.llmModel, apiKey: Keychain.read(Keychain.llmAPIKeyAccount),
            contextTokens: defaults.integer(forKey: DefaultsKey.llmContextTokens))
    }

    private func run(_ id: UUID, question: String, window: TimeWindow) async {
        let workID = begin(Work(title: answers.first { $0.id == id }?.question ?? question, answerID: id))
        defer { end(workID) }
        func update(_ change: (inout Answer) -> Void) {
            if let index = answers.firstIndex(where: { $0.id == id }) { change(&answers[index]) }
        }
        do {
            update { $0.status = String(localized: "Reading the transcript…") }
            let endpoint = try await endpoint()
            var utterances = await store.utterances(in: window.interval(workdayHours: defaults.workdayHours))
            if defaults.bool(forKey: DefaultsKey.echoFilter) { utterances = EchoFilter.removingEchoes(utterances) }
            utterances = named(utterances)
            let assistant = Assistant(
                client: LLMClient(endpoint: endpoint), contextTokens: defaults.assistantContextTokens,
                ownerNames: defaults.string(forKey: DefaultsKey.ownerNames) ?? "")
            for try await event in assistant.answer(question: question, utterances: utterances, windowTitle: window.title) {
                switch event {
                case .status(let text): update { $0.status = text }
                case .delta(let text):
                    update {
                        $0.text += text
                        $0.status = nil
                    }
                }
            }
        } catch {
            if !Task.isCancelled { update { $0.error = error.localizedDescription } }
        }
        update { $0.status = nil }
    }

    private func begin(_ item: Work) -> UUID {
        work.append(item)
        return item.id
    }

    private func end(_ id: UUID) {
        work.removeAll { $0.id == id }
        stopServerWhenIdle()
    }

    /// The built-in model leaves memory two minutes after the last request: a follow-up question needs no new start.
    private func stopServerWhenIdle() {
        serverStop?.cancel()
        serverStop = Task {
            try? await Task.sleep(for: .seconds(120))
            guard !Task.isCancelled, work.isEmpty else { return }
            await server.stop()
        }
    }

    // MARK: - Built-in assistant

    func download(_ model: BuiltInModel) {
        guard assistantDownloads[model] == nil else { return }
        assistantDownloads[model] = 0
        assistantDownloadError = nil
        assistantDownloadTasks[model] = Task {
            do {
                try await model.download { fraction in
                    Task { @MainActor in
                        if self.assistantDownloads[model] != nil { self.assistantDownloads[model] = fraction }
                    }
                }
            } catch {
                if !Task.isCancelled { assistantDownloadError = "\(model.title): \(error.localizedDescription)" }
            }
            assistantDownloads[model] = nil
            assistantDownloadTasks[model] = nil
            modelsVersion += 1
        }
    }

    func cancelDownload(_ model: BuiltInModel) { assistantDownloadTasks[model]?.cancel() }

    func deleteFile(of model: BuiltInModel) {
        do { try model.delete() } catch { assistantDownloadError = error.localizedDescription }
        modelsVersion += 1
    }

    // MARK: - Workday summary

    /// At the end of the workday (or on wake/launch later that day): a summary as a notification.
    private func scheduleWorkdaySummary() {
        summaryTask?.cancel()
        guard defaults.bool(forKey: DefaultsKey.workdaySummary) else { return }
        Task { _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) }
        summaryTask = Task {
            let calendar = Calendar.current
            while !Task.isCancelled {
                let now = Date()
                let today = calendar.startOfDay(for: now)
                let end = calendar.date(byAdding: .hour, value: defaults.workdayHours.upperBound, to: today)!
                if now >= end, defaults.string(forKey: DefaultsKey.lastWorkdaySummary) != SpeakerNames.dayName(today) {
                    await sendWorkdaySummary(day: today)
                }
                let next = now < end ? end : calendar.date(byAdding: .day, value: 1, to: end)!
                // ContinuousClock: the wait includes sleep, so a summary missed while asleep comes on wake.
                try? await Task.sleep(for: .seconds(max(30, next.timeIntervalSinceNow + 1)))
            }
        }
    }

    private func sendWorkdaySummary(day: Date) async {
        defaults.set(SpeakerNames.dayName(day), forKey: DefaultsKey.lastWorkdaySummary)
        let window = TimeWindow.workday
        let utterances = await store.utterances(in: window.interval(workdayHours: defaults.workdayHours))
        guard utterances.count >= 3, assistantReady else { return }
        let answer = Answer(question: String(localized: "Workday summary"), window: window.title)
        answers.append(answer)
        await run(answer.id, question: Self.templates[0].question, window: window)
        guard let result = answers.first(where: { $0.id == answer.id }), result.error == nil, !result.text.isEmpty
        else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "Workday summary")
        content.body = String(result.text.replacingOccurrences(of: "**", with: "").prefix(400))
        content.userInfo = ["page": "ask"]
        let request = UNNotificationRequest(identifier: "workday-summary", content: content, trigger: nil)
        do { try await UNUserNotificationCenter.current().add(request) } catch { log.error("Notification failed: \(error)") }
    }

    // MARK: - Dock

    private var openWindows = 0

    /// Earshot shows in the Dock and Cmd-Tab while one of its windows is open, and hides again after.
    func windowOpened() {
        openWindows += 1
        NSApp.setActivationPolicy(.regular)
    }

    func windowClosed() {
        openWindows = max(0, openWindows - 1)
        if openWindows == 0 { NSApp.setActivationPolicy(.accessory) }
    }

    // MARK: - Speech models

    func download(_ model: SpeechModel) {
        guard downloads[model] == nil else { return }
        downloads[model] = 0
        downloadError = nil
        Task {
            do {
                try await model.download { fraction in
                    Task { @MainActor in
                        if self.downloads[model] != nil { self.downloads[model] = fraction }
                    }
                }
            } catch {
                downloadError = "\(model.title): \(error.localizedDescription)"
            }
            downloads[model] = nil
            modelsVersion += 1
        }
    }

    func deleteFiles(of model: SpeechModel) {
        do { try model.delete() } catch { downloadError = error.localizedDescription }
        modelsVersion += 1
    }
}

extension Source {
    var symbol: String { self == .microphone ? "mic" : "speaker.wave.2" }
    var title: String { self == .microphone ? String(localized: "Microphone") : String(localized: "System audio") }
}
