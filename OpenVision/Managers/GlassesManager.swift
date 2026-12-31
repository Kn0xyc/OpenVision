// OpenVision - GlassesManager.swift
// Singleton manager for Meta Ray-Ban glasses via DAT SDK

import Foundation
import SwiftUI
import CoreMedia
import OSLog
import MWDATCore
import MWDATCamera
import MWDATMotion
import MWDATSpeech
import MWDATInputs

/// Manages Meta Ray-Ban glasses registration, connection, and camera streaming
@MainActor
final class GlassesManager: ObservableObject {
    // MARK: - Singleton

    static let shared = GlassesManager()

    // MARK: - Published Properties

    /// Whether the app is registered with Meta AI
    @Published var isRegistered: Bool = false

    /// Currently connected device identifier
    @Published var connectedDevice: DeviceIdentifier?

    /// Number of connected devices
    @Published var connectedDeviceCount: Int = 0

    /// Whether camera streaming is active
    @Published var isStreaming: Bool = false

    /// Last captured video frame
    @Published var lastFrame: UIImage?

    /// When `lastFrame` was received. Lets the live loop tell a fresh frame from a stale one when
    /// the Bluetooth stream throttles under head motion (so it doesn't describe an old view).
    private(set) var lastFrameTime: Date = .distantPast

    /// Last captured photo data
    @Published var lastPhotoData: Data?

    /// Error message for UI display
    @Published var errorMessage: String?

    // MARK: - Private Properties

    private let wearables = Wearables.shared
    // 1.2.0 camera lifecycle: DeviceSession owns the device link, Camera owns the camera
    // hardware, camera.stream carries frames. Stopping the camera cascades to the stream.
    private var deviceSession: DeviceSession?
    private var camera: Camera?

    // Listener tokens (retained to keep subscriptions active)
    private var registrationTask: Task<Void, Never>?
    private var devicesTask: Task<Void, Never>?
    private var stateListenerToken: (any AnyListenerToken)?
    private var videoFrameListenerToken: (any AnyListenerToken)?
    private var photoDataListenerToken: (any AnyListenerToken)?
    private var errorListenerToken: (any AnyListenerToken)?

    // MARK: - Callbacks

    /// Called when a video frame is received
    var onVideoFrame: ((UIImage) -> Void)?

    /// Called with the raw sample buffer for every video frame — used by SessionRecorder to mux
    /// the glasses POV into a movie file without going through UIImage. Independent of `onVideoFrame`.
    var onVideoSampleBuffer: ((CMSampleBuffer) -> Void)?

    /// Called when a photo is captured
    var onPhotoCaptured: ((Data) -> Void)?

    // MARK: - Initialization

