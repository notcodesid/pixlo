import Observation
import Foundation

@MainActor @Observable
final class CameraModel {
    enum Activity { case idle, saving }
    #if targetEnvironment(simulator)
    let camera = SimulatorCamera()
    #else
    let camera = CameraService()
    #endif
    var activity: Activity = .idle
    var ready = false
    // The camera's zoom levels and which camera is in use, for the zoom and flip buttons.
    private(set) var lens = CameraLens()
    private(set) var isSwitching = false
    // The share of the 3:4 frame's width the preview shows, centered. Set by the screen, which shows all of it.
    var visibleWidth: CGFloat = 1
    private(set) var guide: FramingGuide?
    // While there's a subject: the one next move, and how close the shot is to lined up, from 0 to 1.
    private(set) var hint: FramingHint?
    private(set) var closeness = 0.0
    private(set) var tilt: Double?
    private(set) var isLevel = false
    // Lined up once the subject is on target and, whenever the phone can tell, it's held level.
    private(set) var isAligned = false
    // The vision model's latest choice while AI framing is on. Its subject is followed on device.
    private(set) var plan: FramingPlan?
    private(set) var isPlanning = false
    private(set) var planFailed = false
    var message: String?
    var error: String?
    var pendingPhoto: Data?
    private let photos = PhotoService()
    private let level = LevelMonitor()
    private var isCentered = false
    private var isSized = false
    private var missedFrames = 0
    private var lastPlanRequest = Date.distantPast
    // Counts zooms and camera switches, so a plan for the picture before one is dropped.
    private var picture = 0

    func start() async {
        do {
            try await camera.start()
            guard !Task.isCancelled else { camera.stop(); return }
            lens = await camera.lens()
            ready = true
            error = nil
            level.start { [weak self] tilt in self?.updateLevel(tilt) }
        } catch is CancellationError { }
        catch { self.error = error.localizedDescription }
    }

    func stop() {
        ready = false
        camera.stop()
        level.stop()
        clearGuide()
    }

    // Follows the camera's subject reports while the screen is shown, smoothing out jitter.
    // Reports are normalized to the visible part, so a new visible width starts the guide over.
    func trackSubjects() async {
        clearGuide()
        for await sighting in camera.subjects(visibleWidth: visibleWidth) {
            // A replaced stream can still deliver one report in the old width's coordinates.
            guard !Task.isCancelled else { break }
            switch sighting {
            case .followed(let box):
                show(box)
            case .salient(let box):
                // On-device guesses only drive the guide while there's no model plan to follow.
                guard plan == nil else { continue }
                if let box { show(box) } else { missed() }
            case .lost:
                plan = nil
                lastPlanRequest = .distantPast
                missed()
            }
        }
    }

    // While AI framing is on, asks the vision model what to frame every few seconds until the shot is
    // lined up, and follows its subject on device in between. Ending the loop returns to on-device guesses.
    func planFrames(with service: FramingService) async {
        defer { endPlan() }
        while !Task.isCancelled {
            let interval: TimeInterval = plan == nil ? 3 : 5
            if ready, !isAligned, Date().timeIntervalSince(lastPlanRequest) >= interval, let jpeg = await camera.snapshot() {
                let asked = picture
                lastPlanRequest = Date()
                isPlanning = true
                do {
                    let next = try await service.plan(jpeg: jpeg)
                    try Task.checkCancellation()
                    planFailed = false
                    if asked == picture { apply(next) }
                } catch is CancellationError {
                    return
                } catch {
                    planFailed = !Task.isCancelled
                }
                isPlanning = false
            }
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    func zoom(to level: Double) async {
        guard ready, level != lens.zoom else { return }
        lens.zoom = level
        lens = await camera.zoom(to: level)
        restartFraming()
    }

    // Switches between the back and front cameras. The shutter waits until the new camera is in place.
    func flip() async {
        guard ready, lens.canFlip, !isSwitching else { return }
        isSwitching = true
        defer { isSwitching = false }
        do { lens = try await camera.flip() } catch { self.error = error.localizedDescription }
        restartFraming()
    }

    // A new zoom or camera shows a different picture, so the guide and the model's plan start over.
    private func restartFraming() {
        picture += 1
        endPlan()
        lastPlanRequest = .distantPast
        clearGuide()
    }

    private func apply(_ next: FramingPlan) {
        guard let box = next.subjectBox?.rect, next.target != nil else { endPlan(); return }
        plan = next
        camera.follow(box)
    }

    private func endPlan() {
        isPlanning = false
        guard plan != nil else { return }
        plan = nil
        camera.follow(nil)
    }

    private func show(_ subject: CGRect) {
        missedFrames = 0
        let next = FramingGuide(subject: guide.map { $0.subject.interpolated(to: subject, by: 0.4) } ?? subject,
                                suggested: plan?.target?.rect)
        isCentered = FramingGuide.latch(isCentered, next.offsetError, on: 1, off: 1.6)
        isSized = FramingGuide.latch(isSized, next.sizeError, on: 1, off: 1.6)
        guide = next
        updateAlignment()
    }

    private func missed() {
        missedFrames += 1
        if missedFrames > 4 { clearGuide() }
    }

    private func updateLevel(_ tilt: Double?) {
        self.tilt = tilt
        isLevel = tilt.map { FramingGuide.latch(isLevel, abs($0), on: FramingGuide.levelTolerance, off: FramingGuide.levelTolerance * 2) } ?? false
        updateAlignment()
    }

    private func clearGuide() {
        guide = nil
        isCentered = false
        isSized = false
        missedFrames = 0
        updateAlignment()
    }

    private func updateAlignment() {
        // The visible part of the portrait 3:4 frame is 3 × visibleWidth wide and 4 tall.
        let next = guide.map { FramingHint(guide: $0, isCentered: isCentered, isSized: isSized, tilt: tilt,
                                           isLevel: isLevel, aspect: 0.75 * visibleWidth) }
        if next != hint { hint = next }
        let aligned = next == .linedUp
        if aligned != isAligned { isAligned = aligned }
        // Kept short of full until lined up, so a full ring always means ready.
        let value = aligned ? 1 : min(0.9, guide?.closeness(tilt: tilt) ?? 0)
        if value != closeness { closeness = value }
    }

    func takePhoto() async {
        guard ready, activity == .idle else { return }
        activity = .saving
        message = nil
        defer { activity = .idle }
        do {
            // Saved exactly as the camera delivered it: no crop and no second compression.
            pendingPhoto = try await camera.capture()
            try await savePendingPhoto()
        } catch { self.error = error.localizedDescription }
    }

    func retrySave() async {
        guard activity == .idle, pendingPhoto != nil else { return }
        activity = .saving
        defer { activity = .idle }
        do { try await savePendingPhoto() }
        catch { self.error = error.localizedDescription }
    }

    private func savePendingPhoto() async throws {
        guard let data = pendingPhoto else { return }
        try await photos.save(data)
        pendingPhoto = nil
        message = "Saved to Photos"
    }
}
