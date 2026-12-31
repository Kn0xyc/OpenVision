// OpenVision - VoiceAgentView.swift
// Beautiful main voice conversation UI with glassmorphism design.
//
// MVVM: this view only renders state and forwards interactions — every piece of orchestration
// (session lifecycle, command routing, live video, TTS streaming) lives in VoiceAgentViewModel.

import SwiftUI
import AVFoundation
import Combine

struct VoiceAgentView: View {
    @Environment(\.scenePhase) private var phase

    // MARK: - Environment

    @EnvironmentObject var settingsManager: SettingsManager
    @EnvironmentObject var glassesManager: GlassesManager

    // MARK: - ViewModel

    @StateObject private var viewModel = VoiceAgentViewModel()

    // MARK: - Observed services
    // Only the services whose @Published state the body reacts to directly. They are the same
    // singletons the ViewModel drives — observed here purely so onChange fires.

    @StateObject private var voiceCommandService = VoiceCommandService.shared
    @StateObject private var ttsService = TTSService.shared
    @StateObject private var kokoroTTS = KokoroTTSService.shared
    @StateObject private var grokTTS = CloudTTSService.grok
    @ObservedObject private var edithTTS = CloudTTSService.edith
    @StateObject private var openAITTS = CloudTTSService.openAI
    @StateObject private var documentFocus = DocumentFocus.shared
    @StateObject private var meetingNotes = MeetingNotesController.shared

    // MARK: - Body

