// OpenVision - VoiceAgentViewModel.swift
// MVVM: all voice-session orchestration for the main screen lives here — session lifecycle,
// command routing, live video, face intents, photo capture, TTS streaming, and history.
// VoiceAgentView renders this state and forwards user interactions; it holds no logic.
//
// The services are app-wide singletons; this ViewModel is their single orchestrator. Service
// callbacks capture self weakly — the services outlive any owner, so strong captures would pin
// the ViewModel forever.

import SwiftUI
import Speech

@MainActor
final class VoiceAgentViewModel: ObservableObject {

    // MARK: - Dependencies

    let settingsManager = SettingsManager.shared
    let glassesManager = GlassesManager.shared
    let voiceCommandService = VoiceCommandService.shared
    let geminiVision = GeminiVisionService.shared
    let geminiLive = GeminiLiveService.shared
    let openAIRealtime = OpenAIRealtimeService.shared
    let ttsService = TTSService.shared
    let soundService = SoundService.shared
    let audioCapture = AudioCaptureService()
    let audioPlayback = AudioPlaybackService()
    let sessionRecorder = SessionRecorder.shared
    let meetingNotes = MeetingNotesController.shared

    // MARK: - Published UI state

    private let liveSession = EdithSession()
    @Published var isSessionActive = false {
        didSet {
            if !isSessionActive {
                connectingSession = nil
                firstCommand = nil
                lastProcessedCommand = ""
                voiceCommandService.maintainConversation(false)
                reportImages = []
                lastFacts = []
                liveSession.end()
            } else {
                liveSession.show(liveStatusText)
            }
        }
    }
    @Published var agentState: AgentState = .idle {
        didSet {
            if isSessionActive && agentState != oldValue { liveSession.show(liveStatusText) }
        }
    }
    @Published var userTranscript = ""
    @Published var aiTranscript = ""
    @Published var currentToolName: String?
    @Published var errorMessage: String?
    /// Live Video Mode - uses Gemini Live or OpenAI Realtime for real-time audio + video
    @Published var isLiveVideoMode = false
    /// True when voice recognition is ready (audio engine running)
    @Published var isVoiceReady = false
    /// True while a POV demo recording (glasses video + mic audio) is in progress.
    @Published var rapportEdith = ""
    @Published var afficherRapport = false
    @Published var partagerRapport = false
    var reportImages: [Data] = []
    var lastFacts: [EdithFacts] = []
    private var pendingPDF: (String, [Data])?
    private var reportWithPhotos = true
    private var scanPages: [String]?
    private var readingOffset = 0
    private var rapportActif: UUID?
    @Published var shortcutID: String?
    @Published var relayTool: EdithEndpoint?
    @Published var edithPage: EdithPage = .home
    @Published var reportNotes = ""
    @Published var showDesk = false
    @Published var destination: EdithDestination?
    @Published var connections = false
    private let tracker = EdithTracker()
    private var targetID: UUID?
    private var analyzing = false
    private var lastAnalysis = Date.distantPast
    private var lastAlert = Date.distantPast
    private var seenScene: [UInt8]?
    var watchStartScene: [UInt8]?
    var watchReturned = false
    private var lastSituation = ""
    private var lastCalendarEvent = ""
    @Published var reportFile: URL?
    private var edithTurn = UUID()
    var lastSpeech = ""
    @Published var captionOriginal = ""
    @Published var captionTranslated = ""
    var complementTasks: [Task<Void, Never>] = []
    private var sessionUntil: Date?
    private var runningAutomation = false
    @Published var isRecording = false
    /// Transient status shown after a recording finishes ("Saved to Photos" / a failure). Auto-clears.
    @Published var recordingStatus: String?

    // MARK: - Internal state

    // De-dup: the last command we processed and when (drops duplicate recognizer emissions).
    private var lastProcessedCommand = ""
    private var lastProcessedAt = Date.distantPast
    private var connectingSession: UUID?
    private var firstCommand: String?
    private var hasRequestedSpeechAuth = false

    /// The live-video backend currently driving audio/video (Gemini or OpenAI Realtime).
    /// Set when live video mode starts; used by stop/callbacks so both backends route correctly.
    private var activeLiveService: (any LiveVideoService)?
    /// Prevents duplicate realtime transcripts from resetting the same conversation twice.
    private var isResettingLiveConversation = false
    private var conversationGeneration = 0
    private var backendTurnGeneration = 0

    /// Sentence-streaming TTS (Apple only): how many characters of the streamed reply have
    /// already been handed to the speech queue, and whether a streamed utterance is open.
    private var ttsStreamSpokenChars = 0
    private var ttsStreaming = false {
        didSet { if !ttsStreaming { streamingNeuralTTS = nil } }
    }
    /// The neural engine the open streamed reply started on (nil = Apple TTS). Captured once at
    /// beginStreaming so a Speech Engine change mid-reply can't send endStreaming to a different
    /// engine and leave the first one stuck speaking.
    private var streamingNeuralTTS: NeuralSpeechEngine?

    /// History: true after a user command was recorded, until its reply is recorded. Keeps
    /// system utterances ("Live video mode active", error prompts) out of the History tab.
    private var historyAwaitingReply = false
    /// A question put to the user mid-turn (a Hermes approval or clarifying question). The next
    /// captured utterance answers it instead of starting a new command.
    private var pendingAnswer: (id: UUID, continuation: CheckedContinuation<String?, Never>)?
    /// Starts the neural voice reading the open question; cancelled with the question.
    private var questionPrompt: Task<Void, Never>?
    /// History (live modes): last streamed AI turn already recorded, to dedupe turn-complete events.
    private var historyLastLiveReply = ""

    /// Frame counter for logging
    private var videoFrameCount: Int = 0

    // MARK: - Agent State

    enum AgentState: Equatable {
        case idle
        case connecting
        case listening
        case thinking
        case speaking
        case toolRunning
        case liveVideo  // Live video mode - Gemini handles audio + video

        var displayText: String {
            switch self {
            case .idle: return "Toucher pour démarrer"
            case .connecting: return "Connexion…"
            case .listening: return "À l’écoute…"
            case .thinking: return "Réflexion…"
            case .speaking: return "Réponse en cours…"
            case .toolRunning: return "Utilisation d’un outil…"
            case .liveVideo: return "Vidéo en direct"
            }
        }

        var accentColor: Color {
            switch self {
            case .idle: return .gray
            case .connecting: return .orange
            case .listening: return .blue
            case .thinking: return .purple
            case .speaking: return .green
            case .toolRunning: return .orange
            case .liveVideo: return .red  // Red for live video recording indicator
            }
        }
    }

    // MARK: - View lifecycle