    private init() {
        print("[GlassesManager] Initializing")
        setupRegistrationListener()
        if #available(iOS 26.5, *) {
            Task {
                for await update in wearables.wiFiAwarePairingUpdates {
                    switch update {
                    case .awaitingConfirmation(let handle):
                        pairing = handle
                        pairingCode = handle.pairingCode
                    case .finished(let result):
                        pairing = nil
                        pairingCode = ""
                        if case .succeeded = result { wifiStatus = "Jumelage Wi-Fi Aware réussi" }
                        else { wifiStatus = "Connexion Wi-Fi classique" }
                    @unknown default: break
                    }
                }
            }
        }
        setupDevicesListener()
    }

    // MARK: - Registration

    /// Register app with Meta AI
    func register() async throws {
        print("[GlassesManager] Starting registration")

        // Check if already registered
        for await state in wearables.registrationStateStream() {
            if case .registered = state {
                print("[GlassesManager] Already registered")
                isRegistered = true
                return
            }
            break
        }

        // Start registration flow
        try await wearables.startRegistration()
        print("[GlassesManager] Registration initiated, waiting for Meta AI callback")
    }

    /// Unregister app from Meta AI
    func unregister() async {
        print("[GlassesManager] Starting unregistration")

        // Stop streaming first if active
        if isStreaming {
            await stopStreaming()
        }

        do {
            try await wearables.startUnregistration()
            isRegistered = false
            connectedDevice = nil
            connectedDeviceCount = 0
            errorMessage = nil
            print("[GlassesManager] Unregistration successful")
        } catch {
            errorMessage = "Unregister failed: \(error.localizedDescription)"
            print("[GlassesManager] Unregistration error: \(error)")
        }
    }

    @Published var pairingCode = ""
    @Published var wifiStatus = "Wi-Fi Aware selon iOS et signature"
    @Published var audioStatus = "Microphone iPhone ou Bluetooth"
    private var pairing: WiFiAwarePairingHandle?
    @Published var metaCaption = ""
    private var captions: MWDATSpeech.Speech?
    private var captionToken: (any AnyListenerToken)?
    private var captionFailure: (any AnyListenerToken)?
    private var pcmToken: (any AnyListenerToken)?
    private var lastPCM = Date.distantPast
    var pcmReady: Bool { Date().timeIntervalSince(lastPCM) < 1 }
    func answerPairing(_ accepted: Bool) {
        if accepted { pairing?.confirm() } else { pairing?.cancel() }
        pairing = nil
        pairingCode = ""
    }

    @Published var hardware = "Lunettes déconnectées"
    @Published var powerAlert = ""
    @Published var gestureStatus = "En attente de vidéo"
    @Published var pausedByWear = false
    private var deviceListener: (any AnyListenerToken)?
    private var motionTask: Task<Void, Never>?
    private var inputTask: Task<Void, Never>?
    private var motion: Motion?
    private var inputs: Inputs?
    private var sampleID = UUID()
    private var detailData: Data?
    private var detailFailed = false
    private var opening = false
    var gesture: ((String) -> Void)?

    var activateVoice: (() -> Bool)?
    private var invocationStream: VoiceInvocationsStream?
    private var launchToken: (any AnyListenerToken)?
    @Published var invocationState = ""

    func configureVoiceInvocation() {
        invocationStream?.stop()
        invocationStream = nil
        if let old = launchToken { Task { await old.cancel() } }
        launchToken = nil
        invocationState = ""
        guard UserDefaults.standard.bool(forKey: "edith.invoke"), let id = connectedDevice else { return }
        do {
            let stream = try VoiceInvocationsStream(wearables: wearables)
            launchToken = stream.invocationsPublisher.listen { [weak self] event in
                guard let launch = event as? LaunchApp else { return }
                Task { @MainActor in
                    guard let self, launch.deviceIdentifier == self.connectedDevice,
                          UserDefaults.standard.bool(forKey: "edith.invoke"),
                          UIApplication.shared.applicationState == .active,
                          self.activateVoice?() == true else {
                        _ = await launch.responseHandle.sendFailure(actionOutput: nil)
                        return
                    }
                    _ = await launch.responseHandle.sendSuccess(actionOutput: nil)
                }
            }
            try stream.start(deviceIdentifier: id)
            invocationStream = stream
            invocationState = "En attente d’une demande de Meta"
        } catch { invocationState = "Invocation indisponible sur cette configuration" }
    }

    private func observeHardware() {
        configureVoiceInvocation()
        if let old = deviceListener { Task { await old.cancel() } }
        deviceListener = nil
        hardware = "Lunettes déconnectées"
        powerAlert = ""
        guard let id = connectedDevice, let device = wearables.deviceForIdentifier(id) else { return }
        deviceListener = device.addDeviceStateListener { [weak self] state in
            Task { @MainActor in
                guard let self, self.connectedDevice == id else { return }
                let battery = state.batteryLevel.map { "\($0) %" } ?? "Batterie inconnue"
                let worn = state.donState == .donned ? "portées" : state.donState == .doffed ? "retirées" : "port inconnu"
                let hot = state.thermalLevel == .severe || state.thermalLevel == .critical || state.thermalLevel == .emergency || state.thermalLevel == .shutdown
                let folded = state.hingeState == .closed
                self.hardware = [battery, worn, folded ? "repliées" : state.hingeState == .open ? "ouvertes" : "position inconnue"].joined(separator: " · ")
                self.powerAlert = hot ? "Surchauffe des lunettes" : ((state.batteryLevel.map { $0 <= 15 } ?? false) ? "Batterie faible" : "")
                guard let session = self.deviceSession, self.camera != nil, self.detailMode == false else { return }
                if hot || (UserDefaults.standard.bool(forKey: "edith.autoPause") && (folded || state.donState == .doffed)) {
                    if session.state == .started { session.pause(); self.pausedByWear = true }
                } else if self.pausedByWear && !folded && state.donState == .donned && session.state == .paused {
                    session.resume()
                    self.pausedByWear = false
                }
            }
        }
    }

    private func attachControls(_ session: DeviceSession) {
        guard UserDefaults.standard.bool(forKey: "edith.gestures") else { return }
        if let control = try? session.addInputs(configuration: .init(sources: [.captouch, .actionButton], consumeBack: false)) {
            inputs = control
            inputTask = Task { [weak self] in
                var last = Date.distantPast
                for await event in control.events {
                    guard !Task.isCancelled else { break }
                    guard Date().timeIntervalSince(last) > 0.45 else { continue }
                    last = Date()
                    switch event {
                    case .select, .button: self?.gesture?("silence")
                    case .back: self?.gesture?("retour")
                    default: break
                    }
                }
            }
        }
        if let sensor = try? session.addMotion() {
            motion = sensor
            sensor.start()
            motionTask = Task { [weak self] in
                var first: (Float, Date)?
                var cooldown = Date.distantPast
                for await sample in sensor.samples {
                    guard !Task.isCancelled else { break }
                    guard let g = sample.gyroscope, Date() > cooldown, abs(g.x) > 1.2, abs(g.x) > abs(g.y) + abs(g.z) else { continue }
                    if let (prior, time) = first, Date().timeIntervalSince(time) < 0.75, prior * g.x < 0 {
                        self?.gesture?("répéter")
                        cooldown = Date().addingTimeInterval(3)
                        first = nil
                    } else { first = (g.x, Date()) }
                }
            }
        }
        gestureStatus = "Tactile \(inputs == nil ? "indisponible" : "demandé") · Mouvement \(motion == nil ? "indisponible" : "demandé")"
    }

    private var detailMode = false
    func detailPhoto() async -> Data? {
        guard deviceSession == nil, !opening else { return nil }
        let id = UUID()
        sampleID = id
        detailData = nil
        detailFailed = false
        await startStreaming(photoOnly: true)
        guard sampleID == id, let photo = camera?.photo, detailMode else { return nil }
        let dataToken = photo.photoDataPublisher.listen { [weak self] shot in
            Task { @MainActor in if self?.sampleID == id { self?.detailData = shot.imageData } }
        }
        let failure = photo.errorPublisher.listen { [weak self] _ in
            Task { @MainActor in if self?.sampleID == id { self?.detailFailed = true } }
        }
        let ready = photo.statePublisher.listen { [weak self] state in
            guard state == .started else { return }
            Task { @MainActor in
                if self?.sampleID == id { photo.capturePhoto(resolution: .full, quality: .high) }
            }
        }
        photo.start()
        for _ in 0..<200 {
            if detailData != nil || detailFailed || Task.isCancelled || sampleID != id { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        let result = sampleID == id ? detailData : nil
        photo.stop()
        if sampleID == id { await stopStreaming() }
        await dataToken.cancel()
        await failure.cancel()
        await ready.cancel()
        return result
    }

    // MARK: - Streaming

    /// Start camera streaming from glasses
    func startStreaming(photoOnly: Bool = false) async {
        guard !opening, !detailMode else { return }
        opening = true
        defer { opening = false }
        guard isRegistered else {
            errorMessage = "Not registered with Meta AI"
            print("[GlassesManager] Cannot start streaming - not registered")
            return
        }

        guard !isStreaming else {
            print("[GlassesManager] Already streaming")
            return
        }

        // Check for connected device
        guard let deviceId = connectedDevice else {
            errorMessage = "No glasses connected"
            print("[GlassesManager] Cannot start streaming - no device connected")
            return
        }

        print("[GlassesManager] Starting camera stream for device: \(deviceId)")

        // Diagnostic (issue #55 follow-up): the SDK's own verdict on whether it can drive
        // this hardware — surfaces firmware/SDK mismatches that otherwise fail as an opaque
        // "Device unavailable" at session start.
        if let device = wearables.deviceForIdentifier(deviceId) {
            print("[GlassesManager] Device \(device.nameOrId()): type=\(device.deviceType()) link=\(device.linkState) compatibility=\(device.compatibility())")
            if device.compatibility() == .deviceUpdateRequired {
                errorMessage = "Glasses firmware update required — update in the Meta AI app"
            } else if device.compatibility() == .sdkUpdateRequired {
                errorMessage = "Glasses too new for this SDK version"
            }
        } else {
            print("[GlassesManager] deviceForIdentifier returned nil")
        }

        // Request camera permission first (like xmeta does)
        do {
            var status = try await wearables.checkPermissionStatus(.camera)
            print("[GlassesManager] Camera permission status: \(status)")

            if status != .granted {
                print("[GlassesManager] Requesting camera permission...")
                status = try await wearables.requestPermission(.camera)
                print("[GlassesManager] After request, status: \(status)")
            }

            guard status == .granted else {
                errorMessage = "Camera permission denied"
                print("[GlassesManager] Camera permission not granted")
                return
            }
        } catch {
            errorMessage = "Permission error: \(error.localizedDescription)"
            print("[GlassesManager] Permission error: \(error)")
            return
        }

        // SpecificDeviceSelector stays the more reliable choice over AutoDeviceSelector
        let specificSelector = SpecificDeviceSelector(device: deviceId)

        var pcm = false
        let wantsCaptions = UserDefaults.standard.bool(forKey: "edith.captions")
        let wantsAudio = UserDefaults.standard.bool(forKey: "edith.pcm")
        var speechAllowed = false
        if !photoOnly && (wantsAudio || wantsCaptions) {
            do {
                var mic = try await wearables.checkPermissionStatus(.microphone)
                if mic != .granted { mic = try await wearables.requestPermission(.microphone) }
                pcm = wantsAudio && mic == .granted
                speechAllowed = wantsCaptions && mic == .granted
            } catch { pcm = false }
            audioStatus = pcm ? "En attente du flux audio Meta" : "Accès Meta indisponible · microphone iOS"
        }
        let config = StreamConfiguration(
            videoCodec: .raw,
            audioCodec: pcm ? .pcm(sampleRate: .rate44100, numberOfChannels: 1) : nil,
            resolution: .medium,
            frameRate: 30
        )

        do {
            let session = try wearables.createSession(deviceSelector: specificSelector)
            deviceSession = session

            // Order matters (SDK docs): the session must be STARTED before addCamera —
            // attaching the camera to an idle session returns nil (issue #55, Blayzer test).
            // Subscribe to state before start() so the .started transition can't be missed.
            let stateStream = session.stateStream()
            // The session can abort during startup (starting -> stopping -> stopped) with the
            // reason only on its error stream — log it or we debug blind (seen on Gen 1/2).
            let sessionErrorTask = Task {
                for await error in session.errorStream() {
                    print("[GlassesManager] Device session error: \(error) — \(error.description)")
                    await MainActor.run { self.errorMessage = "Session error: \(error.description)" }
                }
            }
            defer { sessionErrorTask.cancel() }
            print("[GlassesManager] Starting device session...")
            try session.start()

            let started = await withTaskGroup(of: Bool.self) { group in
                group.addTask {
                    for await state in stateStream {
                        print("[GlassesManager] Device session state: \(state)")
                        if state == .started { return true }
                        if state == .stopped { return false }
                    }
                    return false
                }
                group.addTask {
                    try? await Task.sleep(nanoseconds: 15_000_000_000)
                    return false
                }
                let first = await group.next() ?? false
                group.cancelAll()
                return first
            }
            guard started else {
                errorMessage = "Device session did not start (timeout)"
                print("[GlassesManager] Device session failed to reach .started")
                dumpSDKLogs(since: 30)
                session.stop()
                deviceSession = nil
                return
            }

            guard let cam = try session.addCamera(config: config) else {
                errorMessage = "Failed to attach camera to device session"
                print("[GlassesManager] addCamera returned nil")
                session.stop()
                deviceSession = nil
                return
            }
            camera = cam
            if photoOnly { detailMode = true; return }
            attachControls(session)
            if speechAllowed, let speech = try? session.addSpeech() {
                captions = speech
                captionToken = speech.transcriptionPublisher.listen { [weak self] result in
                    Task { @MainActor in
                        guard let self, self.captions != nil, UserDefaults.standard.bool(forKey: "edith.captions") else { return }
                        self.metaCaption = result.text
                    }
                }
                captionFailure = speech.errorPublisher.listen { [weak self] _ in
                    Task { @MainActor in self?.metaCaption = "Transcription Meta indisponible" }
                }
                speech.start()
            } else if wantsCaptions { metaCaption = "Transcription Meta indisponible" }

            setupStreamListeners(stream: cam.stream)
            if pcm {
                pcmToken = cam.stream.audioFramePublisher.listen { [weak self] frame in
                    Task { @MainActor in
                        guard let self, self.pcmToken != nil else { return }
                        if !self.pcmReady { self.audioStatus = "Audio Meta reçu" }
                        self.lastPCM = Date()
                        SessionRecorder.shared.appendMeta(frame.pcmBuffer, at: frame.presentationTimeStamp)
                    }
                }
            }
            cam.stream.start()
            isStreaming = true
            print("[GlassesManager] Streaming started successfully")
        } catch {
            errorMessage = "Stream start failed: \(error.localizedDescription)"
            print("[GlassesManager] Stream start error: \(error)")
            cleanupStreamListeners()
            camera = nil
            deviceSession = nil
        }
    }

    /// Stop camera streaming
    func stopStreaming() async {
        guard isStreaming || camera != nil || deviceSession != nil else { return }

        print("[GlassesManager] Stopping camera stream")

        sampleID = UUID()
        detailMode = false
        detailData = nil
        pausedByWear = false
        motionTask?.cancel()
        inputTask?.cancel()
        stopCaptions()
        motion?.stop()
        motion = nil
        inputs = nil
        gestureStatus = "En attente de vidéo"
        camera?.stop()          // cascades to the stream
        deviceSession?.stop()

        cleanupStreamListeners()
        camera = nil
        deviceSession = nil
        isStreaming = false
        lastFrame = nil
        lastFrameTime = .distantPast

        print("[GlassesManager] Streaming stopped")
    }

    /// Capture a photo from the glasses camera
    func capturePhoto() async {
        guard isStreaming, let stream = camera?.stream else {
            errorMessage = "Streaming must be active to capture photos"
            return
        }

        print("[GlassesManager] Capturing photo")

        // Non-throwing since 0.9.0; failures surface as StreamError.photoCaptureFailed
        // on the error publisher, which setupStreamListeners already routes to errorMessage.
        if !stream.capturePhoto(format: .jpeg) {
            errorMessage = "Failed to start photo capture"
            print("[GlassesManager] capturePhoto returned false")
        }
    }

    // MARK: - Private Methods

    private func setupRegistrationListener() {
        registrationTask = Task {
            for await state in wearables.registrationStateStream() {
                await MainActor.run {
                    if case .registered = state {
                        self.isRegistered = true
                        print("[GlassesManager] Registration state: registered")
                    } else {
                        self.isRegistered = false
                        print("[GlassesManager] Registration state: \(state)")
                    }
                }
            }
        }
    }

    private func setupDevicesListener() {
        devicesTask = Task {
            for await devices in wearables.devicesStream() {
                await MainActor.run {
                    self.connectedDeviceCount = devices.count
                    self.connectedDevice = devices.first
                    self.observeHardware()
                    print("[GlassesManager] Devices updated: \(devices.count) connected")
                }
            }
        }
    }

    private func setupStreamListeners(stream: MWDATCamera.Stream) {
        // State listener
        stateListenerToken = stream.statePublisher.listen { [weak self] state in
            Task { @MainActor in
                switch state {
                case .streaming:
                    self?.isStreaming = true
                case .stopped:
                    self?.isStreaming = false
                default:
                    break
                }
            }
        }

        // Video frame listener
        videoFrameListenerToken = stream.videoFramePublisher.listen { [weak self] frame in
            Task { @MainActor in
                // Hand the raw sample buffer to the recorder (if any). SessionRecorder immediately
                // hops it onto its own writer queue, so this stays cheap even at 30fps.
                self?.onVideoSampleBuffer?(frame.sampleBuffer)
                if let image = frame.makeUIImage() {
                    self?.lastFrame = image
                    self?.lastFrameTime = Date()
                    self?.onVideoFrame?(image)
                }
            }
        }

        // Photo data listener
        photoDataListenerToken = stream.photoDataPublisher.listen { [weak self] photoData in
            Task { @MainActor in
                let data = photoData.data
                self?.lastPhotoData = data
                self?.onPhotoCaptured?(data)
                print("[GlassesManager] Photo captured: \(data.count) bytes")
            }
        }

        // Error listener
        errorListenerToken = stream.errorPublisher.listen { [weak self] error in
            Task { @MainActor in
                // The raw video codec pauses by design when the app leaves the foreground
                // (screen lock, app switch) and the SDK reports that as a scary-sounding
                // error ("Critical error, the stream should end" — issue #55). Only alert
                // for errors that happen while the user is actually looking at the app.
                if UIApplication.shared.applicationState == .active {
                    self?.errorMessage = error.localizedDescription
                }
                print("[GlassesManager] Stream error: \(error)")
            }
        }
    }

    /// TEMP DIAGNOSTIC (issue #55 follow-up): the DAT SDK logs its teardown reasons via OSLog,
    /// which `devicectl --console` can't see. The app CAN read its own process's entries, so on
    /// session failure dump every non-Apple subsystem line from the last `seconds` to stdout.
    private func dumpSDKLogs(since seconds: TimeInterval) {
        do {
            let store = try OSLogStore(scope: .currentProcessIdentifier)
            let position = store.position(date: Date().addingTimeInterval(-seconds))
            let entries = try store.getEntries(at: position)
            print("[GlassesManager] ===== SDK log dump (last \(Int(seconds))s) =====")
            for entry in entries {
                guard let log = entry as? OSLogEntryLog else { continue }
                let sub = log.subsystem
                guard !sub.isEmpty, !sub.hasPrefix("com.apple") else { continue }
                print("[SDKLOG] \(sub)/\(log.category) [\(log.level.rawValue)] \(log.composedMessage)")
            }
            print("[GlassesManager] ===== end SDK log dump =====")
        } catch {
            print("[GlassesManager] OSLogStore dump failed: \(error)")
        }
    }

    func stopCaptions() {
        captions?.stop()
        captions = nil
        metaCaption = ""
        for token in [captionToken, captionFailure].compactMap({ $0 }) { Task { await token.cancel() } }
        captionToken = nil
        captionFailure = nil
    }

    private func cleanupStreamListeners() {
        if let old = pcmToken { Task { await old.cancel() } }
        pcmToken = nil
        lastPCM = .distantPast
        audioStatus = "Microphone iPhone ou Bluetooth"
        stateListenerToken = nil
        videoFrameListenerToken = nil
        photoDataListenerToken = nil
        errorListenerToken = nil
    }
}