    var body: some View {
        ZStack {
            // Beautiful animated background
            AnimatedBackground()

            // Particle effects
            ParticleEffect(particleCount: 8)
                .opacity(0.12)
                .accessibilityHidden(true)

            // Main content — the orb stays vertically centered and STABLE. The transcript is a
            // separate overlay (below) so it can never push the orb around.
            VStack(spacing: 0) {
                topBar
                    .padding(.top, 8)
                EdithShortcuts(model: viewModel)
                // Document-focus pill: visible whenever a document is "open" so the mode is never
                // silently steering answers. Tap to release focus.
                if let doc = documentFocus.activeDocument {
                    HStack(spacing: 6) {
                        Image(systemName: "book.fill").font(.caption2)
                        Text(doc.title).font(.caption.bold()).lineLimit(1)
                        Image(systemName: "xmark.circle.fill").font(.caption2).opacity(0.7)
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.indigo.opacity(0.8)))
                    .padding(.top, 8)
                    .onTapGesture { documentFocus.deactivate() }
                    .transition(.opacity)
                }
                if meetingNotes.isActive {
                    meetingBanner
                        .padding(.top, 8)
                        .transition(.opacity)
                } else if meetingNotes.summarizingID != nil {
                    HStack(spacing: 6) {
                        ProgressView().tint(.white).scaleEffect(0.7)
                        Text("Rédaction des notes de réunion…").font(.caption.bold())
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(Color.black.opacity(0.55)))
                    .padding(.top, 8)
                    .transition(.opacity)
                }
                Spacer()
                centerContent
                Spacer()
            }

            // Transcript floats over the bottom; growing text stays inside its own card and doesn't
            // move the orb.
            if settingsManager.settings.showTranscripts
                && (!viewModel.userTranscript.isEmpty || !viewModel.aiTranscript.isEmpty || viewModel.agentState == .thinking) {
                VStack {
                    Spacer()
                    transcriptArea
                        .padding(.bottom, 28)
                }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Error overlay
            if let error = viewModel.errorMessage {
                errorOverlay(error)
            }
        }
        // Animate the state text and the transcript's appear/disappear only — NOT every streamed
        // token (the old .spring on userTranscript/aiTranscript sprang the whole view and jostled
        // the orb on every word).
        .animation(.easeInOut(duration: 0.3), value: viewModel.agentState)
        .animation(.easeInOut(duration: 0.35), value: viewModel.userTranscript.isEmpty)
        .animation(.easeInOut(duration: 0.35), value: viewModel.aiTranscript.isEmpty)
        .overlay(alignment: .bottom) {
            if !glassesManager.metaCaption.isEmpty || !viewModel.captionOriginal.isEmpty {
                VStack(spacing: 4) {
                    if !glassesManager.metaCaption.isEmpty {
                        Text(verbatim: glassesManager.metaCaption)
                    }
                    if !viewModel.captionOriginal.isEmpty {
                        Text(verbatim: viewModel.captionOriginal).foregroundStyle(.white.opacity(0.8))
                        Text(verbatim: viewModel.captionTranslated)
                    }
                }
                .font(.callout.weight(.medium)).lineLimit(4).multilineTextAlignment(.center)
                .foregroundStyle(.white).padding(10).background(.black.opacity(0.8), in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal).padding(.bottom, 92).allowsHitTesting(false)
            }
        }
        .sheet(isPresented: $viewModel.showDesk) { EdithPanel(model: viewModel) }
        .onChange(of: viewModel.showDesk) { _, open in
            if open { viewModel.afficherRapport = false }
        }
        .task {
            while !Task.isCancelled {
                if UIApplication.shared.applicationState == .active {
                    viewModel.anticipateEvent()
                    await EdithDesk.shared.refresh()
                }
                do { try await Task.sleep(for: .seconds(6)) } catch { break }
            }
        }
        .onChange(of: viewModel.afficherRapport) { _, open in
            if open { viewModel.showDesk = false }
        }
        .sheet(isPresented: $viewModel.afficherRapport) {
            NavigationStack {
                ScrollView {
                    if let file = viewModel.reportFile {
                        ShareLink(item: file) { Label("Partager le PDF illustré", systemImage: "doc.richtext") }.padding()
                    }
                    Text(verbatim: viewModel.rapportEdith)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled).padding()
                }
                .navigationTitle("Rapport d’Édith")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Fermer") { viewModel.afficherRapport = false }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        ShareLink(item: viewModel.rapportEdith)
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    Button("Copier et ouvrir ChatGPT") {
                        UIPasteboard.general.string = viewModel.rapportEdith
                        if let url = URL(string: "https://chatgpt.com/") {
                            UIApplication.shared.open(url, options: [:], completionHandler: nil)
                        }
                    }.buttonStyle(.borderedProminent).padding()
                }
            }
        }
        .onChange(of: glassesManager.powerAlert) { _, alert in viewModel.announceHardware(alert) }
        .task(id: phase) {
            guard phase == .active else { return }
            await EdithRelay.shared.refresh(force: true)
        }
        .onChange(of: phase) { _, value in viewModel.sceneChanged(value) }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)
            .receive(on: RunLoop.main)) { notification in
                viewModel.audioInterrupted(notification)
            }
        .onAppear { viewModel.onAppear() }
        .onDisappear { viewModel.onDisappear() }
        .task {
            await viewModel.requestSpeechAuthorization()
        }
        // Observe TTS state changes
        .onChange(of: ttsService.isSpeaking) { _, isSpeaking in
            viewModel.ttsSpeakingChanged(isSpeaking)
        }
        .onChange(of: kokoroTTS.isSpeaking) { _, speaking in
            viewModel.neuralSpeakingChanged(speaking)
        }
        .onChange(of: grokTTS.isSpeaking) { _, speaking in
            viewModel.neuralSpeakingChanged(speaking)
        }
        .onChange(of: edithTTS.isSpeaking) { _, speaking in
            viewModel.neuralSpeakingChanged(speaking)
        }
        .onChange(of: openAITTS.isSpeaking) { _, speaking in
            viewModel.neuralSpeakingChanged(speaking)
        }
        // Control thinking sound based on agent state
        .onChange(of: viewModel.agentState) { _, newState in
            viewModel.agentStateChanged(newState)
        }
        // Observe VoiceCommandService state changes
        .onChange(of: voiceCommandService.state) { _, newState in
            viewModel.voiceStateChanged(newState)
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack {
            // AI Backend status (or Live Video indicator)
            if viewModel.isLiveVideoMode {
                HStack(spacing: 6) {
                    Circle()
                        .fill(.red)
                        .frame(width: 10, height: 10)
                        .overlay(
                            Circle()
                                .stroke(.red.opacity(0.5), lineWidth: 2)
                                .scaleEffect(1.5)
                        )

                    Text("DIRECT")
                        .font(.caption.bold())
                        .foregroundColor(.white)

                    Image(systemName: "video.fill")
                        .font(.caption)
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(.red.opacity(0.8))
                )
            } else {
                StatusPill(
                    status: settingsManager.settings.backendDisplayName,
                    color: viewModel.agentState == .idle ? .gray : .green,
                    isConnected: viewModel.agentState != .idle && viewModel.agentState != .connecting
                )
            }

            Spacer()

            Button { viewModel.openDesk(.home) } label: {
                Image(systemName: "square.grid.2x2.fill").foregroundStyle(.green).padding(6)
            }.accessibilityLabel("Espace Édith")
            Button("Silence") { viewModel.silenceSpeech() }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .accessibilityLabel("Silence")
            if !viewModel.rapportEdith.isEmpty {
                Button { viewModel.afficherRapport = true } label: {
                    Image(systemName: "doc.text.magnifyingglass").foregroundStyle(.white)
                }.accessibilityLabel("Dernier rapport")
            }
            // Transient "Saved to Photos" / failure status after a recording finishes.
            if let status = viewModel.recordingStatus {
                Text(status)
                    .font(.caption.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(.black.opacity(0.55)))
                    .transition(.opacity)
            }

            // Meeting notes: transcribe on the phone, summarise at the end.
            Button {
                viewModel.toggleMeetingNotes()
            } label: {
                Image(systemName: meetingNotes.isActive ? "stop.circle.fill" : "note.text")
                    .font(.title2)
                    .foregroundColor(meetingNotes.isActive ? .orange : .white)
                    .padding(.horizontal, 4)
            }
            .accessibilityLabel(meetingNotes.isActive ? "Terminer la prise de notes" : "Prendre des notes")

            // POV recording toggle (glasses video + as-heard audio → Photos).
            if glassesManager.isRegistered {
                Button {
                    viewModel.toggleRecording()
                } label: {
                    Image(systemName: viewModel.isRecording ? "stop.circle.fill" : "record.circle")
                        .font(.title2)
                        .foregroundColor(viewModel.isRecording ? .red : .white)
                        .padding(.horizontal, 4)
                }
                .accessibilityLabel(viewModel.isRecording ? "Arrêter l’enregistrement" : "Filmer depuis les lunettes")
            }

            // Glasses status
            HStack(spacing: 8) {
                Image(systemName: "eyeglasses")
                    .foregroundColor(glassesManager.isRegistered ? .green : .gray)

                if glassesManager.isStreaming {
                    Circle()
                        .fill(.red)
                        .frame(width: 8, height: 8)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(.ultraThinMaterial)
                    .overlay(
                        Capsule()
                            .stroke(Color.white.opacity(0.1), lineWidth: 1)
                    )
            )
        }
        .padding(.horizontal)
    }

    // MARK: - Meeting banner

    /// Elapsed time, the words being transcribed now, and a Stop button.
    private var meetingBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Circle().fill(.orange).frame(width: 8, height: 8)
                Text("Prise de notes").font(.caption.bold())
                if let started = meetingNotes.startedAt {
                    TimelineView(.periodic(from: started, by: 1)) { context in
                        Text(MeetingNotesLogic.clock(context.date.timeIntervalSince(started)))
                            .font(.caption.monospacedDigit())
                            .opacity(0.8)
                    }
                }
                Spacer()
                Button("Arrêter") { viewModel.toggleMeetingNotes() }
                    .font(.caption.bold())
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.orange))
            }
            Text(meetingNotes.statusLine
                 ?? (meetingNotes.liveLine.isEmpty
                     ? "Écoute en cours… Dis \(MeetingNotesLogic.stopHint(localeID: settingsManager.settings.meetingLanguage)) pour terminer."
                     : meetingNotes.liveLine))
                .font(.caption)
                .lineLimit(2)
                .truncationMode(.head)
                .opacity(0.85)
        }
        .foregroundColor(.white)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).fill(.ultraThinMaterial))
        .padding(.horizontal)
        .accessibilityElement(children: .contain)
    }

    // MARK: - Center Content

    /// Map the agent state to the orb's visual mode.
    private var orbMode: SwirlOrb.Mode {
        switch viewModel.agentState {
        case .listening: return .listening
        case .speaking: return .speaking
        case .thinking, .toolRunning, .connecting: return .thinking
        case .idle, .liveVideo: return .idle
        }
    }

    private var centerContent: some View {
        VStack(spacing: 28) {
            // Heading / status prompt
            Group {
                if viewModel.agentState == .liveVideo {
                    VStack(spacing: 6) {
                        Text(settingsManager.settings.backendDisplayName)
                            .font(.headline)
                            .foregroundColor(Theme.heading)
                        Text("Dis « arrête la vidéo » pour quitter")
                            .font(.caption)
                            .foregroundColor(Theme.textSecondary)
                    }
                } else if viewModel.agentState == .idle && settingsManager.settings.wakeWordEnabled {
                    VStack(spacing: 8) {
                        Text("Que vois-tu ?")
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .foregroundColor(Theme.heading)
                        if viewModel.isVoiceReady {
                            Text("Dis « \(settingsManager.settings.wakeWord) » ou touche la sphère")
                                .font(.subheadline)
                                .foregroundColor(Theme.textSecondary)
                        } else {
                            HStack(spacing: 8) {
                                ProgressView().tint(Theme.accent).scaleEffect(0.8)
                                Text("Initialisation de la voix…")
                                    .font(.subheadline)
                                    .foregroundColor(Theme.textSecondary)
                            }
                        }
                    }
                }
            }
            .transition(.opacity)

            // The assistant identity: swirling emerald orb (tap to start/stop a session)
            SwirlOrb(mode: orbMode, size: 250)
                .onTapGesture { viewModel.toggleSession() }

            // Status text
            Text(viewModel.liveStatusText)
                .font(.title3)
                .fontWeight(.medium)
                .foregroundColor(Theme.textPrimary)

            if EdithLife.shared.albumActive {
                Text(EdithLife.shared.albumPaused ? "Album en pause" : "Album en cours, capteur visuel actif, non publié")
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)
            }
            if !EdithLife.shared.pendingAlbum.isEmpty {
                Text("Album en aperçu : \(EdithLife.shared.pendingAlbum.count) photo(s), non publié")
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)
            }
            if viewModel.micHalted || viewModel.agentState == .idle {
                Text("Touchez l’orbe pour reprendre quand le micro ne peut pas entendre.")
                    .font(.caption)
                    .foregroundColor(Theme.textSecondary)
            }

            // Tool status
            if let tool = viewModel.currentToolName, viewModel.agentState == .toolRunning {
                ToolStatusView(toolName: tool, isRunning: true)
                    .transition(.scale.combined(with: .opacity))
            }
        }
    }

    // MARK: - Transcript Area

    // Bubbles float directly over the background (no outer card box — the old GlassCard wrapper
    // was a mostly-empty gray slab).
    private var transcriptArea: some View {
        TranscriptView(
            userText: viewModel.userTranscript,
            aiText: viewModel.aiTranscript,
            isAIStreaming: viewModel.agentState == .speaking
        )
        .padding(.horizontal, 20)
    }

    // MARK: - Error Overlay

    private func errorOverlay(_ message: String) -> some View {
        VStack {
            Spacer()

            HStack {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundColor(.orange)

                Text(message)
                    .font(.subheadline)
                    .foregroundColor(.white)

                Spacer()

                Button {
                    viewModel.errorMessage = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundColor(.white.opacity(0.6))
                }
            }
            .padding()
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(Color.red.opacity(0.8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .stroke(Color.white.opacity(0.2), lineWidth: 1)
                    )
            )
            .padding(.horizontal)
            .padding(.bottom, 150)
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

#Preview {
    VoiceAgentView()
        .environmentObject(SettingsManager.shared)
        .environmentObject(GlassesManager.shared)
        .preferredColorScheme(.dark)
}