    func onAppear() {
        setupVoiceCommandService()
        setupGlassesCallbacks()
        setupMeetingNotesCallbacks()
        preloadLocalModelIfNeeded()
        // Resume wake-word listening when returning to this screen. onDisappear stops it
        // (e.g. when navigating to Settings), and the one-time .task doesn't re-run on return —
        // so without this, the wake word stayed dead until you tapped the mic button.
        if isSessionActive && !interruptedListening && !micHalted {
            restoreListening()
        } else if !interruptedListening && !micHalted && voiceCommandService.authorizationStatus == .authorized && !voiceCommandService.isListening {
            startWakeWordListening()
        }
        if stopObserver == nil {
            stopObserver = NotificationCenter.default.addObserver(forName: .edithStopSession, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    self?.micHalted = true
                    self?.stopSession()
                    self?.voiceCommandService.stopListening()
                }
            }
        }
    }

    private var interruptedListening = false
    @Published private(set) var micHalted = false
    private var stopObserver: NSObjectProtocol?
    var liveStatusText: String {
        if micHalted { return "Micro coupé" }
        if interruptedListening { return "Écoute interrompue" }
        if isSessionActive && UIApplication.shared.applicationState != .active { return "Session en arrière-plan" }
        if agentState == .listening && !voiceCommandService.isListening { return "Micro inactif" }
        return agentState.displayText
    }
    private var backgroundAudio: Bool {
        UserDefaults.standard.object(forKey: "edith.continueAudio") as? Bool ?? true
    }

    func onDisappear() {
        if isSessionActive && backgroundAudio { return }
        if isSessionActive && !isLiveVideoMode && !isRecording { stopSession() }
        voiceCommandService.stopListening()
    }

    func sceneChanged(_ phase: ScenePhase) {
        if phase == .active {
            voiceCommandService.maintainConversation(false)
            liveSession.show(isSessionActive ? liveStatusText : nil)
            retryPendingPDF()
        }
        guard !meetingNotes.isActive, !isRecording, !isLiveVideoMode else { return }
        if phase == .background {
            voiceCommandService.maintainConversation(isSessionActive && backgroundAudio)
            if isSessionActive && backgroundAudio { liveSession.show("Session en arrière-plan") }
            if isSessionActive && !backgroundAudio { stopSession() }
            if !isSessionActive { voiceCommandService.stopListening() }
        } else if phase == .active && !interruptedListening && !micHalted {
            restoreListening()
        }
    }

    func audioInterrupted(_ notification: Notification) {
        guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let kind = AVAudioSession.InterruptionType(rawValue: raw),
              !meetingNotes.isActive, !isRecording, !isLiveVideoMode else { return }
        switch kind {
        case .began:
            guard voiceCommandService.isListening else { return }
            interruptedListening = true
            voiceCommandService.stopListening()
            if isSessionActive { liveSession.show("Écoute interrompue") }
        case .ended:
            guard interruptedListening else { return }
            interruptedListening = false
            let flags = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            if AVAudioSession.InterruptionOptions(rawValue: flags).contains(.shouldResume) {
                restoreListening()
            } else if isSessionActive {
                stopSession()
                voiceCommandService.stopListening()
                errorMessage = "Écoute interrompue. Touche la sphère pour reprendre."
            }
        @unknown default: break
        }
    }

    private func restoreListening() {
        guard !micHalted, !voiceCommandService.microphoneRunning, !meetingNotes.isActive,
              !isRecording, !isLiveVideoMode else { return }
        let foreground = UIApplication.shared.applicationState == .active
        guard foreground || (backgroundAudio && isSessionActive) else { return }
        if voiceCommandService.isListening { voiceCommandService.stopListening() }
        guard isSessionActive else {
            if foreground { startWakeWordListening() }
            return
        }
        guard agentState != .connecting else { return }
        applyPreferredAudioRoute()
        do {
            try voiceCommandService.startListening()
            if agentState == .listening { voiceCommandService.enterConversationMode() }
        } catch {
            stopSession()
            errorMessage = "Micro indisponible. Reviens dans Édith pour reprendre."
        }
    }

    // MARK: - Observed state changes (forwarded from the view's onChange hooks)

    func ttsSpeakingChanged(_ isSpeaking: Bool) {
        if isSpeaking {
            agentState = .speaking
            // Pause barge-in detection while TTS is playing
            // (prevents microphone picking up TTS and triggering interruption)
            voiceCommandService.isBargeInPaused = true
        } else {
            // Playback finished — closes the turn and publishes it to the metrics sinks.
            MetricsCollector.shared.markSpokeDone()
            commandTurnActive = false   // reply fully played; ambient narration may resume

            // Resume barge-in detection
            voiceCommandService.isBargeInPaused = false

            if isSessionActive {
                agentState = .listening
                resumeListeningAfterSpeaking()
            } else {
                agentState = .idle
            }
        }
    }

    // Neural voices (Kokoro, Grok) drive the same speaking-state flow as Apple TTS: keep the recognizer running
    // (in .processing) with barge-in paused so it stays in the conversation loop, then enter
    // conversation mode when playback finishes. (Don't stopListening — that trips the .idle
    // session-teardown observer and ends the conversation after every reply.)
    func neuralSpeakingChanged(_ speaking: Bool) {
        // Each neural engine reports separately. One finishing (say a Kokoro preview, or an ambient
        // line) mustn't end the turn while another is still speaking a reply.
        if !speaking && NeuralSpeech.isAnySpeaking { return }
        if speaking {
            agentState = .speaking
            voiceCommandService.isBargeInPaused = true
        } else {
            // Neural engines have their OWN speaking-state callback, so instrumenting only
            // ttsSpeakingChanged left every Kokoro/Grok turn unpublished — device metrics kept
            // flowing while turn metrics silently vanished whenever Kokoro was selected.
            MetricsCollector.shared.markSpokeDone()
            commandTurnActive = false   // reply fully played; ambient narration may resume

            voiceCommandService.isBargeInPaused = false
            if isSessionActive {
                agentState = .listening
                resumeListeningAfterSpeaking()
            } else {
                agentState = .idle
            }
        }
    }

    /// Control thinking sound based on agent state.
    func agentStateChanged(_ newState: AgentState) {
        if newState == .thinking || newState == .toolRunning {
            soundService.startThinkingSound()
        } else {
            soundService.stopThinkingSound()
        }
    }

    func voiceStateChanged(_ newState: VoiceCommandService.ListeningState) {
        print("[VoiceAgent] VoiceCommandService state changed to: \(newState)")
        switch newState {
        case .idle:
            // In live video mode, a silence timeout must NOT end the mode — the user expects
            // to keep asking questions (camera stays on) until they say "stop video". Re-arm
            // conversation mode so the next question is heard without a fresh wake word.
            if isLiveVideoMode {
                print("[VoiceAgent] Idle during live video — re-arming conversation mode")
                voiceCommandService.enterConversationMode()
                agentState = .liveVideo
                return
            }
            // A real conversation end is the recognizer going idle *while we were listening*
            // for the user (silence timeout). An .idle in any other state (.connecting startup,
            // .thinking/.toolRunning command processing, .speaking a reply) is a transient from
            // our own stop/restart — e.g. the camera capture restarts the recognizer mid-command
            // — and must NOT tear the session down. (This is what left the wake word dead after a
            // face/camera command: the restart flipped to .idle during .thinking and killed the
            // session, so the post-reply audio rebuild never ran.)
            if isSessionActive && agentState == .listening && !interruptedListening {
                print("[VoiceAgent] Voice service idle, stopping session")
                cancelPendingAnswer()
                isSessionActive = false
                agentState = .idle
                // Disconnect AI backend
                Task {
                    switch settingsManager.settings.aiBackend {
                    case .openClaw:
                        await OpenClawService.shared.disconnect()
                    case .geminiLive:
                        await GeminiLiveService.shared.disconnect()
                    case .openAI, .grok, .hermes:
                        break   // stateless HTTP — nothing to disconnect
                    case .appleFoundation:
                        break   // OS-managed — nothing to disconnect
                    case .localGemma:
                        // Keep the on-device model LOADED so the next "Ok Vision" is instant.
                        // Unloading + reloading the ~3.6GB model per conversation was the cause
                        // of the "connecting…" lag and hangs. It stays resident until the app
                        // backgrounds or the user switches backend.
                        break
                    }
                }
            }
        case .listening, .conversationMode:
            // Keep the live indicator up in live video mode (don't clobber it back to
            // plain .listening, which would let the next idle tear the session down).
            if isLiveVideoMode {
                agentState = .liveVideo
            } else if ttsService.isSpeaking || NeuralSpeech.isAnySpeaking {
                // The recognizer restarts (→ conversation mode) mid-reply for barge-in; don't
                // let that flip the UI to "Listening" while the assistant is still speaking.
                agentState = .speaking
            } else if isSessionActive {
                agentState = .listening
            }
        case .processing:
            agentState = .thinking
        }
    }

    // MARK: - Session lifecycle

    func toggleSession() {
        if isSessionActive {
            stopSession()
        } else {
            startSession()
        }
    }

    func startSession() {
        startSession(preservingWakeTurn: false)
    }

    private func startSession(preservingWakeTurn: Bool) {
        // Meeting notes own the mic and the audio route until they stop.
        guard !meetingNotes.isActive else {
            errorMessage = "Termine d’abord la prise de notes."
            return
        }
        // Check configuration
        guard settingsManager.settings.isCurrentBackendConfigured else {
            errorMessage = "Configure \(settingsManager.settings.aiBackend.displayName) dans les réglages."
            return
        }

        interruptedListening = false
        micHalted = false
        isSessionActive = true
        let minutes = UserDefaults.standard.object(forKey: "edith.sessionMinutes") as? Int ?? 30
        sessionUntil = Date().addingTimeInterval(TimeInterval(max(5, minutes) * 60))
        agentState = .connecting

        // Model memory follows the History conversation window (5-min inactivity), NOT the wake
        // session — every "Ok Vision" starts a new session, so clearing here made "what were we
        // just talking about?" fail seconds after the previous answer. Only reset memory when
        // enough time has passed that History would start a new conversation anyway.
        if !ConversationManager.shared.isCurrentConversationFresh {
            ConversationContext.shared.clear()
            AppleFoundationService.shared.resetContext()
        }

        let session = UUID()
        connectingSession = session
        firstCommand = nil
        // Reopening the microphone here would discard the partial wake utterance.
        if !preservingWakeTurn { configureAudioForGlasses() }

        // Connect to AI backend
        Task {
            do {
                switch settingsManager.settings.aiBackend {
                case .openClaw:
                    try await OpenClawService.shared.connect()
                    // Note: Streaming NOT auto-started in OpenClaw mode
                    // User says "start video stream" → startLiveVideoMode()
                    // User says "take a photo" → captureAndSendPhoto() starts streaming on-demand

                case .openAI:
                    try await OpenAIService.shared.connect()
                    // Stateless HTTP — photos are captured on-demand like OpenClaw.

                case .grok:
                    try await GrokService.shared.connect()
                    // Stateless HTTP — photos are captured on-demand like OpenAI.

                case .hermes:
                    try await HermesService.shared.connect()
                    // Stateless HTTP to the user's Hermes server — photos on demand like OpenAI.

                case .appleFoundation:
                    try await AppleFoundationService.shared.connect()
                    // On-device Apple model — text only; camera commands guide to a cloud backend.

                case .geminiLive:
                    try await GeminiLiveService.shared.connect()
                    // Start glasses streaming for Gemini Live mode
                    if glassesManager.isRegistered && !glassesManager.isStreaming {
                        print("[VoiceAgent] Starting glasses stream for Gemini Live...")
                        await glassesManager.startStreaming()
                    }

                case .localGemma:
                    // On-device Gemma: load the model (must be downloaded first).
                    // Text-only in Phase 1 — no glasses streaming needed.
                    try await GemmaLocalService.shared.connect(
                        modelId: settingsManager.settings.localGemmaModelId
                    )
                }

                guard isSessionActive, connectingSession == session else { return }
                connectingSession = nil
                agentState = .listening
                userTranscript = ""
                aiTranscript = ""

                // Start voice command listening for speech capture
                if voiceCommandService.authorizationStatus == .authorized {
                    if !voiceCommandService.isListening {
                        try? voiceCommandService.startListening()
                    }
                    if let command = firstCommand {
                        firstCommand = nil
                        voiceCommandService.onCommandCaptured?(command)
                    } else if preservingWakeTurn && voiceCommandService.state == .listening {
                        voiceCommandService.continueWakeTurn()
                    } else {
                        voiceCommandService.enterConversationMode()
                    }
                } else {
                    errorMessage = "Reconnaissance vocale non autorisée"
                }

            } catch {
                guard connectingSession == session else { return }
                errorMessage = "Échec de la connexion. \(error.localizedDescription)"
                isSessionActive = false
                agentState = .idle
                if preservingWakeTurn {
                    voiceCommandService.exitConversationMode()
                    speakResponse("La connexion au moteur a échoué. Vérifie les réglages.")
                }
            }
        }
    }

    /// Resume listening after a spoken response ends — camera and text commands end identically:
    /// the persistent audio engine keeps running through a capture (never torn down — a rebuild
    /// would force a fresh Bluetooth HFP negotiation the glasses can't service right after
    /// streaming, leaving the mic deaf). Conversation mode's silence timeout then returns to idle.
    private func resumeListeningAfterSpeaking() {
        voiceCommandService.enterConversationMode()
    }

    /// Apply the preferred audio route: the glasses' Bluetooth mic + speaker when the user wants it
    /// and they're the connected audio device, otherwise the phone's built-in mic + loud speaker.
    /// Attempting glasses is what makes iOS expose the HFP mic — so we try it directly rather than
    /// pre-checking availability (which can't see HFP until it's allowed). Returns true on glasses.
    @discardableResult
    private func applyPreferredAudioRoute() -> Bool {
        // Never pick the glasses HFP mic while the camera is streaming: video saturates the
        // Bluetooth link, so the SCO audio channel can't be serviced. configureForGlasses() can
        // still "succeed" in that state, but the mic is deaf — commands are never transcribed
        // (seen when recording starts the stream before a wake-word session). Phone mic instead.
        if settingsManager.settings.preferGlassesMic, glassesManager.isRegistered,
           !glassesManager.isStreaming,
           (try? AudioSessionManager.shared.configureForGlasses()) == true {
            return true
        }
        // Glasses mic off, glasses not connected as audio, or no HFP input available → phone.
        // Loud speaker so spoken replies are audible (not the quiet earpiece).
        print("[VoiceAgent] Using iPhone mic + speaker (glasses mic off or unavailable)")
        try? AudioSessionManager.shared.configureForPhone()
        return false
    }

    private func configureAudioForGlasses() {
        // If we're already on the glasses' Bluetooth (HFP) route and still listening, do NOT tear
        // the audio session down and re-activate it. That re-activation renegotiates the HFP SCO
        // link, which the glasses render as a "Bluetooth connecting/closing" blip — heard on every
        // wake after the first (the route stays on HFP between sessions, so the re-config is pure
        // churn). Skipping it keeps SCO stable, so the wake chime plays cleanly each time.
        if settingsManager.settings.preferGlassesMic, glassesManager.isRegistered,
           !glassesManager.isStreaming,   // HFP is deaf while the camera streams — reconfigure to phone
           AudioSessionManager.shared.isBluetoothHFPActive, voiceCommandService.isListening {
            return
        }
        let wasListening = voiceCommandService.isListening
        if wasListening { voiceCommandService.stopListening() }
        applyPreferredAudioRoute()
        if wasListening {
            try? voiceCommandService.startListening()
        }
    }

    func stopSession() {
        sessionUntil = nil
        targetID = nil
        seenScene = nil
        EdithDesk.shared.monitoring = ""
        edithTurn = UUID()
        rapportActif = nil
        cancelComplement()
        cancelPendingAnswer()
        // If in live video mode, stop it first
        if isLiveVideoMode {
            Task {
                await stopLiveVideoMode()
            }
        }

        Task {
            switch settingsManager.settings.aiBackend {
            case .openClaw:
                await OpenClawService.shared.disconnect()
            case .geminiLive:
                await GeminiLiveService.shared.disconnect()
            case .openAI, .grok:
                break   // stateless HTTP — nothing to disconnect
            case .hermes:
                // Stop the gateway turn too, or the next request finds it still running.
                await HermesGatewayClient.shared.interrupt()   // no-op in API-key mode
            case .appleFoundation:
                break   // OS-managed — nothing to disconnect
            case .localGemma:
                // Keep the on-device model loaded — see note in the .idle handler. Reloading it
                // per conversation was what made "Ok Vision" slow/flaky.
                break
            }

            // Stop glasses streaming (turns off LED)
            if glassesManager.isStreaming {
                print("[VoiceAgent] Stopping glasses stream...")
                await glassesManager.stopStreaming()
            }
        }

        // Stop any ongoing TTS
        ttsService.stop()
        NeuralSpeech.stopAll()

        // Set session inactive FIRST to prevent callbacks from processing
        isSessionActive = false
        agentState = .idle
        liveSession.end()

        // The idle wake word is only needed in the foreground.
        if !micHalted && settingsManager.settings.wakeWordEnabled && UIApplication.shared.applicationState == .active {
            // Exit conversation mode but keep listening for wake word
            voiceCommandService.exitConversationMode()
        } else {
            // Wake word disabled - stop listening entirely to prevent
            // processing speech after session ends
            voiceCommandService.stopListening()
        }
        userTranscript = ""
        aiTranscript = ""
        currentToolName = nil
        isLiveVideoMode = false
    }

    /// Full stop for "Ok Vision stop": silence all output, cancel any in-flight generation, and go
    /// quiet back to wake-word listening. The recognizer buffer is already reset by
    /// VoiceCommandService (so the stale transcript can't re-fire); here we just halt + end the turn.
    private func performFullStop() {
        rapportActif = nil
        // "Ok Vision stop" is an interruption too: the user cut the reply off. Close the turn
        // deterministically before stopping the engines — delivered-then-stopped turns finish
        // here (markSpokeDone is gated on firstAudio); a stop mid-thinking leaves the turn open
        // to be recorded as failed by the next beginTurn.
        MetricsCollector.shared.markInterrupted()
        MetricsCollector.shared.markSpokeDone()
        cancelPendingAnswer()
        commandTurnActive = false
        ttsService.stop()
        NeuralSpeech.stopAll()
        audioPlayback.stop()
        ttsStreaming = false

        Task {
            switch settingsManager.settings.aiBackend {
            case .openClaw: await OpenClawService.shared.interrupt()
            case .geminiLive: await GeminiLiveService.shared.interrupt()
            case .openAI, .grok: break   // single request/response — nothing to interrupt
            case .hermes: await HermesGatewayClient.shared.interrupt()   // no-op in API-key mode
            case .appleFoundation: AppleFoundationService.shared.interrupt()
            case .localGemma: GemmaLocalService.shared.interrupt()
            }
        }

        // In live video mode, a stop means SHUT UP, not "tear down my camera session" — the
        // same rule as the command-level matcher, applied to the mid-reply stop-phrase route.
        // (Verified on device: "Ok Vision stop" during a reply used to exit the whole mode.)
        // "Stop video" remains the exit phrase.
        if isLiveVideoMode {
            NSLog("[OV] live: stop phrase — silenced, staying in live mode")
            voiceCommandService.enterConversationMode()
            agentState = .liveVideo
            return
        }

        // Go quiet: end the turn, return to wake-word idle. Say "Ok Vision" to start again.
        userTranscript = ""
        aiTranscript = ""
        currentToolName = nil
        isSessionActive = false
        agentState = .idle
    }

    // MARK: - Voice Command Setup

    /// Warm up the on-device model in the background so the FIRST "Ok Vision" is instant
    /// (no multi-second load on wake). Only when Local Gemma is the selected, downloaded backend.
    private func preloadLocalModelIfNeeded() {
        guard settingsManager.settings.aiBackend == .localGemma,
              settingsManager.settings.localGemmaModelReady else { return }
        Task {
            do {
                try await GemmaLocalService.shared.connect(modelId: settingsManager.settings.localGemmaModelId)
                print("[VoiceAgent] Local model preloaded — wake word will be instant")
            } catch {
                print("[VoiceAgent] Local model preload failed: \(error.localizedDescription)")
            }
        }
    }

    /// Request speech recognition authorization
    func requestSpeechAuthorization() async {
        guard !hasRequestedSpeechAuth else { return }
        hasRequestedSpeechAuth = true

        let authorized = await voiceCommandService.requestAuthorization()
        if authorized {
            print("[VoiceAgent] Speech recognition authorized")
            startWakeWordListening()
        } else {
            print("[VoiceAgent] Speech recognition not authorized")
            errorMessage = "Autorise la reconnaissance vocale dans les réglages."
        }
    }

    /// Setup voice command service callbacks
    private func setupVoiceCommandService() {
        print("[VoiceAgent] Setting up voice command callbacks")

        // Interruptible whenever the assistant holds the floor. This gate exists to stop the
        // reply's own audio (heard through the mic) from false-triggering the wake word — so it
        // must be true exactly when the assistant is producing output:
        //  - a reply speaking on EITHER engine. Checking only Apple TTS left barge-in dead for
        //    every Kokoro user: "Ok Vision stop" did nothing while Kokoro spoke.
        //  - generation still thinking: no reply audio exists yet, so a wake word heard then is
        //    genuinely the user — and it's the only way to cancel a long generation by voice.
        voiceCommandService.shouldAllowInterrupt = { [weak self] in
            guard let self else { return false }
            return self.ttsService.isSpeaking
                || NeuralSpeech.isAnySpeaking
                || self.agentState == .thinking
        }

        // Wake word detected
        voiceCommandService.onWakeWordDetected = { [weak self] in
            guard let self else { return }
            print("[VoiceAgent] Wake word detected!")
            HapticFeedback.medium()
            self.soundService.playWakeWordSound()

            // If TTS is speaking, stop it immediately (interrupt)
            if self.ttsService.isSpeaking || NeuralSpeech.isAnySpeaking {
                print("[VoiceAgent] Stopping TTS due to wake word interrupt")
                // Also an interruption: the user said the wake word over a reply in progress.
                MetricsCollector.shared.markInterrupted()
                // Close the turn NOW, deterministically: delivered-then-cut-off turns finish
                // here (markSpokeDone is gated on firstAudio); pre-audio ones stay open and are
                // recorded as failed by the next beginTurn. Leaving this to the engine's async
                // speaking-changed callback raced the next turn's speechEnd.
                MetricsCollector.shared.markSpokeDone()
                self.ttsService.stop()
                self.ttsStreaming = false   // keep flag in sync with the cleared stream
                NeuralSpeech.stopAll()
                self.audioPlayback.stop()
                // Cancel any in-flight on-device generation too — otherwise its next streamed
                // token would immediately restart speech we just stopped.
                GemmaLocalService.shared.interrupt()
                self.agentState = .listening
            }

            // Mark the session active before a single final recognition result is delivered.
            if !self.isSessionActive {
                self.startSession(preservingWakeTurn: true)
            }
        }

        // "Ok Vision stop" during a reply → full stop, go quiet (the recognizer is already reset
        // to wake-word idle by VoiceCommandService; here we just halt output + end the turn).
        voiceCommandService.onStopCommand = { [weak self] in
            print("[VoiceAgent] Full stop requested")
            self?.performFullStop()
        }

        HermesGatewayClient.shared.cancelQuestion = { [weak self] in
            self?.cancelPendingAnswer()
        }
        HermesGatewayClient.shared.askUser = { [weak self] prompt in
            await self?.askUser(prompt)
        }

        // Command captured
        voiceCommandService.onCommandCaptured = { [weak self] (command: String) in
            guard let self else { return }
            print("[VoiceAgent] Command captured: \(command)")

            // IMPORTANT: Only process commands when session is active
            // This prevents processing stale commands after session ends
            guard self.isSessionActive else {
                print("[VoiceAgent] Ignoring command - session not active")
                return
            }
            if self.connectingSession != nil {
                let key = EdithDesk.normalize(command)
                if ["coupe le micro", "termine la session", "arrete la session", "annule", "stop"].contains(key) {
                    self.stopSession()
                    if key == "coupe le micro" { self.voiceCommandService.stopListening() }
                } else {
                    self.firstCommand = command
                }
                return
            }

            if MeetingNotesLogic.isNewConversationCommand(command) {
                let now = Date()
                if command == self.lastProcessedCommand && now.timeIntervalSince(self.lastProcessedAt) < 1.2 { return }
                self.lastProcessedCommand = command
                self.lastProcessedAt = now
                Task { await self.startNewConversation() }
                return
            }

            // An answer to a question the agent asked mid-turn, not a new command.
            if self.pendingAnswer != nil, self.settingsManager.settings.aiBackend != .hermes {
                self.cancelPendingAnswer()   // backend switched mid-question: this is a new command
            }
            if let pending = self.pendingAnswer {
                self.pendingAnswer = nil
                self.userTranscript = command
                self.agentState = .thinking   // Hermes carries on with the answer
                pending.continuation.resume(returning: command)
                return
            }

            self.userTranscript = command
            // Suspend ambient narration for the WHOLE turn (through reply playback).
            self.commandTurnActive = true
            // And CANCEL any in-flight ambient inference right now — describeFrame checks
            // Task.isCancelled per token, so the GPU frees within one decode step instead of
            // the question queueing ~4s behind a caption nobody asked for.
            if self.watchTask != nil { self.startWatchLoop() }

            // Telemetry: the turn is now the backend's problem — everything after this is
            // think time, and everything before it was endpointing.
            //
            // The model must be the one ACTUALLY LOADED, not `settings.localGemmaModelId`:
            // that setting is the *selected local model* and doesn't change when the active
            // backend is Apple Intelligence or a cloud service, so turns served by something
            // else were mislabelled as the local model — which made model comparisons in
            // Grafana quietly meaningless.
            let backend = self.settingsManager.settings.aiBackend
            MetricsCollector.shared.markCommit(
                backend: backend.rawValue,
                model: backend == .localGemma ? GemmaLocalService.shared.activeModelId : nil,
                ttsEngine: self.usingAppleTTS ? "apple" : self.settingsManager.settings.ttsEngine.rawValue
            )

            // History: every captured command is a user message (Meta AI records all glasses
            // prompts to its History tab; same idea, on-device).
            ConversationManager.shared.addUserMessage(command)
            self.historyAwaitingReply = true

            // Send command to AI backend
            Task {
                await self.sendCommand(command)
            }
        }

        // Barge-in (user interrupts AI)
        voiceCommandService.onInterruption = { [weak self] in
            guard let self else { return }
            print("[VoiceAgent] Barge-in detected")
            // Interruption rate is a satisfaction signal: users talk over an agent that is slow,
            // wrong, or too verbose. Recorded on the turn being interrupted.
            // Talking over a question Hermes asked is answering it early: stop reading it out but
            // keep the question open (and the turn running) for what they say.
            if self.pendingAnswer != nil {
                self.ttsService.stop()
                NeuralSpeech.stopAll()
                return
            }
            MetricsCollector.shared.markInterrupted()

            // Stop TTS immediately
            self.ttsService.stop()
            NeuralSpeech.stopAll()

            // Stop current AI response
            Task {
                switch self.settingsManager.settings.aiBackend {
                case .openClaw:
                    await OpenClawService.shared.interrupt()
                case .geminiLive:
                    await GeminiLiveService.shared.interrupt()
                case .openAI, .grok:
                    break   // single request/response — nothing to interrupt
                case .hermes:
                    await HermesGatewayClient.shared.interrupt()   // no-op in API-key mode
                case .appleFoundation:
                    AppleFoundationService.shared.interrupt()
                case .localGemma:
                    GemmaLocalService.shared.interrupt()
                }
            }
        }

        // Conversation timeout (user didn't speak after AI response)
        voiceCommandService.onConversationTimeout = { [weak self] in
            guard let self else { return }
            // In live video mode, silence must not end the session — the .idle state handler
            // re-arms conversation mode so the user can keep asking until they say "stop video".
            if self.isLiveVideoMode {
                print("[VoiceAgent] Conversation timeout during live video — staying live")
                return
            }
            if self.pendingAnswer != nil {
                // Silence answers a Hermes question with no, but its turn and the session go on.
                print("[VoiceAgent] Conversation timeout during a Hermes question - answering no")
                self.cancelPendingAnswer()
                self.agentState = .thinking
                return
            }
            print("[VoiceAgent] Conversation timeout - returning to idle")
            self.stopSession()
        }

        // Setup AI service callbacks for responses
        setupAIServiceCallbacks()

        print("[VoiceAgent] Voice command callbacks setup complete")
    }

    /// Setup AI service callbacks for receiving responses
    private func setupAIServiceCallbacks() {
        // Shared reply/state wiring — every AIBackend reports through the same two callbacks,
        // so wire them once for all. (Gemini Live is a streaming session and delivers replies
        // via its own transcription callbacks below; its protocol callbacks are inert.)
        for backend in AIBackendRegistry.all {
            backend.onAgentMessage = { [weak self] (message: String) in
                guard let self else { return }
                // In local live video mode replies must flow even if the session timer lapsed
                // while the user was silently looking around.
                guard self.backendTurnGeneration == self.conversationGeneration else { return }
                guard self.isSessionActive || self.isLiveVideoMode else { return }
                self.aiTranscript = message
                // Reply text is final. For non-streaming backends this is also the first output
                // we ever saw, and markFirstToken is first-wins, so it stays accurate either way.
                MetricsCollector.shared.markFirstToken()
                MetricsCollector.shared.markGenerationDone()
                if self.ttsStreaming {
                    // A streamed utterance is open (local model + Apple TTS pipelining):
                    // flush the unspoken tail and close the session.
                    self.feedStreamingSpeech(message, isFinal: true)
                } else {
                    self.speakResponse(message)
                }
            }
            backend.onProcessingChanged = { [weak self] (isProcessing: Bool) in
                guard let self else { return }
                if isProcessing {
                    self.backendTurnGeneration = self.conversationGeneration
                    self.agentState = .thinking
                    // New reply: reset the sentence-streaming cursor for a clean start.
                    self.ttsStreaming = false
                    self.ttsStreamSpokenChars = 0
                } else {
                    // Generation ended (always fires via defer, even when interrupted/superseded).
                    // If a streamed utterance is still open, onAgentMessage never fired to close it —
                    // close it here so streamingActive/isSpeaking don't stick true and freeze the
                    // wake-word listener (queued sentences still drain and reset isSpeaking).
                    if self.ttsStreaming {
                        // Close whichever engine has the open utterance — leaving a neural one open
                        // would strand isSpeaking true and freeze the wake-word listener.
                        if let neuralTTS = self.streamingNeuralTTS {
                            neuralTTS.endStreaming()
                        } else {
                            self.ttsService.endStreaming()
                        }
                        self.ttsStreaming = false
                    }
                    if !self.ttsService.isSpeaking && !NeuralSpeech.isAnySpeaking {
                        // Turn produced no speech (error/interrupt) — release the narration hold.
                        self.commandTurnActive = false
                    }
                    if self.agentState == .thinking
                        && !self.ttsService.isSpeaking && !NeuralSpeech.isAnySpeaking {
                        // Return to the live video indicator, not plain listening, while in live mode.
                        self.agentState = self.isLiveVideoMode ? .liveVideo
                            : (self.isSessionActive ? .listening : .idle)
                    }
                }
            }
        }

        // Local Gemma extra: token streaming (pipelines Apple TTS behind generation).
        GemmaLocalService.shared.onPartialResponse = { [weak self] (partial: String) in
            guard let self else { return }
            guard self.isSessionActive || self.isLiveVideoMode else { return }
            // Show tokens as they stream so it doesn't look stuck on "thinking".
            self.aiTranscript = partial
            // First streamed token: the boundary between "backend thinking" and "producing".
            MetricsCollector.shared.markFirstToken()
            // Apple TTS: start speaking completed sentences as they arrive (pipeline speech
            // behind generation) instead of waiting for the whole reply. Big perceived speedup,
            // and Apple TTS isn't on the GPU so it doesn't fight the on-device model.
            if self.canStreamSpeech { self.feedStreamingSpeech(partial, isFinal: false) }
        }

        // OpenClaw extras: tool status + device-side tool calls.
        OpenClawService.shared.onToolStatusChanged = { [weak self] (toolName: String?, isRunning: Bool) in
            guard let self else { return }
            print("[VoiceAgent] Tool status: \(toolName ?? "none"), running: \(isRunning)")
            self.currentToolName = toolName
            if isRunning {
                self.agentState = .toolRunning
            }
        }

        // Handle tool calls (e.g., take_photo)
        OpenClawService.shared.onToolCall = { [weak self] (toolName: String, args: [String: Any], completion: @escaping (String) -> Void) in
            guard let self else { return }
            print("[VoiceAgent] Tool call: \(toolName) with args: \(args)")

            switch toolName {
            case "take_photo", "capture_photo", "take_picture":
                // Capture photo from glasses
                Task { @MainActor in
                    await self.handleTakePhotoTool(completion: completion)
                }

            case "describe_scene", "what_do_you_see", "look":
                // Query Gemini Vision for scene description
                Task { @MainActor in
                    await self.handleDescribeSceneTool(args: args, completion: completion)
                }

            default:
                print("[VoiceAgent] Unknown tool: \(toolName)")
                completion("Tool '\(toolName)' is not available on this device.")
            }
        }

        // Gemini Live callbacks (for Gemini Live mode, not hybrid)
        GeminiLiveService.shared.onOutputTranscription = { [weak self] (text: String) in
            self?.aiTranscript = text
        }

        GeminiLiveService.shared.onTurnComplete = { [weak self] in
            guard let self else { return }
            // Cloud live turns can only be COUNTED: the server does VAD, so the client never
            // sees when the user stopped speaking and a perceived-latency figure would be
            // fabricated. Counting keeps live-mode usage visible without inventing numbers.
            MetricsCollector.shared.count("live_turn_gemini")
            self.agentState = self.isSessionActive ? .listening : .idle
            self.voiceCommandService.enterConversationMode()
            // History: persist this Gemini Live exchange (transcript only, no frames).
            self.recordLiveTurn()
        }
    }

    /// Start listening for wake word
    private func startWakeWordListening() {
        guard !interruptedListening, UIApplication.shared.applicationState != .background,
              settingsManager.settings.wakeWordEnabled else { return }
        guard voiceCommandService.authorizationStatus == .authorized else { return }

        // Configure audio for glasses before starting to listen
        configureAudioForGlasses()

        do {
            try voiceCommandService.startListening()
            isVoiceReady = true
            print("[VoiceAgent] Started wake word listening - READY")
        } catch {
            print("[VoiceAgent] Failed to start listening: \(error)")
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Command routing

    /// Send command to AI backend
    nonisolated static func demandeRapport(_ demande: String) -> Bool {
        let normal = demande.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "fr_FR"))
        let tokens = normal.split(whereSeparator: { !$0.isLetter }).map(String.init)
        let mots = Set(tokens)
        guard mots.isDisjoint(with: ["non", "ne", "pas", "annule", "sans", "jamais"]),
              mots.contains("rapport"), !mots.isDisjoint(with: ["fais", "fait", "redige", "prepare", "genere", "cree"]),
              !mots.contains("reunion"), !mots.contains("annuler") else { return false }
        let contexte = tokens.joined(separator: " ")
        return ["je regarde", "je vois", "tu vois", "devant moi", "visuel", "cette scene",
                "cette image", "cette photo", "ce document", "ce que tu regardes", "cet ecran", "cette installation", "ce que j ai sous les yeux"]
            .contains { contexte.contains($0) }
    }

    private func produireRapport(_ demande: String, followUp: Bool = false, extraAngle: Bool = false) async {
        guard EdithPlugins.shared.enabled("local.report") else {
            speakResponse("Le plugin rapport est désactivé.")
            return
        }
        guard rapportActif == nil, !EdithDesk.shared.busy else { speakResponse("Traitement en cours."); return }
        guard followUp || extraAngle || glassesManager.isRegistered else {
            speakResponse("Connecte les lunettes pour que je puisse prendre une image.")
            return
        }
        if followUp && lastFacts.isEmpty && reportImages.isEmpty {
            speakResponse("Demande d’abord un rapport photo dans cette session.")
            return
        }
        let id = UUID()
        rapportActif = id
        defer { if rapportActif == id { rapportActif = nil } }
        agentState = .thinking
        let alreadyStreaming = glassesManager.isStreaming
        var facts = (followUp && !extraAngle) ? lastFacts : []
        if extraAngle || (!followUp) {
            speakResponse(extraAngle ? "Je prends un autre angle. Nouvel envoi seulement si un service distant est autorisé." : "Je prends une nouvelle photo des lunettes.")
            if let frame = await detailedFrame(), !frame.isEmpty {
                let item = await EdithQuality.facts(frame)
                if extraAngle { facts.append(item) } else { facts = [item] }
            }
        }
        if !alreadyStreaming && !isLiveVideoMode && glassesManager.isStreaming {
            await glassesManager.stopStreaming()
        }
        guard rapportActif == id, isSessionActive else { return }
        guard !facts.isEmpty else {
            speakResponse("Je n’ai pas reçu d’image récente des lunettes. Aucun envoi effectué.")
            return
        }
        lastFacts = facts
        reportImages = facts.map(\.jpeg)
        if let first = facts.first, !first.quality.usable, !followUp {
            let local = EdithReport.local(objective: demande, facts: facts, includePhotos: true)
            setReport(local, images: facts.map(\.jpeg))
            speakResponse(first.quality.advice + " Je conserve les faits déjà lisibles. Dis « Ajoute un autre angle » pour une seule reprise, ou utilise une photo de l’iPhone, Photos, une capture d’écran ou un fichier partagé.")
            return
        }
        let local = EdithReport.local(objective: demande, facts: facts, includePhotos: reportWithPhotos)
        let chatgpt = !EdithPrivacy.offline
            && UserDefaults.standard.bool(forKey: "edith.rapports")
            && OAuthTokenStore.shared.isSignedIn(ChatGPTSubscription.provider)
        let relais = !EdithPrivacy.offline
            && UserDefaults.standard.bool(forKey: "edith.rapports.relais")
            && EdithPlugins.shared.enabled(.vision)
        do {
            if chatgpt {
                speakResponse("J’envoie les vues à ChatGPT, avec ton autorisation.")
                let query = followUp ? "Réponds uniquement à la question sur les mêmes vues, avec preuves visibles et limites. Question de suivi — " + demande : demande
                let result = try await OpenAIService.shared.rapportVisuel(query, images: facts.map(\.jpeg))
                guard rapportActif == id, isSessionActive else { return }
                finishReport((followUp ? rapportEdith + "\n\nComplément — " + demande + "\n" : "") + EdithReport.redact(result), facts: facts, spokenPrefix: followUp ? "Complément ajouté. " : "Rapport ChatGPT prêt. ")
                return
            }
            if relais {
                if !EdithRelay.shared.available { await EdithRelay.shared.refresh() }
                guard EdithRelay.shared.available else {
                    finishReport(local, facts: facts, spokenPrefix: "Relais indisponible. Rapport local. ")
                    return
                }
                speakResponse("J’envoie la vue au relais V4, avec ton autorisation distincte.")
                var remote = local
                if let jpeg = facts.first?.jpeg {
                    let reply = try await EdithRelay.shared.display(.vision, body: ["jpeg": jpeg.base64EncodedString(), "describe": true])
                    remote += "\n\nDescription du relais, distincte de l’OCR local :\n" + reply
                }
                guard rapportActif == id, isSessionActive else { return }
                finishReport(remote, facts: facts, spokenPrefix: "Rapport relais prêt. ")
                return
            }
            if !EdithPrivacy.offline, settingsManager.settings.aiBackend == .hermes, settingsManager.settings.isHermesConfigured {
                speakResponse("J’envoie les faits OCR à Hermes. Sans photo jointe, Hermes n’a pas vu l’image.")
                let payload = local + "\n\nDemande : " + demande
                let image = facts.first?.jpeg
                let result = try await HermesService.shared.rapportDepuisFaits(payload, image: image)
                guard rapportActif == id, isSessionActive else { return }
                let caveat = image == nil ? "Hermes n’a pas vu l’image. " : "Photo transmise à Hermes avec les faits OCR. "
                finishReport(local + "\n\nComplément Hermes\n" + EdithReport.redact(result), facts: facts, spokenPrefix: caveat)
                return
            }
            finishReport(local, facts: facts, spokenPrefix: "Rapport local prêt. ")
        } catch {
            guard rapportActif == id, isSessionActive else { return }
            errorMessage = error.localizedDescription
            finishReport(local, facts: facts, spokenPrefix: "Le service distant a échoué. Aucune bascule silencieuse. Rapport local. ")
        }
    }

    private func finishReport(_ text: String, facts: [EdithFacts], spokenPrefix: String) {
        setReport(text, images: reportWithPhotos ? facts.map(\.jpeg) : [])
        UserDefaults.standard.set("Rapport du \(Date().formatted(date: .numeric, time: .shortened))", forKey: "edith.lastReport")
        afficherRapport = true
        let oral = EdithReport.oral(text)
        speakResponse(spokenPrefix + (oral.isEmpty ? String(text.prefix(280)) : oral) + " Dis « Lis le rapport » pour le détail. Rapport prêt. Dis si tu veux le classer.")
        if EdithCatalog.shared.canSuggest() {
            EdithCatalog.shared.noteSuggestion("rapport prêt, classement facultatif")
        }
    }

    static func isPhotoRequest(_ command: String) -> Bool {
        let lowerCommand = command.lowercased().replacingOccurrences(of: "vidéo", with: "video")
            .replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "’", with: "'")
        // Check if this is a vision-related command
        // Keywords for "take a photo" - capture and send to OpenClaw
        let photoKeywords = ["regarde et", "regarde ce", "regarde cette", "avec la caméra", "avec les lunettes", "ce que je regarde", "ce que je vois", "ce que tu vois", "sous mes yeux", "sur cette image", "dans cette scène", "lis cette", "décris moi cette", "identifie cet", "traduis cette", "prends une photo", "prend une photo", "prends la photo", "que vois tu", "qu'est ce que tu vois", "regarde ça", "décris ce que tu vois", "décris la scène", "lis ce document", "lis ce texte", "traduis ce texte", "analyse ce document", "analyse cette image", "qu'y a t il devant moi", "take a photo", "take a picture", "take photo", "take picture",
                            "capture a photo", "capture photo", "snap a photo", "snap a picture",
                            "what do you see", "what are you looking at", "look at this",
                            "what's in front of me", "describe what you see", "what is this",
                            "what am i looking at", "can you see"]

        return !EdithPhrase.prepare(command).negated && photoKeywords.contains { lowerCommand.contains($0) }
            && !["sans photo", "sans caméra", "ne prends pas", "ne regarde pas", "ne filme pas"].contains(where: { lowerCommand.contains($0) })
    }

    private func sendCommand(_ command: String) async {
        let prepared = EdithPhrase.prepare(command)
        let lowerCommand = command.lowercased().replacingOccurrences(of: "vidéo", with: "video")
            .replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "’", with: "'")

        let local = prepared.key
        let plugins = EdithPlugins.shared
        let echo = EdithDesk.normalize(lastSpeech)
        if (ttsService.isSpeaking || NeuralSpeech.isAnySpeaking),
           !local.isEmpty, echo.contains(local) || local.contains(echo), echo.count > 8 {
            return
        }
        let burst = Date()
        if command == lastProcessedCommand, burst.timeIntervalSince(lastProcessedAt) < 1.2 { return }
        lastProcessedCommand = command
        lastProcessedAt = burst
        if let until = sessionUntil, Date() > until, isSessionActive {
            stopSession()
            speakResponse("La durée de session est écoulée. Dis « Prolonge la session » seulement après l’avoir relancée, ou touche l’orbe.")
            return
        }
        if local.hasPrefix("prolonge la session") {
            guard isSessionActive else { speakResponse("Aucune session à prolonger."); return }
            let extra = EdithLife.minutes(in: local) ?? 10
            sessionUntil = Date().addingTimeInterval(TimeInterval(extra * 60))
            speakResponse("Session prolongée de \(extra) minutes. L’arrêt volontaire reste prioritaire.")
            return
        }
        if ["termine la session", "arrete la session", "coupe le micro"].contains(local) {
            if local == "coupe le micro" { micHalted = true }
            stopSession()
            if local == "coupe le micro" { voiceCommandService.stopListening() }
            return
        }
        if await handleRegistry(command, prepared: prepared) { return }
        if await handleInterpreterTurn(command, prepared: prepared) { return }
        if let message = plugins.voiceSetting(local) {
            speakResponse(message)
            return
        }
        if let action = plugins.match(local) {
            guard plugins.allowed(action) else {
                openDesk(.plugins)
                speakResponse("Commande désactivée. Configure-la dans Plugins.")
                return
            }
            openDesk(action.tesla ? .tesla : .plugins)
            shortcutID = action.id
            speakResponse("Vérifie le raccourci et confirme sur l’iPhone.")
            return
        }
        if local.hasPrefix("lance le plugin ") {
            openDesk(.plugins)
            speakResponse("Je ne trouve pas ce plugin.")
            return
        }
        if local == "suis cet objet" || local == "fin du suivi" {
            if local == "fin du suivi" {
                targetID = nil
                EdithDesk.shared.monitoring = ""
                speakResponse("Suivi terminé.")
            } else if glassesManager.isStreaming {
                targetID = UUID()
                lastSituation = ""
                speakResponse("Je suis la zone centrale.")
            } else { speakResponse("Lance la vidéo, puis centre l’objet et répète ta demande.") }
            return
        }
        if local == "ouvre mes connecteurs" {
            openDesk(.services)
            speakResponse("Services ouverts.")
            return
        }
        if let service = EdithDestination.all.first(where: { local == "ouvre " + EdithDesk.normalize($0.name) }) {
            guard plugins.enabled(service) else {
                speakResponse("Cet accès est désactivé dans Plugins.")
                return
            }
            openDesk(.services)
            destination = service
            connections = true
            speakResponse("Confirme sur ton iPhone.")
            return
        }
        // "Start taking notes": handled here, before any backend, so it works the same everywhere.
        if MeetingNotesLogic.isStartCommand(command) {
            await startMeetingNotes()
            return
        }

        // Check for "stop" command - stops TTS and waits for next command.
        // Matched on WORDS, not substrings: `.contains("stop")` treated "what's on the desktop"
        // as a stop command and killed the session mid-question.
        let commandWords = Set(lowerCommand.split(whereSeparator: { !$0.isLetter }).map(String.init))
        let stopSingleWords: Set<String> = ["stop", "quiet", "silence", "enough"]
        let stopPhrases = ["tais toi", "arrête de parler", "arrête de répondre", "be quiet", "shut up", "ok stop", "okay stop", "stop talking", "stop it"]
        let isStopCommand = (commandWords == ["arrête"] || commandWords == ["arrête", "toi"] || !commandWords.isDisjoint(with: stopSingleWords)
                             || stopPhrases.contains { lowerCommand.contains($0) })
                             && !lowerCommand.contains("video") && !lowerCommand.contains("stream")

        if isStopCommand {
            // In live video mode, "stop" means SHUT UP, not "tear down my camera session" —
            // silence everything and stay live. "Stop video" (excluded above) exits the mode.
            if isLiveVideoMode {
                NSLog("[OV] live: stop — silencing, staying in live mode")
                MetricsCollector.shared.markInterrupted()
                MetricsCollector.shared.markSpokeDone()
                ttsService.stop()
                NeuralSpeech.stopAll()
                ttsStreaming = false
                commandTurnActive = false
                GemmaLocalService.shared.interrupt()
                agentState = .liveVideo
                return
            }
            print("[VoiceAgent] Stop command detected - full stop")
            performFullStop()
            return
        }

        // Check for live video mode commands
        let startLiveKeywords = ["démarre la video", "lance la video", "active la video", "mode video", "passe en direct", "start video stream", "start live video", "start video", "start streaming",
                                 "enable video", "live mode", "go live", "video mode"]

        let isStartLiveCommand = startLiveKeywords.contains { lowerCommand.contains($0) }
        // Fuzzy stop match: any "video"/"stream" phrase with a stop-like word. Tolerates Apple STT
        // dropping the leading 's' ("stop video" → "top video"), which previously sailed past the
        // exact-keyword list and got sent to the model as a question instead of ending the mode.
        let mentionsVideo = lowerCommand.contains("video") || lowerCommand.contains("stream")
        let stopWords = ["arrête", "coupe", "termine", "quitte", "désactive", "stop", "top ", "end ", "exit", "disable", "close", "quit", "turn off"]
        let isStopLiveCommand = mentionsVideo && stopWords.contains { lowerCommand.contains($0) }

        // Handle live video mode commands
        if isStartLiveCommand && !isStopLiveCommand {
            print("[VoiceAgent] Starting live video mode...")
            await startLiveVideoMode()
            return
        }

        // Vision-phrased questions OUTSIDE live mode must never reach the local model text-only:
        // FastVLM answered "please upload an image", that refusal entered conversation history,
        // and the model then parroted it on every later vision turn — image attached or not.
        // Photo-capture phrasings ("take a photo and...") are handled elsewhere and unaffected;
        // this catches the bare "what do you see" style, which has no image source outside live
        // mode, and answers with guidance instead of poisoning the session.
        if !isLiveVideoMode, settingsManager.settings.aiBackend == .localGemma {
            let visionPhrases = ["que vois tu", "décris ce que tu vois", "regarde ça", "what do you see", "what am i looking at", "what are you looking at",
                                 "what's in front of me", "what is in front of me",
                                 "describe what you see", "describe the view", "describe the scene"]
            if visionPhrases.contains(where: { lowerCommand.contains($0) }),
               !lowerCommand.contains("photo") && !lowerCommand.contains("picture") {
                NSLog("[OV] vision question outside live mode — guiding instead of imageless model call")
                speakResponse("Je ne vois rien pour le moment. Dis « prends une photo » pour un aperçu ou « lance la vidéo » pour le direct.")
                return
            }
        }

        if isStopLiveCommand {
            print("[VoiceAgent] Stopping live video mode...")
            await stopLiveVideoMode()
            return
        }

        // If in live video mode, route by which live backend is driving it.
        if isLiveVideoMode {
            if activeLiveService == nil {
                // Local (SmolVLM2) live mode: STT is the input path, so every command lands here.
                // Answer it against the latest glasses frame.
                await handleLocalLiveVideoCommand(command)
            } else if activeLiveService === geminiLive {
                // Cloud modes stream audio directly, so this shouldn't be reached — but Gemini
                // can accept a text turn as a fallback. OpenAI Realtime is audio-only here.
                do {
                    try await geminiLive.sendText(command)
                } catch {
                    print("[VoiceAgent] Failed to send to Gemini Live: \(error)")
                }
            }
            return
        }

        // Echo and duplicate checks already ran at the entry to sendCommand.
        if await documentVoice(command, phrase: local) { return }
        if EdithPrivacy.offline, EdithVoiceRequest(local) != nil {
            speakResponse(EdithPrivacy.refuseRemote("La recherche ou la météo"))
            return
        }
        if await relayVoice(phrase: local) { return }
        if await edithCommand(command) { return }
        if Self.demandeRapport(command) {
            await produireRapport(command)
            return
        }

        // Face recognition on CLOUD backends: classify via the on-device model (if loaded) up front.
        // On the Local backend we DON'T do this — routing is merged into the single generation below
        // so we never run two Gemma generations per command (memory/jetsam).
        if settingsManager.settings.aiBackend != .localGemma {
            if await handleFaceCommandIfNeeded(command) {
                agentState = isSessionActive ? .listening : .idle
                return
            }
        }

        agentState = .thinking

        let isPhotoCommand = Self.isPhotoRequest(command)

        // Drive whichever backend is selected through the AIBackend protocol — capabilities
        // (localLLM, supportsImageInput) decide the path, not concrete service types.
        let backend = AIBackendRegistry.backend(for: settingsManager.settings.aiBackend)
        if EdithPrivacy.offline, backend.localLLM == nil {
            speakResponse(EdithPrivacy.refuseRemote("Le moteur choisi"))
            agentState = isSessionActive ? .listening : .idle
            return
        }
        do {
            if let llm = backend.localLLM {
                // On-device routing brain (Gemma / Apple Intelligence): one generation that
                // routes faces, web search, native tools, or answers.
                await handleLocalCommand(command, llm: llm, isPhotoCommand: isPhotoCommand)
            } else if isPhotoCommand && backend.supportsImageInput {
                print("[VoiceAgent] Photo command on \(backend.backendType.displayName) — capturing...")
                await captureAndSendPhoto(withPrompt: command)
            } else {
                backendTurnGeneration = conversationGeneration
                try await backend.sendMessage(command, imageData: nil)
            }
            // OpenAI, Grok and Hermes are plain request/response with no session to keep "thinking" alive —
            // restore the listening state inline. The others restore via their callbacks.
            // (Not while the reply is playing: speech ending restores it.)
            if [.openAI, .grok, .hermes].contains(backend.backendType),
               !ttsService.isSpeaking, !NeuralSpeech.isAnySpeaking {
                agentState = isSessionActive ? .listening : .idle
            }
        } catch {
            errorMessage = "Échec de l’envoi de la commande. \(error.localizedDescription)"
            agentState = isSessionActive ? .listening : .idle
        }
    }

    /// Clear local history and give any stateful backend a genuinely fresh session.
    private func startNewConversation() async {
        guard !isResettingLiveConversation else { return }
        conversationGeneration &+= 1
        backendTurnGeneration = conversationGeneration
        isResettingLiveConversation = true
        defer { isResettingLiveConversation = false }

        GemmaLocalService.shared.interrupt()
        GemmaLocalService.shared.invalidateRoutingCache()

        if settingsManager.settings.aiBackend == .hermes,
           settingsManager.settings.hermesAuthMode == .password {
            await HermesGatewayClient.shared.startNewConversation()
        } else {
            ConversationManager.shared.startNewConversation()
            ConversationContext.shared.clear()
            if settingsManager.settings.aiBackend == .openClaw {
                await OpenClawService.shared.startNewConversation()
            }
        }
        AppleFoundationService.shared.resetContext()

        cancelPendingAnswer()
        ttsService.stop()
        NeuralSpeech.stopAll()
        audioPlayback.stop()
        ttsStreaming = false
        ttsStreamSpokenChars = 0
        commandTurnActive = false
        historyAwaitingReply = false
        historyLastLiveReply = ""
        userTranscript = ""
        aiTranscript = ""

        if let activeLiveService {
            do {
                try await activeLiveService.reconnect()
            } catch {
                errorMessage = "Impossible de reprendre le direct. \(error.localizedDescription)"
                await stopLiveVideoMode()
                aiTranscript = "Starting fresh. Live video has stopped because the connection could not be restored."
                return
            }
        } else if settingsManager.settings.aiBackend == .geminiLive {
            do {
                try await geminiLive.reconnect()
            } catch {
                errorMessage = "Impossible de rétablir la connexion à Gemini. \(error.localizedDescription)"
                if isLiveVideoMode {
                    aiTranscript = "Starting fresh. I couldn't reconnect to Gemini."
                } else {
                    speakNotice("Nouvelle conversation. Je n’ai pas pu me reconnecter à Gemini.")
                }
                return
            }
        }

        if isLiveVideoMode {
            aiTranscript = "Starting fresh."
        } else {
            speakNotice("Nouvelle conversation.")
        }
    }

    // MARK: - Live Video Mode

    /// Start live video mode - Gemini handles both audio and video
    private func startLiveVideoMode() async {
        guard !isLiveVideoMode else {
            print("[VoiceAgent] Already in live video mode")
            return
        }

        guard glassesManager.isRegistered else {
            ttsService.speak("Connecte d’abord tes lunettes.")
            return
        }

        // Fully on-device live video: with SmolVLM2 loaded as the local backend, keep the glasses
        // camera streaming and answer each spoken question against the latest frame. No cloud,
        // no WebSocket — Apple STT keeps listening and the reply is spoken via the selected TTS.
        if settingsManager.settings.aiBackend == .localGemma && GemmaLocalService.shared.visionReady {
            await startLocalLiveVideoMode()
            return
        }

        // Pick the live backend: OpenAI Realtime when OpenAI is the selected + configured backend,
        // otherwise Gemini Live (the default video provider for every other backend).
        guard let (service, label) = resolveLiveService() else {
            ttsService.speak("Configure ta clé API Gemini ou OpenAI dans les réglages.")
            return
        }
        activeLiveService = service

        print("[VoiceAgent] Starting live video mode via \(label)...")

        // Stop VoiceCommandService - the live backend will handle audio directly
        voiceCommandService.stopListening()

        // Stop TTS if speaking
        ttsService.stop()
        NeuralSpeech.stopAll()

        // Match the audio pipeline to the backend's sample rates (Gemini 16k in / 24k out,
        // OpenAI 24k in / 24k out) before starting capture/playback.
        audioCapture.targetSampleRate = Double(service.inputSampleRate)
        audioPlayback.inputSampleRate = Double(service.outputSampleRate)

        // Start glasses streaming
        if !glassesManager.isStreaming {
            await glassesManager.startStreaming()
        }

        // Connect to the live backend
        do {
            try await service.connect()
        } catch {
            errorMessage = "Connexion à \(label) impossible. \(error.localizedDescription)"
            activeLiveService = nil
            // Cleanup: stop streaming and restart voice commands
            if glassesManager.isStreaming {
                await glassesManager.stopStreaming()
            }
            do {
                try voiceCommandService.startListening()
                voiceCommandService.enterConversationMode()
            } catch {
                print("[VoiceAgent] Failed to restart voice commands: \(error)")
            }
            return
        }

        // Setup live backend callbacks
        setupLiveVideoCallbacks(service)

        // Setup audio capture → live backend
        audioCapture.onAudioCaptured = { [weak service] data in
            service?.sendAudio(data: data)
        }

        // Setup audio playback
        do {
            try audioPlayback.setup()
        } catch {
            print("[VoiceAgent] Failed to setup audio playback: \(error)")
        }

        // Start audio capture
        do {
            try audioCapture.startCapture()
        } catch {
            errorMessage = "Impossible de démarrer la capture audio. \(error.localizedDescription)"
            await service.disconnect()
            activeLiveService = nil
            voiceCommandService.enterConversationMode()
            return
        }

        // Setup video frame routing to the live backend
        glassesManager.onVideoFrame = { [weak service] image in
            if let jpegData = image.jpegData(compressionQuality: 0.6) {
                service?.sendVideoFrame(imageData: jpegData)
            }
        }

        isLiveVideoMode = true
        agentState = .liveVideo

        print("[VoiceAgent] ✓ Live video mode active - \(label) handling audio + video")

        // Announce to user
        ttsService.speak("La vidéo en direct est activée.")
    }

    /// Resolve which live-video backend to use, or nil if none is configured.
    /// - OpenAI selected + API key → OpenAI Realtime
    /// - otherwise Gemini if configured (default video provider), else OpenAI if it has an API key.
    /// A ChatGPT subscription can't drive Realtime, so it falls through to Gemini.
    private func resolveLiveService() -> (service: any LiveVideoService, label: String)? {
        let settings = settingsManager.settings
        if settings.aiBackend == .openAI && settings.isOpenAIAPIAvailable {
            return (openAIRealtime, "OpenAI Realtime")
        }
        if settings.isGeminiConfigured {
            return (geminiLive, "Gemini Live")
        }
        if settings.isOpenAIAPIAvailable {
            return (openAIRealtime, "OpenAI Realtime")
        }
        return nil
    }

    /// Fully on-device live video (SmolVLM2). Unlike the cloud modes, audio stays on the normal
    /// Apple STT path — we just keep the glasses camera streaming and mark the mode active, so
    /// each spoken question is answered against the latest frame (see sendCommand). Replies
    /// speak through the selected TTS engine as usual.
    private func startLocalLiveVideoMode() async {
        print("[VoiceAgent] Starting local live video mode (SmolVLM2)...")

        if !glassesManager.isStreaming {
            await glassesManager.startStreaming()
        }
        guard glassesManager.isStreaming else {
            ttsService.speak("Je n’ai pas pu démarrer la caméra des lunettes.")
            return
        }

        // The glasses' Bluetooth HFP mic can't run while their camera streams (it goes deaf —
        // the PR #15 lesson; photo mode survives because its stream is momentary). Live mode
        // streams continuously, so force the phone mic + speaker for the whole session and
        // rebuild recognition on that route. The preferred route is restored on stop.
        voiceCommandService.stopListening()
        try? AudioSessionManager.shared.configureForPhone()
        do {
            try voiceCommandService.startListening()
        } catch {
            print("[VoiceAgent] Failed to restart STT on phone mic: \(error)")
        }

        // Stay in conversation mode so follow-ups don't need the wake word.
        voiceCommandService.enterConversationMode()

        isLiveVideoMode = true
        agentState = .liveVideo

        // Continuous watch loop: describe the CURRENT view as it changes, instead of only
        // answering on the frame that was current when a question finished processing — the old
        // behaviour spoke about whatever it saw last, seconds behind a head turn.
        startWatchLoop()

        print("[VoiceAgent] ✓ Local live video mode active - watch loop + questions on latest frame")
        ttsService.speak("La vidéo en direct est activée en local.")
    }

    /// Answer a spoken question in local live video mode using a fresh, settled glasses frame.
    private func handleLocalLiveVideoCommand(_ command: String) async {
        // Deterministic narration toggle — a code guard, not model routing, per the repo's
        // standing lesson that small models ignore subtle routing rules.
        let lower = command.lowercased()

        // Bare stop-words are a command to SHUT UP, never a vision question. The stop-phrase
        // branch in VoiceCommandService only runs while a reply is actively playing (.processing);
        // between replies, live mode sits in conversation mode, where "Ok Vision stop" had its
        // wake word stripped and "stop" arrived HERE — and got sent to the model as a question,
        // producing another description. Every stop attempt triggered more speech: "it keeps on
        // describing, it doesn't simply stop". Silence everything, stay in live mode ("stop
        // video" remains the phrase that exits).
        let stopWords: Set<String> = ["stop", "stop it", "stop talking", "be quiet", "quiet",
                                      "shut up", "enough", "cancel", "silence"]
        if stopWords.contains(lower.trimmingCharacters(in: .whitespacesAndNewlines)) {
            NSLog("[OV] live: bare stop — silencing, staying in live mode")
            MetricsCollector.shared.markInterrupted()
            MetricsCollector.shared.markSpokeDone()
            ttsService.stop()
            NeuralSpeech.stopAll()
            ttsStreaming = false
            commandTurnActive = false
            GemmaLocalService.shared.interrupt()
            agentState = .liveVideo
            return
        }
        if lower.contains("narrat") || lower.contains("describe as i") {
            let turningOff = lower.contains("stop") || lower.contains("off") || lower.contains("quiet")
            watchNarrationEnabled = !turningOff
            watchLastSpoken = nil
            watchLastSpokenThumb = nil
            speakResponse(turningOff ? "Okay, I'll watch quietly." : "Okay, I'll describe what I see as you go.")
            return
        }
        // Generic "what do you see"-type questions get an INSTANT answer from the watch loop's
        // fresh context — no new inference, no frame grab. This is the payoff of continuous
        // perception: the answer was computed before the question. Specific questions (colors,
        // text, counting, "is there a…") still run a real vision turn on the current frame.
        // Deterministic phrase check, per the standing small-model-routing lesson.
        let genericLook = ["que vois-tu", "que vois tu", "décris la scène", "what do you see", "what's in front", "what is in front",
                           "describe what you see", "what am i looking at", "describe the view",
                           "describe the scene"]
        let lowered = command.lowercased()
        if let latest = watchLatestDescription,
           Date().timeIntervalSince(latest.at) < 15,
           genericLook.contains(where: { lowered.contains($0) }),
           // The gate that matters: the CURRENT frame must still show the scene the cached
           // description was made from. Age alone lied — after a head-turn the cache stays
           // temporally fresh while describing the previous scene, which produced instant,
           // confident answers about a desk while the wearer looked at a wall.
           Date().timeIntervalSince(glassesManager.lastFrameTime) < 0.5,
           let currentFrame = glassesManager.lastFrame,
           !FrameChange.isNewScene(Self.grayThumbnail(currentFrame), latest.thumb) {
            NSLog("[OV] live: instant answer from watch cache (%.1fs old, scene matched)", Date().timeIntervalSince(latest.at))
            speakResponse(latest.text)
            if isLiveVideoMode { agentState = .liveVideo }
            return
        }

        agentState = .thinking
        // Let head motion settle and grab the freshest frame, so we describe the CURRENT view
        // rather than a stale/motion-blurred one the Bluetooth stream delivered a beat ago.
        //
        // Timed for telemetry: this wait sits between commit and first token, so a vision turn's
        // ttft INCLUDES it (up to ~1.3s). Recording frame_grab_s separately stops that time
        // being misread as the model thinking.
        let frameGrabStart = Date()
        let grabbed = await freshestGlassesFrame(settle: 0.3, maxWait: 1.0)
        MetricsCollector.shared.markFrameGrab(seconds: Date().timeIntervalSince(frameGrabStart))
        guard let frame = grabbed,
              let jpeg = frame.jpegData(compressionQuality: 0.6) else {
            // Counted so a flaky glasses stream is visible in the events panel; the spoken
            // apology still counts as a delivered reply (success = delivered, not correct).
            MetricsCollector.shared.count("live_frame_unavailable")
            speakResponse("L’image est floue. Reste immobile un instant et réessaie.")
            agentState = .liveVideo
            return
        }
        do {
            // Strip "take a photo"-style wording; the frame is already attached.
            var prompt = visionPromptFromCommand(command)
            // Grounding rules, learned the hard way: a 0.5B model weights TEXT hints over
            // PIXELS. A stale "your view a moment ago: desk with two monitors" made it describe
            // the desk while the wearer looked at a wall. So:
            //  - the current-view hint attaches ONLY if the frame we're sending still matches
            //    the scene that hint describes (thumbnail comparison, not age);
            //  - past views attach ONLY to past-referent questions ("what was", "did you see",
            //    "earlier"), where the past is the point — never to present-tense questions.
            let frameThumb = Self.grayThumbnail(frame)
            if let latest = watchLatestDescription,
               Date().timeIntervalSince(latest.at) < 20,
               !FrameChange.isNewScene(frameThumb, latest.thumb) {
                prompt += "\n(Your own read of this same view a moment ago: \(latest.text))"
            }
            let asksAboutPast = ["what was", "did you see", "earlier", "before", "just saw",
                                 "a moment ago"].contains(where: { lowered.contains($0) })
            if asksAboutPast {
                let past = watchRecentDescriptions.suffix(3)
                    .filter { Date().timeIntervalSince($0.at) < 90 }
                if !past.isEmpty {
                    let lines = past.map { "- \($0.text)" }.joined(separator: "\n")
                    prompt += "\n(Scenes you saw in the last minute or so:\n\(lines))"
                }
            }
            // Fresh scene => fresh eyes: withhold history when the view has changed since the
            // last vision exchange, keep it when it's the same scene so follow-ups still work.
            let sameSceneAsLastExchange = lastVisionExchangeThumb.map {
                !FrameChange.isNewScene(frameThumb, $0)
            } ?? false
            if !sameSceneAsLastExchange {
                NSLog("[OV] live: scene changed since last exchange — answering without history")
            }
            lastVisionExchangeThumb = frameThumb
            try await GemmaLocalService.shared.sendMessage(prompt, imageData: jpeg,
                                                           includeHistory: sameSceneAsLastExchange)
        } catch {
            print("[VoiceAgent] Local live video inference failed: \(error)")
            speakResponse("Je n’ai pas pu le faire. \(error.localizedDescription)")
        }
        if isLiveVideoMode { agentState = .liveVideo }
    }

    // MARK: - Continuous watch loop (local live video)

    private var watchTask: Task<Void, Never>?
    /// Grayscale thumbnail of the last frame we RAN INFERENCE on — the scene-change gate.
    private var watchLastThumb: [UInt8]?
    /// The last description actually SPOKEN — the chatter gate.
    private var watchLastSpoken: String?
    /// Thumbnail of the frame sent with the last VISION QUESTION. When the next question's frame
    /// shows a different scene, conversation history is withheld from the model — fresh scene,
    /// fresh eyes — because history containing the same question about a previous scene made the
    /// model copy its old answer instead of reading the new image.
    private var lastVisionExchangeThumb: [UInt8]?
    /// Thumbnail of the scene the last SPOKEN line described. A stronger repeat-gate than text
    /// similarity alone: short sentences share few words, so rephrasings of the same scene
    /// scored as "new" and were re-announced. Same scene = one announcement, full stop.
    private var watchLastSpokenThumb: [UInt8]?
    /// Previous polled thumbnail — the DWELL gate compares against this, not the last described
    /// scene: describe only once the view has stopped moving.
    private var watchPrevPollThumb: [UInt8]?
    /// When the last inference finished — enforces a hard duty-cycle floor.
    private var watchLastDescribeEnd = Date.distantPast
    /// Freshest description of the current view + when it was made. This is the loop's real
    /// product: silent visual context, kept warm so questions can be grounded instantly.
    private(set) var watchLatestDescription: (text: String, at: Date, thumb: [UInt8])?
    /// Rolling memory of recent scene descriptions (newest last, capped). The streaming-video-LLM
    /// literature converges on "treat video as a stream with memory, not independent photos" —
    /// this is the same idea in text space, at ~zero cost: questions get the last minute of what
    /// the assistant saw, so "what was that thing on the shelf?" can work after a head-turn.
    private var watchRecentDescriptions: [(text: String, at: Date)] = []
    private static let watchMemoryLimit = 5
    /// Whether the loop SPEAKS what it sees. OFF by default — this is how Gemini Live and
    /// ChatGPT video behave: continuous perception, but the assistant only talks when asked.
    /// The first cut narrated every scene change and it was noise ("even if I don't ask it's
    /// speaking by itself"). Toggled by voice: "start narrating" / "stop narrating".
    private var watchNarrationEnabled = false
    /// Minimum time between inferences. On-device test: walking made every frame a "new scene",
    /// chaining back-to-back full-GPU inferences — times ramped 3.3s -> 9.6s and the device hit
    /// thermal SERIOUS in ninety seconds. The loop must idle even when the world keeps changing.
    private static let watchMinDescribeInterval: TimeInterval = 4.0
    /// True from command capture until the reply has FINISHED PLAYING. The watch loop's
    /// point-in-time "is anything speaking?" checks straddled 1-3s of async inference+synthesis,
    /// so a reply could begin inside that window and get preempted by the finished watch line —
    /// cutting the user's answer off mid-sentence. This flag covers the whole turn lifecycle.
    private var commandTurnActive = false

    /// Describe the current view continuously, spending inference only on scene changes and
    /// speech only on genuinely new content. Economics per frame (measured): inference ~1-2s of
    /// GPU; speaking costs contention on top (decode drops ~40% while Kokoro synthesises). Both
    /// gates are pure logic in FrameChange, with tests.
    private func startWatchLoop() {
        stopWatchLoop()
        // Only vision-trusted local models; the loop silently does nothing on a text model.
        guard GemmaLocalModel.from(modelId: settingsManager.settings.localGemmaModelId).supportsOnDeviceVision else {
            print("[VoiceAgent] Watch loop not started — loaded model has no on-device vision")
            return
        }
        watchLastThumb = nil
        watchLastSpoken = nil
        watchTask = Task { [weak self] in
            while let self, !Task.isCancelled, self.isLiveVideoMode {
                // Yield entirely while a question is being answered or a reply is being spoken —
                // the loop must never steal GPU from a real turn, and describing while speaking
                // would talk over the answer.
                if self.commandTurnActive || self.agentState == .thinking
                    || self.ttsService.isSpeaking || NeuralSpeech.isAnySpeaking {
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                // Freshness over completeness: only a frame from the last 500ms, no settle wait.
                guard Date().timeIntervalSince(self.glassesManager.lastFrameTime) < 0.5,
                      let frame = self.glassesManager.lastFrame else {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    continue
                }
                // Duty-cycle floor FIRST: on-device, a walk made every frame a new scene and
                // the chained inferences thermal-throttled the phone to "serious" (3.3s -> 9.6s
                // per frame). The loop idles between describes no matter what the world does.
                guard Date().timeIntervalSince(self.watchLastDescribeEnd) >= Self.watchMinDescribeInterval else {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                    continue
                }
                let thumb = Self.grayThumbnail(frame)
                let prevPoll = self.watchPrevPollThumb
                self.watchPrevPollThumb = thumb
                // DWELL gate: describe only once the view has SETTLED — this poll must match the
                // previous poll. Mid-pan frames are motion-blurred (the model literally said
                // "a blurry image"), waste full-GPU inferences on views the wearer is already
                // leaving, and narrate the journey instead of the destination.
                if let prevPoll, FrameChange.isNewScene(thumb, prevPoll) {
                    MetricsCollector.shared.count("watch_skipped")
                    try? await Task.sleep(nanoseconds: 250_000_000)
                    continue
                }
                // Scene gate: the settled view must differ from the last DESCRIBED scene.
                if let last = self.watchLastThumb {
                    let diff = FrameChange.difference(thumb, last)
                    if diff <= FrameChange.sceneChangeThreshold {
                        MetricsCollector.shared.count("watch_skipped")
                        try? await Task.sleep(nanoseconds: 250_000_000)
                        continue
                    }
                    NSLog("[OV] watch: NEW SETTLED SCENE diff=%.3f", diff)
                }
                guard let jpeg = frame.jpegData(compressionQuality: 0.6) else {
                    try? await Task.sleep(nanoseconds: 200_000_000)
                    continue
                }
                self.watchLastThumb = thumb
                let inferStart = Date()
                do {
                    let raw = try await GemmaLocalService.shared.describeFrame(
                        jpeg, prompt: "What is in view right now?")
                    self.watchLastDescribeEnd = Date()
                    // The token cap truncates mid-sentence ("...and a mouse" / "The plant is") —
                    // trim to the last COMPLETE sentence; a fragment-only output is dropped.
                    let description: String
                    if let boundary = TextChunking.lastSentenceBoundary(in: raw) {
                        description = String(raw[..<boundary]).trimmingCharacters(in: .whitespacesAndNewlines)
                    } else {
                        description = ""
                    }
                    let inferSeconds = Date().timeIntervalSince(inferStart)
                    MetricsCollector.shared.count("watch_described")
                    NSLog("[OV] watch: %.2fs \"%@\"", inferSeconds, description.isEmpty ? raw + " [fragment, dropped]" : description)
                    // Speak gates, all must pass:
                    //  1. the SCENE moved on since the last spoken line — text similarity alone
                    //     re-announced rephrasings ("this is a plant" / "a potted plant" share
                    //     too few words), so same scene = one announcement, full stop;
                    //  2. the description says something new;
                    //  3. no command turn began while we were inferring (the async window the
                    //     old point-checks missed — this is what cut replies mid-sentence).
                    // speakWatchLine itself is ambient: appends into silence, never preempts.
                    if !description.isEmpty {
                        self.watchLatestDescription = (description, Date(), thumb)
                        self.watchRecentDescriptions.append((description, Date()))
                        if self.watchRecentDescriptions.count > Self.watchMemoryLimit {
                            self.watchRecentDescriptions.removeFirst()
                        }
                        self.aiTranscript = description   // silent context still shows on screen
                    }
                    let sceneMovedOn = self.watchLastSpokenThumb.map {
                        FrameChange.isNewScene(thumb, $0)
                    } ?? true
                    if self.watchNarrationEnabled,
                       !description.isEmpty, sceneMovedOn,
                       FrameChange.isWorthSpeaking(description, lastSpoken: self.watchLastSpoken),
                       !self.commandTurnActive,
                       !self.ttsService.isSpeaking, !NeuralSpeech.isAnySpeaking,
                       self.agentState != .thinking, self.isLiveVideoMode {
                        self.watchLastSpoken = description
                        self.watchLastSpokenThumb = thumb
                        MetricsCollector.shared.count("watch_spoke")
                        self.speakWatchLine(description)
                    }
                } catch {
                    // Model switching/backgrounded mid-loop is normal; back off rather than spin.
                    self.watchLastDescribeEnd = Date()
                    NSLog("[OV] watch: describe failed: %@", "\(error)")
                    try? await Task.sleep(nanoseconds: 1_000_000_000)
                }
            }
        }
    }

    private func stopWatchLoop() {
        watchTask?.cancel()
        watchTask = nil
        watchLastThumb = nil
        watchLastSpoken = nil
        watchLastSpokenThumb = nil
        watchPrevPollThumb = nil
        watchLastDescribeEnd = .distantPast
        watchLatestDescription = nil
        watchRecentDescriptions.removeAll()
        watchNarrationEnabled = false
        lastVisionExchangeThumb = nil
    }

    /// Speak a watch-loop line OUTSIDE the turn pipeline: no history, no turn metrics — and via
    /// the AMBIENT engine paths, which append into silence and never preempt. The reply paths
    /// (speak/beginStreaming) restart the player; a watch line using them cut user replies off
    /// mid-sentence whenever one landed during the line's synthesis window.
    private func speakWatchLine(_ text: String) {
        if let neuralTTS {
            Task { await neuralTTS.speakAmbient(text) }
        } else {
            ttsService.speakAmbient(text)
        }
    }

    /// Downscale to a 16×16 grayscale thumbnail for the scene-change gate. Cheap enough to run
    /// on every polled frame; the comparison math lives (tested) in FrameChange.
    static func grayThumbnail(_ image: UIImage, side: Int = 16) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: side * side)
        guard let cg = image.cgImage else { return pixels }
        let colorSpace = CGColorSpaceCreateDeviceGray()
        pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(
                data: buffer.baseAddress, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: side, space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return }
            context.interpolationQuality = .low
            context.draw(cg, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        return pixels
    }

    /// Wait a brief `settle` for head motion to stop, then return the freshest camera frame that's
    /// genuinely recent (stream not stalled). Falls back to whatever frame we have after `maxWait`.
    /// This is the "current view, not a stale glimpse" grab for live video.
    private func freshestGlassesFrame(settle: TimeInterval, maxWait: TimeInterval) async -> UIImage? {
        try? await Task.sleep(nanoseconds: UInt64(settle * 1_000_000_000))
        let deadline = Date().addingTimeInterval(maxWait)
        while Date() < deadline {
            // Accept only a frame received within the last 500ms — under heavy motion the BT stream
            // throttles and lastFrame goes stale; wait for a fresh one instead of describing it.
            if Date().timeIntervalSince(glassesManager.lastFrameTime) < 0.5,
               let f = glassesManager.lastFrame {
                return f
            }
            try? await Task.sleep(nanoseconds: 80_000_000)   // 80ms poll
        }
        return glassesManager.lastFrame   // fallback: better an old frame than nothing
    }

    /// Stop live video mode
    private func stopLiveVideoMode() async {
        targetID = nil
        seenScene = nil
        EdithDesk.shared.monitoring = ""
        guard isLiveVideoMode else {
            print("[VoiceAgent] Not in live video mode")
            return
        }
        stopWatchLoop()

        print("[VoiceAgent] Stopping live video mode...")

        // Stop audio capture
        audioCapture.stopCapture()
        audioCapture.onAudioCaptured = nil

        // Stop audio playback
        audioPlayback.teardown()

        // Disconnect the active live backend (Gemini or OpenAI Realtime)
        await activeLiveService?.disconnect()
        activeLiveService = nil

        // Stop glasses streaming
        if glassesManager.isStreaming {
            await glassesManager.stopStreaming()
        }

        // Restore video frame callback to Gemini Vision
        glassesManager.onVideoFrame = { [weak self] image in
            self?.geminiVision.sendVideoFrame(image)
        }

        isLiveVideoMode = false
        agentState = isSessionActive ? .listening : .idle

        // Local live mode forced the phone mic (HFP dies during camera streaming) and its STT
        // may still be running — stop it so the restart below picks up the preferred route.
        if voiceCommandService.isListening { voiceCommandService.stopListening() }
        applyPreferredAudioRoute()

        // Always restart VoiceCommandService for wake word detection
        do {
            try voiceCommandService.startListening()
            if isSessionActive {
                // Continue conversation mode if session was active
                voiceCommandService.enterConversationMode()
                print("[VoiceAgent] Restarted voice commands in conversation mode")
            } else {
                // Just listen for wake word
                print("[VoiceAgent] Restarted voice commands for wake word detection")
            }
        } catch {
            print("[VoiceAgent] Failed to restart voice commands: \(error)")
        }

        print("[VoiceAgent] Live video mode stopped")
        ttsService.speak("La vidéo en direct est terminée.")
    }

    /// Setup live backend callbacks for audio/transcription (Gemini Live or OpenAI Realtime)
    private func setupLiveVideoCallbacks(_ service: any LiveVideoService) {
        // Audio from the model → playback
        service.onAudioReceived = { [weak self] data in
            self?.audioPlayback.playAudio(data: data)
        }

        // Transcription updates - also check for stop commands
        service.onInputTranscription = { [weak self] text, isFinal in
            Task { @MainActor in
                guard let self else { return }
                self.userTranscript = text

                // Stop-video is an urgent control command, so act on a streaming transcript as
                // soon as the phrase is recognizable. Conversation resets still require finality.
                let lowerText = text.lowercased()
                let stopKeywords = ["arrête la vidéo", "arrête la video", "coupe la vidéo", "termine le direct", "stop video", "stop streaming", "stop live", "end video",
                                   "exit video", "disable video", "stop the video", "end live",
                                   "स्टॉप", "वीडियो बंद", "बंद करो", "रुको"]
                if self.isLiveVideoMode && stopKeywords.contains(where: { lowerText.contains($0) }) {
                    print("[VoiceAgent] Stop command detected in transcription: \(text)")
                    await self.stopLiveVideoMode()
                    return
                }

                guard isFinal else { return }
                if MeetingNotesLogic.isNewConversationCommand(text) {
                    let now = Date()
                    if text == self.lastProcessedCommand && now.timeIntervalSince(self.lastProcessedAt) < 1.2 { return }
                    self.lastProcessedCommand = text
                    self.lastProcessedAt = now
                    await self.startNewConversation()
                }
            }
        }

        service.onOutputTranscription = { [weak self] text in
            Task { @MainActor in
                self?.aiTranscript = text
            }
        }

        // Turn complete
        let liveTurnEvent = service === geminiLive ? "live_turn_gemini" : "live_turn_openai"
        service.onTurnComplete = { [weak self] in
            Task { @MainActor in
                // Cloud live turns are COUNTED, not timed: the server does the VAD, so the
                // client never sees when the user stopped speaking — any perceived-latency
                // number here would be fabricated. The count keeps live usage visible.
                MetricsCollector.shared.count(liveTurnEvent)
                // History: persist this live-video exchange (transcript only, no frames).
                self?.recordLiveTurn()
            }
        }

        // Disconnection - handle reconnection or mode exit
        service.onDisconnected = { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.isLiveVideoMode && !self.isResettingLiveConversation {
                    print("[VoiceAgent] Live backend disconnected unexpectedly")
                    await self.stopLiveVideoMode()
                }
            }
        }
    }

    /// Turn a spoken photo command into a clean vision question for a model that already has
    /// the image attached. Removes "take a picture / photo" trigger wording so the model
    /// describes the image instead of protesting that it can't take photos.
    private func visionPromptFromCommand(_ command: String) -> String {
        var s = command.lowercased()
        // Only strip explicit photo-capture wording — that's what makes a VLM refuse ("I can't
        // take photos"). Do NOT strip politeness/filler ("would you", "right now", "of this"):
        // removing those mid-sentence mangled real questions ("what am I looking at right now"
        // → "what am I looking at"; "would you tell me which plant" → "tell me which plant").
        let triggers = [
            "prends une photo", "prend une photo", "prends la photo",
            "take a picture of this", "take a photo of this", "take a picture", "take a photo",
            "take photo", "take picture", "capture a photo", "capture photo", "snap a photo",
            "snap a picture", "go ahead and take"
        ]
        for t in triggers { s = s.replacingOccurrences(of: t, with: " ") }
        s = s.replacingOccurrences(of: "  ", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        // Trim leftover connective prefixes left after removing the trigger ("...and tell me…").
        for prefix in ["et ", "s’il te plaît ", "and ", "of this ", "of ", "please "] {
            while s.hasPrefix(prefix) { s = String(s.dropFirst(prefix.count)) }
        }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ,.?!"))
        // Hermes is a full agent: the coaching below is for small vision models and would just
        // show up in the user's Hermes chat, so send the user's own question.
        if settingsManager.settings.aiBackend == .hermes {
            return s.count < 3 ? "What is this?" : s.prefix(1).uppercased() + s.dropFirst()
        }
        if s.count < 3 {
            return "Quel est le sujet principal de cette image ? Décris ses détails visibles en deux ou trois phrases en français."
        }
        return "Observe attentivement cette image et réponds en français à cette demande : \(s)"
    }

    // MARK: - POV Recording

    /// Toggle a demo recording of the glasses point-of-view (video) plus the phone mic (audio,
    /// which captures the scene sound and the assistant's spoken reply played out the speaker).
    /// The result is saved to Photos for sharing.
    func toggleRecording() {
        if isRecording {
            sessionRecorder.stop()   // finishes async; `onFinished` resets state + reports the save
        } else {
            Task { await startRecording() }
        }
    }

    private func startRecording() async {
        guard glassesManager.isRegistered else {
            errorMessage = "Connecte tes lunettes avant d’enregistrer."
            return
        }
        // Recording needs a live frame stream; start it if the user isn't already in live video.
        if !glassesManager.isStreaming {
            await glassesManager.startStreaming()
        }
        guard glassesManager.isStreaming else {
            errorMessage = "Impossible d’activer la caméra des lunettes pour enregistrer."
            return
        }

        // Route the raw glasses frames into the recorder. This is separate from `onVideoFrame`
        // (which feeds the AI in live mode), so recording and live vision can run together.
        glassesManager.onVideoSampleBuffer = { [weak self] sampleBuffer in
            self?.sessionRecorder.appendVideoSampleBuffer(sampleBuffer)
        }

        sessionRecorder.onFinished = { [weak self] url in
            guard let self else { return }
            self.isRecording = false
            self.glassesManager.onVideoSampleBuffer = nil
            self.showRecordingStatus(url != nil ? "Saved to Photos" : "Couldn't save recording")
        }

        do {
            if UserDefaults.standard.bool(forKey: "edith.pcm") {
                for _ in 0..<15 where !glassesManager.pcmReady { try await Task.sleep(for: .milliseconds(100)) }
            }
            try sessionRecorder.start(useMeta: glassesManager.pcmReady)
            isRecording = true
        } catch {
            glassesManager.onVideoSampleBuffer = nil
            errorMessage = "Échec de l’enregistrement. \(error.localizedDescription)"
        }
    }

    /// Show a brief status message after a recording finishes, then clear it.
    private func showRecordingStatus(_ text: String) {
        recordingStatus = text
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if self?.recordingStatus == text { self?.recordingStatus = nil }
        }
    }

    // MARK: - Meeting notes

    private var isStartingMeeting = false
    /// Bumped when a meeting starts. A stop flow that waits (for a warning to finish speaking)
    /// checks it afterwards, so it can't speak over, or summarise during, a newer meeting.
    private var meetingGeneration = 0

    private func setupMeetingNotesCallbacks() {
        // The Meetings tab's Start/Stop button: same path as the voice commands.
        meetingNotes.onToggleRequested = { [weak self] in self?.toggleMeetingNotes() }
        meetingNotes.onPreparing = { [weak self] _ in
            // The mic isn't on yet during a download, so speaking can't end up in the transcript.
            self?.speakNotice("Un instant, je télécharge le modèle vocal pour cette langue. Ce téléchargement n’a lieu qu’une fois.")
        }
        meetingNotes.onStopRequested = { [weak self] in
            Task { await self?.stopMeetingNotes() }
        }
        meetingNotes.onFailure = { [weak self] reason in
            Task {
                self?.errorMessage = "Prise de notes interrompue. \(reason) La transcription est sauvegardée."
                await self?.stopMeetingNotes()
            }
        }
    }

    /// Notes button on the main screen.
    func toggleMeetingNotes() {
        Task {
            if meetingNotes.isActive { await stopMeetingNotes() }
            else if !isStartingMeeting { await startMeetingNotes() }
        }
    }

    private func startMeetingNotes() async {
        // The meeting only counts as active once listening starts, after the spoken "Taking
        // notes" — so a second tap or phrase in that window must be ignored here, or its failure
        // path would turn the wake-word listener back on next to the meeting's recognizer.
        guard !meetingNotes.isActive, !isStartingMeeting else { return }
        meetingGeneration += 1   // any earlier meeting's stop flow still speaking now stands down
        isStartingMeeting = true
        defer { isStartingMeeting = false }
        guard !isLiveVideoMode else {
            speakNotice("Arrête la vidéo en direct pour que je puisse prendre des notes.")
            return
        }
        // The meeting gets the mic: end the assistant session and keep the wake-word listener off
        // until the meeting stops (otherwise any restart path would start a second recognizer).
        cancelPendingAnswer()
        voiceCommandService.suspend()
        if isSessionActive { stopSession() }

        // Say it before listening starts, or the phone mic would transcribe our own voice.
        speakNotice("Je prends des notes. Dis « arrête de prendre des notes » pour terminer.")
        await waitForSpeechToFinish(timeout: 8)

        applyMeetingAudioRoute()
        do {
            try await meetingNotes.start()
        } catch MeetingNotesError.cancelled {
            // Stopped during setup: stopMeetingNotes already restored listening and said so.
        } catch {
            NSLog("[Meeting] couldn't start: %@", "\(error)")
            voiceCommandService.resume()
            startWakeWordListening()
            errorMessage = error.localizedDescription
            speakNotice("Je n’ai pas pu démarrer la prise de notes.")
        }
    }

    private func stopMeetingNotes() async {
        guard meetingNotes.isActive, !meetingNotes.isStopping else { return }
        let outcome = await meetingNotes.stop()
        if case .alreadyStopping = outcome { return }
        let generation = meetingGeneration
        voiceCommandService.resume()
        startWakeWordListening()   // also puts the audio route back the way the assistant wants it

        let meeting: Meeting
        switch outcome {
        case .saved(let m):
            meeting = m
        case .savedInMemoryOnly(let m):
            speakNotice("Impossible d’enregistrer cette réunion sur l’iPhone. Partage-la depuis l’onglet Réunions avant de fermer l’application pour la conserver.")
            // A new notice would cut this one off (the Apple and cloud voices stop on a new
            // speak), so let the warning finish first.
            await waitForSpeechToFinish(timeout: 20)
            guard generation == meetingGeneration else { return }   // a new meeting started meanwhile
            meeting = m
        case .nothingTranscribed:
            speakNotice("Je n’ai rien entendu, il n’y a rien à enregistrer.")
            return
        case .cancelledDuringSetup:
            speakNotice("J’ai arrêté avant le début de l’écoute. Le modèle continue de se télécharger pour la prochaine fois.")
            return
        case .alreadyStopping:
            return
        }
        if meetingNotes.summaryMustWaitForApp {
            await meetingNotes.summarize(id: meeting.id)   // marks it to be written when the app opens
            speakNotice("Transcription enregistrée. Je rédigerai les notes à la prochaine ouverture de l’application.")
            return
        }
        speakNotice("Je rédige les notes.")
        let updated = await meetingNotes.summarize(id: meeting.id)
        await waitForSpeechToFinish(timeout: 6)
        // A new meeting started while this summary was written: the notes are saved, but don't
        // talk over the new one.
        guard generation == meetingGeneration else { return }
        if let updated, updated.status == .ready, let summary = updated.summary {
            speakNotice(MeetingNotesLogic.spokenRecap(summary))
        } else {
            let why = updated?.summaryError.map { " \($0)" } ?? ""
            speakNotice("Transcription enregistrée, mais je n’ai pas pu rédiger le résumé.\(why) Tu peux réessayer depuis l’onglet Réunions.")
        }
    }

    /// The mic chosen in Settings → Voice → Meeting Notes. The glasses mic is deaf while the
    /// camera streams, so that case uses the phone.
    private func applyMeetingAudioRoute() {
        if settingsManager.settings.meetingMicSource == .glasses, glassesManager.isRegistered,
           !glassesManager.isStreaming,
           (try? AudioSessionManager.shared.configureForGlasses()) == true {
            NSLog("[Meeting] using the glasses mic")
            return
        }
        try? AudioSessionManager.shared.configureForPhone()
        NSLog("[Meeting] using the phone mic")
    }

    /// Speak a status line without adding it to History (it isn't a reply to anything).
    private func speakNotice(_ text: String) {
        if let neuralTTS {
            Task { await neuralTTS.speak(text) }
        } else {
            ttsService.speak(text)
        }
    }

    private func waitForSpeechToFinish(timeout: TimeInterval) async {
        // Give the engine a moment to start, then wait for it to go quiet.
        try? await Task.sleep(nanoseconds: 300_000_000)
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, ttsService.isSpeaking || NeuralSpeech.isAnySpeaking {
            try? await Task.sleep(nanoseconds: 150_000_000)
        }
    }

    // MARK: - Face recognition

    /// Route face-recognition commands using the on-device model as an intent classifier
    /// (agentic — no keyword matching, like OpenGlasses' face_recognition tool). Returns true
    /// if the command was a face command and was handled.
    private func handleFaceCommandIfNeeded(_ command: String) async -> Bool {
        let generation = conversationGeneration
        let classifiedIntent = await GemmaLocalService.shared.classifyFaceIntent(command)
        // A reset during classification invalidates this command, even when it isn't a face intent.
        guard generation == conversationGeneration else { return true }
        guard let intent = classifiedIntent else {
            return false   // model not loaded, or not a face command
        }
        await handleFaceIntent(intent, generation: generation)
        return true
    }

    /// Shared handling for the on-device text models (Gemma / Apple Foundation): one agentic
    /// generation that routes a face action, a web search, or a direct spoken answer.
    private func handleLocalCommand(_ command: String, llm: LocalTextLLM, isPhotoCommand: Bool) async {
        let generation = conversationGeneration
        if isPhotoCommand {
            // SmolVLM2 handles photos fully on-device; other local models are text-only
            // (Gemma E2B's vision hit the jetsam limit — see GemmaLocalModel.supportsOnDeviceVision).
            if settingsManager.settings.aiBackend == .localGemma && GemmaLocalService.shared.visionReady {
                print("[VoiceAgent] Photo command on local SmolVLM2 — capturing...")
                await captureAndSendPhoto(withPrompt: command)
                return
            }
            agentState = isSessionActive ? .listening : .idle
            speakResponse("Ce modèle local ne traite que le texte. Pour utiliser la caméra, sélectionne SmolVLM2, Gemini ou OpenClaw dans les réglages.")
            return
        }
        // Route the command. With Apple TTS, stream the answer: speak sentences as they generate.
        // Backends that can't stream (Apple FM) fall back to a plain route via the protocol's
        // default implementation — onPartial simply never fires. Face/tool routes emit JSON
        // starting with "{", so we only begin speaking once the streamed output's first non-space
        // char proves it's a plain answer — never for a structured route.
        let result: LocalAgent.RouteResult
        if canStreamSpeech {
            ttsStreaming = false
            ttsStreamSpokenChars = 0
            result = await llm.routeCommandStreaming(command) { [weak self] cumulative in
                guard let self, self.conversationGeneration == generation else { return }
                // Telemetry: the model has started producing. Marked before the JSON-route guard
                // below so a structured route still records its think time.
                MetricsCollector.shared.markFirstToken()
                let lead = cumulative.trimmingCharacters(in: .whitespacesAndNewlines).first
                guard let lead, lead != "{" else { return }   // JSON route → don't speak
                self.feedStreamingSpeech(cumulative, isFinal: false)
            }
        } else {
            // Non-streaming: no visibility into decode, so first-token is backfilled by
            // markGenerationDone and `ttft` legitimately covers the whole generation.
            result = await llm.routeCommand(command)
        }
        guard generation == conversationGeneration else { return }
        // The local route is not delivered through AIBackend.onAgentMessage (it returns a
        // RouteResult instead), so generation-done has to be marked here or the whole stage
        // breakdown after commit goes missing.
        MetricsCollector.shared.markGenerationDone()

        switch result {
        case .face(let intent):
            // Safety: if we mis-started streaming (answer contained a stray "{"), cancel it.
            if ttsStreaming { ttsService.stop(); ttsStreaming = false }
            await handleFaceIntent(intent, generation: generation)
            guard generation == conversationGeneration else { return }
        case .webSearch(let query):
            if ttsStreaming { ttsService.stop(); ttsStreaming = false }
            NSLog("[OV] web search: \"%@\"", query)
            var result = await WebSearchService.search(query)
            guard generation == conversationGeneration else { return }
            // Agentic retry: if the first query found nothing, let the model reformulate once.
            if result.isEmpty {
                let better = await llm.reformulateSearchQuery(question: command, triedQuery: query)
                guard generation == conversationGeneration else { return }
                if let better {
                    NSLog("[OV] web search retry: \"%@\"", better)
                    result = await WebSearchService.search(better)
                    guard generation == conversationGeneration else { return }
                }
            }
            let answer = await llm.answerWithSearchResult(question: command, result: result)
            guard generation == conversationGeneration else { return }
            speakResponse(answer)   // separate generation — not streamed here
            ConversationContext.shared.record(user: command, assistant: answer)
        case .answer(let text):
            if ttsStreaming {
                feedStreamingSpeech(text, isFinal: true)   // flush the tail, close the session
            } else {
                speakResponse(text)   // Kokoro, or non-streaming backend
            }
            ConversationContext.shared.record(user: command, assistant: text)
        }
        // Generation finishes well before the voice does (several sentences stay queued in TTS).
        // Don't stomp the state back to .listening while the reply is still being spoken — the
        // TTS-finished observers handle that transition at the right moment.
        guard generation == conversationGeneration else { return }
        if !ttsService.isSpeaking && !NeuralSpeech.isAnySpeaking {
            agentState = isSessionActive ? .listening : .idle
        }
    }

    /// Carry out a face action (camera capture + Apple Vision), shared by the cloud-backend
    /// classifier path and the Local-backend single-pass router.
    private func handleFaceIntent(_ intent: GemmaLocalService.FaceIntent, generation: Int) async {
        guard generation == conversationGeneration else { return }
        let face = FaceRecognitionService.shared
        switch intent.action {
        case "identify":
            agentState = .thinking
            guard let image = await currentGlassesImage() else {
                guard generation == conversationGeneration else { return }
                speakResponse("Impossible de récupérer une image. Vérifie que tes lunettes sont connectées.")
                return
            }
            guard generation == conversationGeneration else { return }
            let response = await face.identify(in: image)
            guard generation == conversationGeneration else { return }
            speakResponse(response)
        case "remember":
            agentState = .thinking
            guard !intent.name.isEmpty else {
                speakResponse("D’accord. Comment s’appelle cette personne ?")
                return
            }
            guard let image = await currentGlassesImage() else {
                guard generation == conversationGeneration else { return }
                speakResponse("Impossible de récupérer une image. Vérifie que tes lunettes sont connectées.")
                return
            }
            guard generation == conversationGeneration else { return }
            let response = await face.rememberFace(name: intent.name, from: image)
            guard generation == conversationGeneration else { return }
            speakResponse(response)
        case "forget":
            speakResponse(face.forgetFace(name: intent.name))
        case "list":
            speakResponse(face.listKnownFaces())
        default:
            break
        }
    }

    // MARK: - Photo capture

    /// Get a fresh UIImage frame from the glasses camera, then turn the camera off
    /// ("click and go") — unless we're in live video mode.
    private func currentGlassesImage() async -> UIImage? {
        guard glassesManager.isRegistered else { return nil }
        if !glassesManager.isStreaming { await glassesManager.startStreaming() }
        var frame: UIImage?
        for _ in 0..<40 {   // up to ~4s for a fresh frame
            if let f = glassesManager.lastFrame { frame = f; break }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        if frame == nil { frame = glassesManager.lastFrame }
        if glassesManager.isStreaming && !isLiveVideoMode {
            await glassesManager.stopStreaming()
        }
        // Do NOT touch the audio stack here. Tearing down / rebuilding the recognizer around the
        // camera is what broke the HFP mic: every rebuild forces a fresh Bluetooth SCO negotiation,
        // which the glasses can't service right after streaming (mic stays deaf for tens of seconds,
        // with an audible reconnect chirp per attempt). OpenGlasses keeps its wake-word engine + mic
        // tap alive straight through photo capture — audio just gaps during the stream and resumes
        // into the same running engine. We now do the same; see restartRecognition()'s engine check.
        return frame
    }

    /// Send a prompt (optionally with a photo) to whichever backend is currently selected.
    private func sendPromptToActiveBackend(_ prompt: String, imageData: Data?) async throws {
        let backend = AIBackendRegistry.backend(for: settingsManager.settings.aiBackend)
        // Backends that can't take an image (Apple FM text-only, Gemini streams video live)
        // receive just the prompt.
        try await backend.sendMessage(prompt, imageData: backend.supportsImageInput ? imageData : nil)
    }

    private func captureAndSendPhoto(withPrompt prompt: String) async {
        let startedStreamingForPhoto = !glassesManager.isStreaming
        let imageData = await detailedFrame()
        guard isSessionActive, !Task.isCancelled else {
            if startedStreamingForPhoto && !isLiveVideoMode { await glassesManager.stopStreaming() }
            return
        }

        NSLog("[OV] captureAndSendPhoto result: %@ (streaming=%@, registered=%@)",
              imageData == nil ? "NO IMAGE" : "\(imageData!.count) bytes",
              glassesManager.isStreaming ? "yes" : "no",
              glassesManager.isRegistered ? "yes" : "no")

        // "Click and go": now that we have the photo, turn the glasses camera off immediately —
        // before the (multi-second) model inference — so the LED doesn't stay on. Repeat photo
        // commands restart the camera reliably via freshLiveFrame(). Skip in live video mode.
        if (startedStreamingForPhoto || imageData != nil) && glassesManager.isStreaming && !isLiveVideoMode {
            NSLog("[OV] photo captured — stopping camera (click and go)")
            await glassesManager.stopStreaming()
        }

        // Send with or without image
        do {
            if let imageData = imageData {
                // The image is attached, so strip the "take a picture" wording — otherwise the
                // VLM replies "I can't take photos / please provide an image" before describing.
                let visionPrompt = visionPromptFromCommand(prompt)
                NSLog("[OV] Sending message with photo (%d bytes), prompt: \"%@\"", imageData.count, visionPrompt)
                try await sendPromptToActiveBackend(visionPrompt, imageData: imageData)
            } else {
                NSLog("[OV] No image available — capture returned nil; NOT sending to model")
                // Don't send a degraded text-only prompt to the model — that's what makes it
                // reply "please provide an image". Tell the user directly and stop.
                errorMessage = "Photo impossible. Vérifie la connexion et l’enregistrement de tes lunettes puis réessaie."
                speakResponse("Je n’ai pas pu prendre de photo avec les lunettes. Réessaie.")
            }
        } catch {
            print("[VoiceAgent] Failed to send: \(error)")
            errorMessage = "Échec de l’envoi. \(error.localizedDescription)"
            agentState = isSessionActive ? .listening : .idle
            if isSessionActive && !Task.isCancelled {
                speakResponse("J’ai pris la photo, mais l’analyse a échoué. Vérifie la connexion au moteur.")
            }

            // Stop streaming on error if we started it for this photo
            if startedStreamingForPhoto && glassesManager.isStreaming {
                await glassesManager.stopStreaming()
            }
        }
    }

    /// Capture photo from glasses and return the data
    private func capturePhotoFromGlasses() async -> Data? {
        // Clear any stale photo before requesting a fresh capture.
        glassesManager.lastPhotoData = nil
        NSLog("[OV] capturePhotoFromGlasses: requesting capture (streaming=%@)", glassesManager.isStreaming ? "yes" : "no")
        await glassesManager.capturePhoto()

        // Wait for photo data to appear (poll for up to 5 seconds)
        for _ in 0..<50 {
            if let photoData = glassesManager.lastPhotoData {
                glassesManager.lastPhotoData = nil
                NSLog("[OV] Photo captured: %d bytes", photoData.count)
                return photoData
            }
            try? await Task.sleep(nanoseconds: 100_000_000) // 100ms
        }

        NSLog("[OV] Photo capture TIMED OUT after 5s")
        return nil
    }

    /// Force a fresh live video frame, restarting the stream if it has stalled.
    /// More reliable than the one-shot photo capture for repeated requests in a session.
    func detailedFrame() async -> Data? {
        guard glassesManager.isRegistered else { return nil }
        let hd = UserDefaults.standard.object(forKey: "edith.detail") as? Bool ?? true
        if hd && !glassesManager.isStreaming && !isLiveVideoMode,
           let data = await glassesManager.detailPhoto(), let jpeg = EdithDesk.jpeg(data, edge: 2560) {
            if jpeg.count <= 4 * 1024 * 1024 { return jpeg }
            return EdithDesk.jpeg(data, edge: 1600)
        }
        guard !Task.isCancelled, isSessionActive else { return nil }
        return await freshLiveFrame()
    }

    // Compare edge energy near the centre, where the wearer aims the glasses.
    private static func sharpness(_ image: UIImage) -> Int {
        let n = 192
        let pixels = grayThumbnail(image, side: n)
        var score = 0
        for y in 24..<168 {
            for x in 24..<168 {
                let i = y * n + x
                let horizontal = Int(pixels[i - 1]) + Int(pixels[i + 1])
                let vertical = Int(pixels[i - n]) + Int(pixels[i + n])
                let delta = 4 * Int(pixels[i]) - horizontal - vertical
                score += delta * delta
            }
        }
        return score
    }

    private func bestFrame(_ first: UIImage) async -> Data? {
        var best = first
        var score = Self.sharpness(first)
        for _ in 0..<4 {
            try? await Task.sleep(for: .milliseconds(130))
            guard !Task.isCancelled, isSessionActive else { return nil }
            guard let next = glassesManager.lastFrame, next !== best else { continue }
            let candidate = Self.sharpness(next)
            if candidate > score { best = next; score = candidate }
        }
        return best.jpegData(compressionQuality: 0.94)
    }

    private func freshLiveFrame() async -> Data? {
        guard glassesManager.isRegistered else { return nil }
        if !glassesManager.isStreaming {
            await glassesManager.startStreaming()
        }
        // Wait for a NEW frame (clear first so we don't reuse a stale one).
        glassesManager.lastFrame = nil
        for _ in 0..<25 { // up to ~2.5s
            if let f = glassesManager.lastFrame {
                NSLog("[OV] fresh live frame acquired")
                return await bestFrame(f)
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        // Stream appears stalled — restart it once and retry.
        NSLog("[OV] live frame stalled — restarting stream")
        await glassesManager.stopStreaming()
        try? await Task.sleep(nanoseconds: 400_000_000)
        await glassesManager.startStreaming()
        glassesManager.lastFrame = nil
        for _ in 0..<30 { // up to ~3s
            if let f = glassesManager.lastFrame {
                NSLog("[OV] fresh live frame acquired after restart")
                return await bestFrame(f)
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        NSLog("[OV] freshLiveFrame: STILL no frame after restart")
        return nil
    }

    // MARK: - Glasses Video Integration

    /// Setup glasses callbacks to stream video to Gemini Vision
    private func setupGlassesCallbacks() {
        glassesManager.activateVoice = { [weak self] in
            guard let self else { return false }
            if !self.isSessionActive { self.startSession() }
            return self.isSessionActive
        }
        glassesManager.gesture = { [weak self] action in
            guard let self, self.isSessionActive, UserDefaults.standard.bool(forKey: "edith.gestures") else { return }
            if action == "répéter" {
                if self.agentState == .listening || self.agentState == .liveVideo { self.speakResponse(self.lastSpeech) }
            } else {
                self.ttsService.stop()
                NeuralSpeech.stopAll()
            }
        }
        print("[VoiceAgent] Setting up glasses video callbacks...")

        // Connect video frames from glasses to Gemini Vision (for live feed)
        // Note: GeminiVisionService.sendVideoFrame already throttles to 1fps
        glassesManager.onVideoFrame = { [weak self] image in
            guard let self else { return }
            // Send frame to Gemini Vision for live analysis
            self.geminiVision.sendVideoFrame(image)
            self.observeEdith(image)

            // Log periodically (every 30 frames = ~1 second at 30fps)
            Task { @MainActor in
                self.videoFrameCount += 1
                if self.videoFrameCount % 30 == 0 {
                    print("[VoiceAgent] Video frames processed: \(self.videoFrameCount)")
                }
            }
        }

        // Photo captured callback (for OpenClaw photo analysis)
        glassesManager.onPhotoCaptured = { data in
            print("[VoiceAgent] Photo captured: \(data.count) bytes")
            // Photos are handled via OpenClaw's attachment system
        }

        print("[VoiceAgent] Glasses callbacks configured")
    }

    // MARK: - TTS Integration

    /// The selected neural voice (Kokoro, Grok, OpenAI) when it can speak, else nil → Apple system voice.
    private var neuralTTS: NeuralSpeechEngine? { NeuralSpeech.active(settingsManager.settings) }

    /// True when the active speech engine is Apple's system voice (not a neural engine).
    ///
    /// This used to also gate whether the reply was STREAMED, because Kokoro runs on the Metal GPU
    /// alongside the on-device model and interleaving them risked contention. But waiting for the
    /// whole reply before speaking measured at ~1.2s of extra perceived latency per turn — Kokoro
    /// turns showed `tts_lead_in` of +0.01s (perfectly serialised) against Apple TTS's -1.4s
    /// (speech overlapping generation). Both engines now stream; if contention is real it shows up
    /// as `tokens_per_second` dropping, which is instrumented.
    private var usingAppleTTS: Bool {
        neuralTTS == nil
    }

    /// True when a streamed reply should be spoken sentence-by-sentence — now every engine.
    private var canStreamSpeech: Bool {
        usingAppleTTS || neuralTTS != nil
    }

    /// Feed the streamed reply to Apple TTS sentence-by-sentence. `cumulative` is the full text so
    /// far (the local model emits a growing snapshot each token). On non-final calls we speak only
    /// the sentences that have fully completed; on the final call we flush whatever remains.
    private func feedStreamingSpeech(_ cumulative: String, isFinal: Bool) {
        // Open a streamed utterance session on first content.
        if !ttsStreaming {
            guard !cumulative.isEmpty else { return }
            ttsStreaming = true
            ttsStreamSpokenChars = 0
            // Streamed replies never reach speakResponse, so this is where perceived latency ends
            // on the Apple-TTS path — and it lands EARLIER than on the Kokoro path, which is
            // exactly the difference `tts_lead_in_s` is meant to expose.
            // No metric marks here: opening the stream session hands NOTHING to an engine —
            // the first sentence may only complete a boundary seconds later. markTTSRequested
            // fires in speakStreamedChunk at the actual hand-off; markFirstAudio fires inside
            // the engines when sound actually starts.
            streamingNeuralTTS = neuralTTS
            if let neuralTTS = streamingNeuralTTS {
                neuralTTS.beginStreaming()
            } else {
                ttsService.beginStreaming()
            }
        }

        // The portion not yet handed to the speech queue.
        let spokenClamped = min(ttsStreamSpokenChars, cumulative.count)
        let start = cumulative.index(cumulative.startIndex, offsetBy: spokenClamped)
        let pending = cumulative[start...]

        if isFinal {
            let tail = pending.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tail.isEmpty { speakStreamedChunk(tail) }
            ttsStreamSpokenChars = cumulative.count
            if let neuralTTS = streamingNeuralTTS {
                neuralTTS.endStreaming()
            } else {
                ttsService.endStreaming()
            }
            ttsStreaming = false
            recordAssistantReply(cumulative)   // history: streamed reply is complete
            return
        }

        // Speak everything up to the last completed sentence boundary in the pending text.
        guard let boundary = TextChunking.lastSentenceBoundary(in: String(pending)) else { return }
        let pendingStr = String(pending)
        let sentence = String(pendingStr[..<boundary]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard sentence.count >= 2 else { return }   // don't voice a stray "." or "?"
        speakStreamedChunk(sentence)
        ttsStreamSpokenChars += pendingStr.distance(from: pendingStr.startIndex, to: boundary)
    }

    /// Speak one completed sentence on whichever engine is active.
    ///
    /// Both calls are synchronous enqueues now. The previous version wrapped Kokoro in a fresh
    /// `Task` per sentence — independent tasks are UNORDERED, so sentence 2 could synthesise and
    /// play before sentence 1 (the comment claiming order was preserved was wrong). Kokoro now
    /// owns a FIFO drained by a single task, making ordering structural.
    private func speakStreamedChunk(_ sentence: String) {
        // First-wins: the first sentence handed over starts the TTS TTFB clock.
        MetricsCollector.shared.markTTSRequested()
        if let neuralTTS = streamingNeuralTTS {
            neuralTTS.speakChunk(sentence)
        } else {
            ttsService.speakChunk(sentence)
        }
    }

    /// Speak AI response via TTS
    func silenceSpeech() {
        ttsService.stop()
        NeuralSpeech.stopAll()
        audioPlayback.stop()
        ttsStreaming = false
    }

    func speakResponse(_ text: String) {
        guard !text.isEmpty else { return }
        lastSpeech = text
        if !EdithLife.prive { recordAssistantReply(text) }
        let shorten = EdithLife.discret || EdithLife.brief || EdithLife.concentration || EdithCatalog.conduite || EdithCatalog.onceBrief
        if EdithCatalog.onceBrief { EdithCatalog.onceBrief = false }
        let spoken = EdithDesk.speakable(shorten ? EdithLife.shorten(text) : text)
        // Perceived latency ends here: the gap between this and speechEnd is the wearer's wait.
        // (An approximation — synthesis still has to start — but it is the moment we hand off,
        // and the difference between Kokoro and Apple TTS shows up in `ttsLeadIn`.)
        // Text is handed to an engine on the next line — TTFB clock starts now. The firstAudio
        // mark comes from the engine itself when sound actually starts; marking it here excluded
        // synthesis time, making TTS TTFB structurally zero and perceived latency optimistic.
        MetricsCollector.shared.markTTSRequested()
        // A neural voice (Kokoro on-device; Grok, OpenAI cloud) when selected + ready; otherwise Apple's.
        if let neuralTTS {
            Task { await neuralTTS.speak(spoken) }
        } else {
            ttsService.speak(spoken)
        }
    }

    // MARK: - Mid-turn questions

    /// Put a question to the user while a turn is still running (Hermes approvals and clarifying
    /// questions): speak it, then return the next thing they say, or nil after a minute. Spoken
    /// directly rather than through speakResponse, so it isn't recorded as the turn's answer.
    func askUser(_ prompt: String) async -> String? {
        cancelPendingAnswer()
        if let neuralTTS {
            questionPrompt = Task {
                guard !Task.isCancelled else { return }
                await neuralTTS.speak(prompt)
            }
        } else {
            ttsService.speak(prompt)
        }
        let id = UUID()
        return await withCheckedContinuation { continuation in
            pendingAnswer = (id, continuation)
            Task {
                try? await Task.sleep(for: .seconds(60))
                if let pending = self.pendingAnswer, pending.id == id {
                    self.pendingAnswer = nil
                    pending.continuation.resume(returning: nil)
                }
            }
        }
    }

    /// Drop the open question with no answer (a stop, a barge-in, or Hermes withdrew it), so a
    /// later command can't answer it: to an approval, no answer is a no.
    private func cancelPendingAnswer() {
        guard let pending = pendingAnswer else { return }
        pendingAnswer = nil
        // Stop reading the question out, too: it no longer takes an answer.
        questionPrompt?.cancel()
        questionPrompt = nil
        ttsService.stop()
        NeuralSpeech.stopAll()
        pending.continuation.resume(returning: nil)
    }

    // MARK: - History

    /// History: persist the assistant's reply, but only when it answers a recorded user command —
    /// system utterances ("Live video mode active", connection errors) stay out of History.
    private func recordAssistantReply(_ text: String) {
        guard historyAwaitingReply else { return }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        ConversationManager.shared.addAssistantMessage(clean)
        historyAwaitingReply = false
    }

    /// History (live video / realtime modes): commands don't pass through onCommandCaptured there,
    /// so record the user+assistant pair at each turn boundary. Transcript only — video frames are
    /// never stored (same policy as Meta's live AI history).
    private func recordLiveTurn() {
        let user = userTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        let reply = aiTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !reply.isEmpty, reply != historyLastLiveReply else { return }
        if !user.isEmpty { ConversationManager.shared.addUserMessage(user) }
        ConversationManager.shared.addAssistantMessage(reply)
        historyLastLiveReply = reply
        historyAwaitingReply = false
    }

    // MARK: - Tool Handlers (OpenClaw device-side tools)

    /// Handle take_photo tool call
    private func handleTakePhotoTool(completion: @escaping (String) -> Void) async {
        print("[VoiceAgent] Handling take_photo tool")

        if glassesManager.isStreaming {
            // Capture from glasses
            await glassesManager.capturePhoto()

            // Wait for photo to be captured (via callback)
            // Set up one-time handler for the photo
            let originalHandler = glassesManager.onPhotoCaptured
            glassesManager.onPhotoCaptured = { [weak self] data in
                // Restore original handler
                self?.glassesManager.onPhotoCaptured = originalHandler

                // Send photo to OpenClaw as attachment in next message
                Task {
                    do {
                        try await OpenClawService.shared.sendMessage("Here's the photo I just captured.", imageData: data)
                        completion("Photo captured and sent for analysis.")
                    } catch {
                        completion("Photo captured but failed to send: \(error.localizedDescription)")
                    }
                }
            }

            // Timeout after 5 seconds
            Task { [weak self] in
                try? await Task.sleep(nanoseconds: 5_000_000_000)
                guard let self else { return }
                if self.glassesManager.onPhotoCaptured != nil {
                    self.glassesManager.onPhotoCaptured = originalHandler
                    completion("Photo capture timed out.")
                }
            }
        } else if let lastFrame = glassesManager.lastFrame,
                  let jpegData = lastFrame.jpegData(compressionQuality: 0.8) {
            // Use last frame if available
            do {
                try await OpenClawService.shared.sendMessage("Here's what I can see.", imageData: jpegData)
                completion("Captured current view and sent for analysis.")
            } catch {
                completion("Failed to send image: \(error.localizedDescription)")
            }
        } else {
            completion("Camera is not available. Please connect glasses and start streaming first.")
        }
    }

    /// Handle describe_scene tool call (uses Gemini Vision)
    private func handleDescribeSceneTool(args: [String: Any], completion: @escaping (String) -> Void) async {
        print("[VoiceAgent] Handling describe_scene tool")

        let prompt = args["prompt"] as? String ?? "Décris en français ce que tu vois sur cette image."

        // Capture photo and send to OpenClaw for analysis
        if let lastFrame = glassesManager.lastFrame,
           let jpegData = lastFrame.jpegData(compressionQuality: 0.8) {
            do {
                try await OpenClawService.shared.sendMessage(prompt, imageData: jpegData)
                completion("Image captured and sent for analysis.")
            } catch {
                completion("Failed to analyze scene: \(error.localizedDescription)")
            }
        } else if glassesManager.isStreaming {
            // Try to capture a photo
            await glassesManager.capturePhoto()
            // Wait briefly for photo
            try? await Task.sleep(nanoseconds: 500_000_000)
            if let photoData = glassesManager.lastPhotoData {
                glassesManager.lastPhotoData = nil
                do {
                    try await OpenClawService.shared.sendMessage(prompt, imageData: photoData)
                    completion("Photo captured and sent for analysis.")
                } catch {
                    completion("Failed to send photo: \(error.localizedDescription)")
                }
            } else {
                completion("Failed to capture photo.")
            }
        } else {
            completion("Camera is not available. Please connect glasses and start streaming first, or say 'start video stream' for live mode.")
        }
    }
}

// MARK: - Text chunking (pure, unit-testable)

/// Pure text helpers for sentence-streamed TTS.
enum TextChunking {
    /// Index just past the last sentence terminator (. ! ? or newline) in `s`, or nil if none.
    /// A `.`/`!`/`?` only counts when followed by whitespace or end-of-text, so decimals like
    /// "2.5" and abbreviations don't get split mid-number.
    static func lastSentenceBoundary(in s: String) -> String.Index? {
        let terminators: Set<Character> = [".", "!", "?"]
        var boundary: String.Index? = nil
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            let next = s.index(after: i)
            if c == "\n" {
                boundary = next
            } else if terminators.contains(c) {
                let followedByBreak = next == s.endIndex || s[next] == " " || s[next] == "\n"
                if followedByBreak { boundary = next }
            }
            i = next
        }
        return boundary
    }

    /// Split `s` into speakable sentence chunks using the same boundary rules as
    /// `lastSentenceBoundary` (terminator followed by a break, or newline). Chunks are trimmed;
    /// empties dropped; text after the last terminator is included as a final chunk.
    /// Used by Kokoro TTS to synthesize per-sentence — one long reply in a single MLX pass
    /// spikes memory proportional to its length (jetsam risk next to SmolVLM2).
    static func sentences(_ s: String) -> [String] {
        let terminators: Set<Character> = [".", "!", "?"]
        var result: [String] = []
        var current = ""
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            current.append(c)
            let next = s.index(after: i)
            let isBoundary = c == "\n"
                || (terminators.contains(c) && (next == s.endIndex || s[next] == " " || s[next] == "\n"))
            if isBoundary {
                let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { result.append(trimmed) }
                current = ""
            }
            i = next
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { result.append(tail) }
        return result
    }
}

extension VoiceAgentViewModel {
    func anticipateEvent() {
        guard UserDefaults.standard.bool(forKey: "edith.anticipate"), isSessionActive,
              agentState == .listening, let (key, minutes) = EdithDesk.shared.imminent(),
              lastCalendarEvent != key else { return }
        lastCalendarEvent = key
        speakResponse("Ton prochain rendez-vous commence dans \(minutes) minutes.")
    }

    func announceHardware(_ alert: String) {
        guard isSessionActive, !alert.isEmpty, agentState == .listening,
              UserDefaults.standard.bool(forKey: "edith.alerts") else { return }
        speakResponse(alert)
    }

    private func setReport(_ text: String, images: [Data]) {
        if let file = reportFile { try? FileManager.default.removeItem(at: file) }
        reportImages = images
        readingOffset = 0
        rapportEdith = EdithReport.redact(text)
        let written = EdithReport.writePDF(rapportEdith, images: images)
        reportFile = written.0
        if written.0 == nil {
            pendingPDF = (rapportEdith, images)
            EdithDesk.shared.message = written.1
        } else {
            pendingPDF = nil
        }
    }

    private func retryPendingPDF() {
        guard let pending = pendingPDF else { return }
        let written = EdithReport.writePDF(pending.0, images: pending.1)
        if let url = written.0 {
            reportFile = url
            pendingPDF = nil
            EdithDesk.shared.message = "PDF créé après déverrouillage."
        }
    }

    func openDesk(_ page: EdithPage) {
        shortcutID = nil
        relayTool = nil
        connections = false
        edithPage = page
        showDesk = true
    }

    func captureForInspection() async {
        guard isSessionActive, agentState == .listening, !EdithDesk.shared.busy else { return }
        EdithDesk.shared.inspection = true
        _ = await edithCommand("Ajoute cette image au rapport")
    }

    private func documentVoice(_ command: String, phrase: String) async -> Bool {
        let desk = EdithDesk.shared
        if phrase.hasPrefix("precise le rapport ") || phrase.hasPrefix("question sur la photo ") {
            guard !reportImages.isEmpty else {
                speakResponse("Demande d’abord un rapport photo dans cette session.")
                return true
            }
            await produireRapport(command, followUp: true)
            return true
        }
        switch phrase {
        case "ouvre le rapport", "lis le rapport", "continue le rapport", "repete le resume", "lis la suite", "detaille":
            guard !rapportEdith.isEmpty else { speakResponse("Aucun rapport disponible."); return true }
            if phrase == "ouvre le rapport" { afficherRapport = true; speakResponse("Rapport ouvert.") }
            else if phrase == "repete le resume" { speakResponse(String(rapportEdith.prefix(400))) }
            else if phrase == "detaille" {
                let previous = EdithLife.discret
                EdithLife.discret = false
                speakResponse(String(rapportEdith.prefix(700)))
                EdithLife.discret = previous
            }
            else {
                if phrase == "lis le rapport" { readingOffset = 0 }
                let rest = rapportEdith.dropFirst(readingOffset)
                guard !rest.isEmpty else { speakResponse("Fin du rapport."); return true }
                let excerpt = rest.prefix(705)
                let end = excerpt.count < rest.count ? excerpt.lastIndex(where: { $0.isWhitespace }) : nil
                let part = end.map { String(excerpt[...$0]) } ?? String(excerpt)
                readingOffset += part.count
                speakResponse(part + (readingOffset < rapportEdith.count ? " Dis « Continue le rapport » pour la suite." : ""))
            }
        case "commence un scan", "commence un scan multipage", "ajoute une page", "retire la derniere page", "termine le scan", "annule le scan":
            guard !desk.busy, rapportActif == nil else { speakResponse("Lecture en cours."); return true }
            if phrase.hasPrefix("commence") {
                if scanPages == nil { scanPages = [] }
                speakResponse("Scan local ouvert. Cadre le document et dis « Ajoute une page ».")
                return true
            }
            guard var pages = scanPages else { speakResponse("Dis « Commence un scan »."); return true }
            if phrase == "annule le scan" { scanPages = nil; speakResponse("Scan annulé."); return true }
            if phrase == "retire la derniere page" {
                _ = pages.popLast()
                scanPages = pages
                speakResponse("\(pages.count) pages conservées.")
                return true
            }
            if phrase == "termine le scan" {
                guard !pages.isEmpty else { speakResponse("Ajoute une page d’abord."); return true }
                let text = pages.enumerated().map { "Page \($0.offset + 1)\n\($0.element)" }.joined(separator: "\n\n")
                setReport(text, images: [])
                scanPages = nil
                afficherRapport = true
                speakResponse("Document de \(pages.count) pages. Vérifie la transcription. Dis « Lis le rapport ».")
                return true
            }
            guard pages.count < 20 else { speakResponse("Limite atteinte. Termine le scan."); return true }
            desk.busy = true
            defer { desk.busy = false }
            let turn = UUID()
            edithTurn = turn
            agentState = .thinking
            let streaming = glassesManager.isStreaming
            let image = await detailedFrame()
            if !streaming && !isLiveVideoMode { await glassesManager.stopStreaming() }
            guard turn == edithTurn, isSessionActive else { return true }
            guard let image, let text = try? await EdithDesk.read(image), !text.isEmpty else {
                if turn == edithTurn && isSessionActive { speakResponse("Page illisible. Cadre-la à plat et recommence.") }
                return true
            }
            guard turn == edithTurn, isSessionActive, scanPages != nil else { return true }
            guard pages.last != text else { speakResponse("Page identique à la précédente. Je ne l’ajoute pas."); return true }
            scanPages?.append(text)
            speakResponse("Page \(pages.count + 1) ajoutée. Première ligne. " + String(text.prefix(75)))
        default: return false
        }
        return true
    }

    private func relayVoice(phrase: String) async -> Bool {
        if EdithPrivacy.offline, EdithVoiceRequest(phrase) != nil {
            speakResponse(EdithPrivacy.refuseRemote("La recherche ou la météo"))
            return true
        }
        guard let request = EdithVoiceRequest(phrase) else { return false }
        let turn = UUID()
        edithTurn = turn
        agentState = .thinking
        do {
            let reply = try await request.run()
            if !EdithPlugins.shared.enabled(request.route) {
                if isSessionActive && turn == edithTurn { speakResponse("Le plugin a été coupé pendant la requête. Le résultat distant n’est pas restitué.") }
                return true
            }
            if isSessionActive && turn == edithTurn { speakResponse(String(reply.prefix(750))) }
        } catch {
            if isSessionActive && turn == edithTurn { speakResponse(error.localizedDescription) }
        }
        return true
    }

    private func edithCommand(_ command: String) async -> Bool {
        let desk = EdithDesk.shared
        let phrase = EdithPhrase.prepare(command).key
        if ["lis ce document", "lis ce texte", "lis le code", "lis l ecran"].contains(phrase),
           !EdithPlugins.shared.enabled("local.read") {
            speakResponse("Le plugin lecture est désactivé.")
            return true
        }
        if let route = EdithEndpoint.spoken(phrase) {
            guard EdithPlugins.shared.enabled(route) else {
                speakResponse("Cet outil est désactivé dans Plugins.")
                return true
            }
            openDesk(.relay)
            relayTool = route
            speakResponse(route.title + ". Vérifie sur ton iPhone.")
            return true
        }
        if let page = EdithPage.allCases.first(where: { $0.commands.contains(phrase) }) {
            if page == .tesla && !EdithPlugins.shared.tesla {
                openDesk(.plugins)
                speakResponse("Active Tesla dans Plugins.")
                return true
            }
            openDesk(page)
            speakResponse(page.rawValue)
            return true
        }
        if ["lis l ecran", "lis cet ecran", "lis mon ecran", "lis le texte a l ecran", "lis ce qui est ecrit a l ecran"].contains(phrase) {
            return await edithCommand("Lis ce document")
        }
        let fixed = ["retrouve cette vue", "ou ai je deja vu ca", "prends une reference", "compare avec la reference", "qu est ce qui a change",
                     "etape suivante", "etape precedente", "repete l etape", "reprends la liste",
                     "commence une inspection", "ajoute cette image au rapport", "termine l inspection",
                     "annule l inspection", "lis ce document", "lis le code", "etat des lunettes",
                     "ouvre mon espace", "etat des missions", "fais mon briefing"]
        let prefixes = ["retiens que ", "memorise cette image ", "retrouve en memoire ", "prepare une mission "]
        let prefix = prefixes.first { phrase.hasPrefix($0) }
        guard fixed.contains(phrase) || prefix != nil else { return false }
        let words = command.split(whereSeparator: { $0.isWhitespace })
        let value = words.dropFirst(prefix?.split(separator: " ").count ?? 0).joined(separator: " ")
        guard !desk.busy else { speakResponse("Une demande est déjà en cours."); return true }
        desk.recordIntent(prefix ?? phrase)
        let turn = UUID()
        edithTurn = turn
        desk.busy = true
        defer { desk.busy = false }
        func say(_ text: String) {
            if edithTurn == turn && isSessionActive { speakResponse(text) }
        }
        do {
            switch prefix ?? phrase {
            case "etape suivante": say(desk.moveStep(1))
            case "etape precedente": say(desk.moveStep(-1))
            case "repete l etape", "reprends la liste": say(desk.currentStep)
            case "commence une inspection":
                desk.inspection = true
                say("Inspection ouverte. \(desk.photos.count) vue enregistrée sur six.")
            case "annule l inspection":
                desk.photos = []
                reportNotes = ""
                desk.inspection = false
                say("Inspection annulée.")
            case "termine l inspection":
                guard !desk.photos.isEmpty else { say("Ajoute une image au rapport."); return true }
                openDesk(.inspection)
                say("Vérifie les vues et confirme sur l’iPhone avant de les envoyer à ChatGPT.")
            case "ouvre mon espace": openDesk(.home); say("Espace Édith ouvert.")
            case "etat des lunettes": say(glassesManager.hardware + ". " + glassesManager.powerAlert + " " + EdithHardware.spokenMatrix())
            case "fais mon briefing", "etat des missions":
                await desk.refresh()
                let n = desk.jobs.filter { $0.pending }.count
                let calendar = phrase == "fais mon briefing" ? desk.nextEvent() : ""
                say("\(calendar) \(glassesManager.hardware). \(n) mission en cours. \(desk.photos.count) vue en attente. \(desk.entries.count) souvenirs.")
            case "retiens que ":
                guard !value.isEmpty else { say("Que dois-je retenir ?"); return true }
                try desk.remember(value)
                say("C’est enregistré sur ton iPhone.")
            case "retrouve en memoire ":
                guard !value.isEmpty else { say("Précise ta recherche."); return true }
                if let entry = desk.matches(value).first {
                    say("Le \(entry.date.formatted(date: .numeric, time: .shortened)), \(String(entry.text.prefix(350)))")
                } else { say("Aucun souvenir correspondant.") }
            case "prepare une mission ":
                desk.draft = value
                openDesk(.missions)
                say("Vérifie la mission puis confirme sur l’iPhone.")
            default:
                if phrase == "ajoute cette image au rapport" && (!desk.inspection || desk.photos.count >= 6) {
                    say(desk.inspection ? "Six vues maximum." : "Commence une inspection d’abord.")
                    return true
                }
                agentState = .thinking
                let stream = glassesManager.isStreaming
                let image = await detailedFrame()
                if !stream && !isLiveVideoMode { await glassesManager.stopStreaming() }
                guard turn == edithTurn, isSessionActive else { return true }
                guard let jpeg = image else { say("Aucune vue exploitable."); return true }
                if phrase == "retrouve cette vue" || phrase == "ou ai je deja vu ca" {
                    let samples = desk.entries.reduce(into: [UUID: Data]()) { photos, entry in
                        if let data = entry.jpeg { photos[entry.id] = data }
                    }
                    guard !samples.isEmpty else { say("Mémorise d’abord une image sur ton iPhone."); return true }
                    let matches = await EdithDesk.nearestViews(jpeg, samples: samples)
                    guard turn == edithTurn, isSessionActive else { return true }
                    desk.visualMatches = matches
                    guard let best = matches.first, let entry = desk.entries.first(where: { $0.id == best }) else {
                        say("Je n’ai pas pu comparer ces vues."); return true
                    }
                    openDesk(.memory)
                    say("À vérifier. Le souvenir le plus proche est " + String(entry.text.prefix(140)) + ", du " + entry.date.formatted(date: .numeric, time: .shortened))
                } else if phrase == "ajoute cette image au rapport" {
                    guard desk.inspection else { return true }
                    desk.photos.append(jpeg)
                    say("Vue \(desk.photos.count) ajoutée.")
                } else if prefix == "memorise cette image " {
                    try desk.remember(value, image: EdithDesk.jpeg(jpeg, edge: 800))
                    say("Image mémorisée sur l’iPhone.")
                } else {
                    let result = try await EdithDesk.read(jpeg)
                    guard turn == edithTurn, isSessionActive else { return true }
                    if phrase == "prends une reference" {
                        guard !result.isEmpty else { say("Lecture impossible. Réessaie."); return true }
                        desk.reference = result
                        desk.comparison = ""
                        desk.lastRead = ""
                        say("Référence lue. Dis ensuite, compare avec la référence.")
                    } else if phrase == "compare avec la reference" || phrase == "qu est ce qui a change" {
                        desk.lastRead = result
                        desk.comparison = ""
                        say(String(desk.compareReadings(result).prefix(420)))
                    } else if phrase == "lis le code" {
                        let codes = (try? await EdithDesk.readCodes(jpeg)) ?? []
                        if codes.isEmpty { say("Aucun code lisible. Aucune adresse n’a été ouverte.") }
                        else {
                            var spoken = codes.map(EdithField.describeCode).joined(separator: " ")
                            if let first = codes.first, first.filter(\.isNumber).count >= 8 {
                                spoken += " " + (await EdithField.identify(first))
                            }
                            say(String(spoken.prefix(500)))
                        }
                    } else if phrase == "lis ce document" {
                        let text = (try? await EdithDesk.readText(jpeg)) ?? ""
                        desk.lastRead = text
                        desk.comparison = ""
                        say(text.isEmpty ? "Aucun texte lisible. Je n’invente pas le contenu." : String(text.prefix(400)))
                    } else {
                        desk.lastRead = result
                        desk.comparison = ""
                        say(result.isEmpty ? "Aucun texte ni code lisible." : String(result.prefix(400)))
                    }
                }
            }
        } catch { say("Impossible de terminer cette demande. Vérifie le stockage et la qualité de l’image.") }
        return true
    }

    private func handleRegistry(_ command: String, prepared: EdithPhrase.Prepared) async -> Bool {
        let key = prepared.key
        if key.contains("finalement") && (key.contains("annule") || key.contains("laisse tomber")) {
            rapportActif = nil
            edithTurn = UUID()
            speakResponse("Demande annulée.")
            return true
        }
        if key.contains("empecher") && (key.contains("coffre") || key.contains("recharge") || key.contains("tesla")) {
            speakResponse("Aucune commande véhicule. La question n’exécute rien.")
            return true
        }
        if prepared.negated && (key.contains("recharge") || key.contains("coffre") || key.contains("tesla")) {
            speakResponse("Aucune commande véhicule. La négation a été respectée.")
            return true
        }
        if prepared.negated && !["annule", "annule le scan", "annule l inspection"].contains(key) {
            return false
        }
        if key.hasPrefix("comment utiliser") {
            let query = EdithPhrase.payload(original: prepared.original, after: ["comment utiliser ", "Comment utiliser "])
            speakResponse(EdithRegistry.usage(for: query.isEmpty ? command : query))
            return true
        }
        if ["que peux tu faire sans reseau", "quels plugins fonctionnent sans connexion", "plugins hors ligne", "plugins sans connexion"].contains(key) {
            speakResponse(EdithRegistry.offlinePluginsSpoken())
            return true
        }
        if key.hasPrefix("pourquoi") && key.contains("indisponible") {
            speakResponse(EdithRegistry.whyUnavailable(prepared.original))
            return true
        }
        if ["que peux tu faire", "aide", "affiche les commandes", "quelles commandes"].contains(key) {
            speakResponse(EdithRegistry.helpText())
            return true
        }
        if ["quels plugins sont actifs", "plugins actifs", "etat des plugins"].contains(key) {
            speakResponse(EdithRegistry.pluginsSpoken())
            return true
        }
        if ["annule", "annule ca", "laisse tomber"].contains(key) {
            rapportActif = nil
            edithTurn = UUID()
            EdithScan.shared.pendingReplace = false
            if EdithLife.shared.albumActive { EdithLife.shared.stopAlbum(clearFrames: true) }
            speakResponse("Demande annulée.")
            return true
        }
        if ["repete", "repete ca", "tu peux repeter"].contains(key) {
            speakResponse(lastSpeech.isEmpty ? "Rien à répéter." : lastSpeech)
            return true
        }
        if ["epelle", "epelle ca", "tu peux epeler"].contains(key) {
            speakResponse(EdithDesk.spelled(lastSpeech.isEmpty ? EdithDesk.shared.lastRead : lastSpeech))
            return true
        }
        if ["continue", "continue la lecture"].contains(key) {
            if !rapportEdith.isEmpty { return await documentVoice(command, phrase: "continue le rapport") }
            if EdithScan.shared.active { speakResponse(EdithScan.shared.move(1)); return true }
            speakResponse("Rien à continuer.")
            return true
        }
        if key.hasPrefix("precise le rapport") || key.hasPrefix("question sur la photo") {
            await produireRapport(command, followUp: true)
            return true
        }
        if ["zoome sur l etiquette", "zoome l etiquette", "lis l etiquette de plus pres"].contains(key) {
            guard let jpeg = lastFacts.last?.jpeg ?? reportImages.last else {
                speakResponse("Aucune photo de rapport à relire. Demande d’abord un rapport.")
                return true
            }
            let text = await EdithField.screenText(jpeg)
            speakResponse(text.isEmpty ? "Étiquette illisible sur la photo déjà prise. Je ne reprends pas de photo sans ta demande." : "Lecture de la photo déjà prise. " + String(text.prefix(320)))
            return true
        }
        if ["ajoute un autre angle", "prends un autre angle"].contains(key) {
            await produireRapport(command, extraAngle: true)
            return true
        }
        if ["compare avant et apres", "compare avant apres", "compare les deux interventions", "qu est ce qui a change sur l installation"].contains(key) {
            guard lastFacts.count >= 2 || (!EdithDesk.shared.reference.isEmpty && !EdithDesk.shared.lastRead.isEmpty) else {
                speakResponse("Il faut deux lectures. Prends une référence, puis une nouvelle vue.")
                return true
            }
            if lastFacts.count >= 2 {
                speakResponse(String(EdithDesk.differences(lastFacts[lastFacts.count - 2].text, lastFacts.last?.text ?? "").prefix(420)))
            } else {
                speakResponse(String(EdithDesk.shared.compareReadings(EdithDesk.shared.lastRead).prefix(420)))
            }
            return true
        }
        if ["partage le pdf", "partage le rapport"].contains(key) {
            guard let file = reportFile else {
                speakResponse(pendingPDF == nil ? "Aucun PDF disponible. Je n’annonce pas un fichier absent." : "Le PDF n’est pas encore créé. Déverrouille l’iPhone.")
                return true
            }
            partagerRapport = true
            afficherRapport = true
            speakResponse("PDF prêt. Confirme le partage sur l’iPhone. Aucun envoi automatique.")
            _ = file
            return true
        }
        if ["oublie les images", "supprime les images du rapport", "efface les photos du rapport"].contains(key) {
            reportImages = []
            lastFacts = []
            if let file = reportFile { try? FileManager.default.removeItem(at: file) }
            reportFile = nil
            speakResponse("Images du rapport oubliées.")
            return true
        }
        if ["rapport sans photo", "version expurgee", "rapport expurge"].contains(key) {
            guard !lastFacts.isEmpty || !rapportEdith.isEmpty else { speakResponse("Aucun rapport à expurger."); return true }
            reportWithPhotos = false
            let text = lastFacts.isEmpty ? EdithReport.redact(rapportEdith) : EdithReport.local(objective: "version expurgée", facts: lastFacts, includePhotos: false)
            setReport(text, images: [])
            speakResponse("Version expurgée prête, sans photo. Les secrets lisibles sont masqués.")
            reportWithPhotos = true
            return true
        }
        if await handleScan(key, command: command) { return true }
        if await handleAssist(key, original: prepared.original) { return true }
        if await handleComplement(key, original: prepared.original) { return true }
        if await handleAutomation(key, original: prepared.original) { return true }
        return false
    }

    private func handleAutomation(_ key: String, original: String) async -> Bool {
        if ["liste les automatisations", "quelles automatisations"].contains(key) {
            speakResponse(EdithAutomations.shared.spokenList())
            return true
        }
        if key.hasPrefix("quand je dis ") {
            speakResponse(EdithAutomations.shared.propose(from: original) ?? "Automatisation non comprise.")
            return true
        }
        if ["simule l automatisation", "simule l'automatisation"].contains(key) {
            speakResponse(EdithAutomations.shared.simulate())
            return true
        }
        if ["je confirme l automatisation", "je confirme l'automatisation"].contains(key) {
            speakResponse(EdithAutomations.shared.confirm())
            return true
        }
        if key.hasPrefix("suspends l automatisation ") || key.hasPrefix("suspend l automatisation ") {
            let name = EdithPhrase.payload(original: original, after: ["suspends l’automatisation ", "suspends l automatisation ", "suspend l’automatisation "])
            speakResponse(EdithAutomations.shared.suspend(name.isEmpty ? original : name))
            return true
        }
        if key.hasPrefix("supprime l automatisation ") {
            let name = EdithPhrase.payload(original: original, after: ["supprime l’automatisation ", "supprime l automatisation "])
            speakResponse(EdithAutomations.shared.remove(name.isEmpty ? original : name))
            return true
        }
        if key.hasPrefix("modifie l automatisation ") {
            let payload = EdithPhrase.payload(original: original, after: ["modifie l’automatisation ", "modifie l automatisation "])
            let parts = payload.components(separatedBy: " fais ")
            let steps = parts.count == 2 ? parts[1].replacingOccurrences(of: " puis ", with: "|").split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) } : []
            speakResponse(parts.count == 2 ? EdithAutomations.shared.modify(parts[0], steps: steps) : "Dis le nom puis « fais » puis les étapes.")
            return true
        }
        if key.hasPrefix("renomme l automatisation ") {
            let payload = EdithPhrase.payload(original: original, after: ["renomme l’automatisation ", "renomme l automatisation "])
            let parts = payload.components(separatedBy: " en ")
            speakResponse(parts.count == 2 ? EdithAutomations.shared.rename(parts[0], to: parts[1]) : "Dis l’ancien nom puis « en » puis le nouveau nom.")
            return true
        }
        guard !runningAutomation, let automation = EdithAutomations.shared.match(key) else { return false }
        guard EdithAutomations.shared.noteRun(automation.trigger) else {
            speakResponse("Limite de répétition atteinte pour « \(automation.name) ».")
            return true
        }
        runningAutomation = true
        defer { runningAutomation = false }
        speakResponse("Automatisation \(automation.name).")
        for step in automation.steps {
            let prepared = EdithPhrase.prepare(step)
            if await handleRegistry(step, prepared: prepared) { continue }
            if await handleScan(prepared.key, command: step) { continue }
            if await handleAssist(prepared.key, original: step) { continue }
            if await handleComplement(prepared.key, original: step) { continue }
            speakResponse("Étape non exécutée localement : \(step).")
        }
        return true
    }

    private func handleScan(_ key: String, command: String) async -> Bool {
        let scan = EdithScan.shared
        if ["commence un scan", "commence un scan multipage", "reprends le scan"].contains(key) {
            guard EdithPlugins.shared.enabled("local.scan") else { speakResponse("Le plugin scan est désactivé."); return true }
            speakResponse(scan.start())
            return true
        }
        if key == "annule le scan" { speakResponse(scan.cancel()); return true }
        if key == "retire la derniere page" { speakResponse(scan.dropLast()); return true }
        if key.hasPrefix("mets la page ") || key.hasPrefix("deplace la page ") {
            let numbers = key.split(separator: " ").compactMap { EdithGuide.pageNumber(String($0)) }
            guard numbers.count >= 2 else { speakResponse("Précise la page à déplacer et sa nouvelle place."); return true }
            speakResponse(scan.reorder(from: numbers[0] - 1, to: numbers[1] - 1))
            return true
        }
        if ["remplace la page", "remplace la derniere page", "reprends la page"].contains(key) || key.hasPrefix("remplace la page ") {
            if key.hasPrefix("remplace la page "), let number = EdithGuide.firstPageNumber(in: key), scan.pages.indices.contains(number - 1) {
                scan.cursor = number - 1
                scan.pendingReplace = true
                speakResponse("Cadre à nouveau la page \(number), puis dis « Ajoute une page ».")
                return true
            }
            scan.pendingReplace = true
            speakResponse("Cadre à nouveau la page, puis dis « Ajoute une page » pour la remplacer.")
            return true
        }
        if ["page suivante", "lis la page suivante"].contains(key) { speakResponse(scan.move(1)); return true }
        if ["page precedente", "lis la page precedente"].contains(key) { speakResponse(scan.move(-1)); return true }
        if key.hasPrefix("question sur la page") || key.hasPrefix("question sur le scan") {
            speakResponse(scan.ask(command))
            return true
        }
        if key == "lis tout le scan" || key == "lis le scan en entier" {
            guard !scan.pages.isEmpty else { speakResponse("Aucune page scannée à lire."); return true }
            setReport(scan.assembled(), images: scan.images)
            return await documentVoice(command, phrase: "lis le rapport")
        }
        if key == "termine le scan" {
            guard scan.active, !scan.pages.isEmpty else { speakResponse("Ajoute une page d’abord."); return true }
            let text = scan.assembled()
            setReport(text, images: scan.images)
            scan.active = false
            afficherRapport = true
            speakResponse("Document de \(scan.pages.count) pages. " + (reportFile == nil ? EdithDesk.shared.message : "Vérifie la transcription. Dis « Lis le rapport »."))
            return true
        }
        if key == "ajoute une page" {
            guard EdithPlugins.shared.enabled("local.scan") else { speakResponse("Le plugin scan est désactivé."); return true }
            guard scan.active else { speakResponse("Dis « Commence un scan »."); return true }
            guard scan.pages.count < 20 || scan.pendingReplace else { speakResponse("Limite atteinte. Termine le scan."); return true }
            speakResponse("Je cadre la page. Reste stable.")
            guard let image = await detailedFrame() else { speakResponse("Aucune vue. Cadre le document et recommence."); return true }
            let facts = await EdithQuality.facts(image)
            if !facts.quality.usable {
                speakResponse(facts.quality.advice + " Une seule reprise : recadre puis redis « Ajoute une page ».")
                return true
            }
            let text = facts.text
            guard !text.isEmpty else { speakResponse("Page illisible. Cadre-la à plat."); return true }
            if scan.pendingReplace, !scan.pages.isEmpty {
                let index = scan.pages.indices.contains(scan.cursor) ? scan.cursor : scan.pages.count - 1
                scan.pages[index] = text
                if scan.images.indices.contains(index) { scan.images[index] = facts.jpeg }
                scan.pendingReplace = false
                speakResponse("Page \(index + 1) remplacée. " + String(text.prefix(220)))
                return true
            }
            if scan.pages.contains(text) {
                speakResponse("Doublon détecté. Page non ajoutée. Dis « Remplace la dernière page » si tu veux écraser.")
                return true
            }
            scan.pages.append(text)
            scan.images.append(facts.jpeg)
            scan.cursor = scan.pages.count - 1
            speakResponse("Page \(scan.pages.count) ajoutée. Première ligne. " + String(text.prefix(75)))
            return true
        }
        return false
    }

    private func handleAssist(_ key: String, original: String) async -> Bool {
        let needsView = ["lis l ecran", "lis cet ecran", "lis mon ecran", "lis le texte a l ecran",
                         "quelle est cette couleur", "detecte la couleur", "dis moi la couleur",
                         "y a t il de la lumiere", "detecte la lumiere", "quel est le niveau de lumiere",
                         "traduis cette etiquette", "traduis ce texte", "traduis l etiquette",
                         "que vois tu a gauche", "que vois tu a droite", "que vois tu en haut", "que vois tu en bas", "que vois tu au centre",
                         "liste les equipements", "inventaire de l installation", "quels ports sont visibles"]
        let search = (key.hasPrefix("ou est ") || key.hasPrefix("ou se trouve "))
            && !key.hasPrefix("ou est mon ") && !key.hasPrefix("ou est ma ") && !key.hasPrefix("ou est mes ")
        guard needsView.contains(key) || search else { return false }
        if key.contains("couleur") || key.contains("lumiere") {
            guard EdithPlugins.shared.enabled("local.color") else { speakResponse("Le plugin couleur et lumière est désactivé."); return true }
        }
        if key.contains("traduis") {
            guard EdithPlugins.shared.enabled("local.translate") else { speakResponse("Le plugin traduction est désactivé."); return true }
        }
        if search {
            guard EdithPlugins.shared.enabled("local.find") else { speakResponse("Le plugin recherche d’objet est désactivé."); return true }
        }
        guard glassesManager.isRegistered else { speakResponse("Connecte les lunettes."); return true }
        guard let image = await detailedFrame() else { speakResponse("Aucune vue récente."); return true }
        if key.hasPrefix("lis ") {
            let text = await EdithField.screenText(image)
            speakResponse(text.isEmpty ? "Aucun texte d’écran lisible." : String(text.prefix(400)))
            return true
        }
        if key.contains("couleur") { speakResponse(EdithField.colorName(image)); return true }
        if key.contains("lumiere") { speakResponse(EdithField.light(image)); return true }
        if key.contains("traduis") { speakResponse(await EdithField.translateLabel(image)); return true }
        if key.contains("que vois tu") { speakResponse(await EdithField.zone(key, data: image)); return true }
        if key.contains("equipement") || key.contains("installation") || key.contains("ports") {
            guard EdithPlugins.shared.enabled("local.field") else { speakResponse("Le plugin terrain est désactivé."); return true }
            let text = await EdithField.screenText(image)
            let inventory = EdithField.inventory(text)
            EdithDesk.shared.lastRead = text
            speakResponse(String(inventory.prefix(420)))
            return true
        }
        if search {
            let query = EdithPhrase.payload(original: original, after: ["où est ", "ou est ", "où se trouve ", "ou se trouve "])
            speakResponse(await EdithField.locate(query, in: image))
            return true
        }
        return false
    }

    func inspectionReport() async {
        let desk = EdithDesk.shared
        guard !desk.busy, !desk.photos.isEmpty else { return }
        if EdithPrivacy.offline || !UserDefaults.standard.bool(forKey: "edith.rapports") {
            var facts: [EdithFacts] = []
            for photo in desk.photos { facts.append(await EdithQuality.facts(photo)) }
            let text = EdithReport.local(objective: "inspection", facts: facts, includePhotos: true)
            setReport(text, images: desk.photos)
            desk.message = reportFile == nil ? "Rapport local sans PDF." : "Rapport local et PDF disponibles."
            return
        }
        desk.busy = true
        defer { desk.busy = false }
        let views = desk.photos
        do {
            let text = try await OpenAIService.shared.rapportVisuel("Rédige un rapport d’inspection comparatif. Distingue les faits visibles des hypothèses et cite chaque vue. Consigne complémentaire de l’utilisateur : " + reportNotes, images: views)
            setReport(text, images: views)
            reportNotes = ""
            desk.message = reportFile == nil ? "Texte disponible. Échec de création du PDF." : "Rapport et PDF disponibles."
            desk.photos = []
            desk.inspection = false
        } catch { desk.message = "Échec du rapport. Vérifie la connexion ChatGPT. Tes vues sont conservées en mémoire." }
    }
}


extension VoiceAgentViewModel {
    private func observeEdith(_ image: UIImage) {
        guard isSessionActive, glassesManager.isStreaming, !analyzing,
              !glassesManager.pausedByWear, UIApplication.shared.applicationState == .active else { return }
        let id = targetID
        let now = Date()
        guard id != nil || UserDefaults.standard.bool(forKey: "edith.watch"),
              now.timeIntervalSince(lastAnalysis) > {
                  let low = ProcessInfo.processInfo.isLowPowerModeEnabled
                  if id == nil { return low ? 6.0 : 3.0 }
                  return low ? 0.5 : 0.24
              }() else { return }
        lastAnalysis = now
        if id == nil {
            let thumb = Self.grayThumbnail(image)
            if UserDefaults.standard.bool(forKey: "edith.watch.novelties"), let start = watchStartScene, !FrameChange.isNewScene(thumb, start) {
                if !watchReturned, seenScene != nil, let prior = seenScene, FrameChange.isNewScene(prior, start) {
                    watchReturned = true
                    speakResponse("De retour au point de départ. Je ne récite pas la pièce.")
                }
                seenScene = thumb
                return
            }
            if let prior = seenScene, !FrameChange.isNewScene(thumb, prior) { return }
            seenScene = thumb
            watchReturned = false
        }
        guard let data = image.jpegData(compressionQuality: 0.65) else { return }
        analyzing = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.analyzing = false }
            let update: String
            if let id {
                update = await self.tracker.track(data, id: id)
            } else {
                let tags = await EdithDesk.categories(data)
                update = tags.isEmpty ? "" : "Changement de scène · " + tags
            }
            guard self.targetID == id, self.isSessionActive, self.glassesManager.isStreaming,
                  id != nil || UserDefaults.standard.bool(forKey: "edith.watch"),
                  !update.isEmpty, update != self.lastSituation else { return }
            self.lastSituation = update
            EdithDesk.shared.monitoring = update
            if update == "Objet perdu" { self.targetID = nil }
            guard self.agentState == .listening || self.agentState == .liveVideo,
                  now.timeIntervalSince(self.lastAlert) > (id == nil ? 40 : 3) else { return }
            self.lastAlert = now
            if id == nil, UserDefaults.standard.bool(forKey: "edith.watch.novelties") {
                self.speakResponse("Nouveauté : " + update.replacingOccurrences(of: "Changement de scène · ", with: ""))
            } else {
                self.speakResponse(id == nil ? "Changement de scène détecté." : update)
            }
        }
    }
}
