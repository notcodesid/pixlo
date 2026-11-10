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
    // How the phone is held, in quarter turns clockwise from upright. The guide works in the frame as
    // the photo will be seen, and the screen, which stays upright, turns it back to draw it.
    private(set) var turns = 0
    // That frame's width over its height: the camera's 3:4 held upright, 4:3 on its side.
    private var aspect: CGFloat { turns % 2 == 0 ? 0.75 : 4.0 / 3 }
    // The composition the guide aims for, remembered between launches. Changing it picks a new target.
    var composition = Composition(rawValue: UserDefaults.standard.string(forKey: "composition") ?? "") ?? .auto {
        didSet {
            UserDefaults.standard.set(composition.rawValue, forKey: "composition")
            (area, aim) = (nil, nil)
            // Moves the target right away instead of waiting for the next look at the frame.
            if let sighting { show(sighting) } else { updateLines() }
        }
    }
    // The composition's lines for the viewfinder, turned toward where the subject is aimed.
    private(set) var lines: CompositionLines?
    private(set) var guide: FramingGuide?
    // While there's a subject: the one next move, and how close the shot is to lined up, from 0 to 1.
    private(set) var hint: FramingHint?
    private(set) var closeness = 0.0
    // How far the phone is rolled from upright, and from its nearest upright or sideways hold. Level
    // is judged by the second, so a phone turned for a wide shot can be level too.
    private(set) var tilt: Double?
    private(set) var lean: Double?
    private(set) var isLevel = false
    // Lined up once the subject is on target and, whenever the phone can tell, it's held level.
    private(set) var isAligned = false
    var message: String?
    var error: String?
    // Whether the error is a permission the person can grant in Settings.
    private(set) var errorIsPermission = false
    var pendingPhoto: Data?
    private let photos = PhotoService()
    private let level = LevelMonitor()
    private var isCentered = false
    private var isSized = false
    private var missedFrames = 0
    // Where the composition puts the subject, and whether the subject counts as tall, like a standing person.
    private var area: CGRect?
    // The last look at the frame, and its subject as shown, smoothed.
    private var sighting: Sighting?
    private var subject: Subject?
    // Where the scene's own line or point is aimed, when there's no subject.
    private var aim: CGPoint?
    private var isTall = false
    private var isCutOff = false

    func start() async {
        do {
            try await camera.start()
            guard !Task.isCancelled else { camera.stop(); return }
            lens = await camera.lens()
            ready = true
            error = nil
            level.start { [weak self] tilt in self?.updateLevel(tilt) }
        } catch is CancellationError { }
        catch { report(error) }
    }

    private func report(_ error: Error) {
        self.error = error.localizedDescription
        errorIsPermission = (error as? CameraService.CameraError) == .permission || (error as? PhotoService.PhotoError) == .permission
    }

    func stop() {
        ready = false
        camera.stop()
        level.stop()
        clearGuide()
    }

    // Follows the camera's looks at the frame while the screen is shown, smoothing out jitter.
    func trackSubjects() async {
        clearGuide()
        for await sighting in camera.subjects() {
            guard !Task.isCancelled else { break }
            show(sighting)
        }
    }

    func zoom(to level: Double) async {
        guard ready, level != lens.zoom else { return }
        lens.zoom = level
        lens = await camera.zoom(to: level)
        // A new zoom shows a different picture, so the guide starts over.
        clearGuide()
    }

    // Focuses and exposes where the viewfinder was tapped, given as a share of it.
    func focus(at point: CGPoint) {
        guard ready else { return }
        camera.focus(at: point)
    }

    // Switches between the back and front cameras. The shutter waits until the new camera is in place.
    func flip() async {
        guard ready, lens.canFlip, !isSwitching else { return }
        isSwitching = true
        defer { isSwitching = false }
        do { lens = try await camera.flip() } catch { report(error) }
        clearGuide()
    }

    // A subject is placed by the composition. Without one, the scene's own lines are: where leading
    // lines meet, the horizon, or the line a symmetrical scene mirrors about. Leading lines that run
    // on past an object are the picture, so their meeting point is placed and not the object; when
    // they run to the object, or there's a person, the subject is what's placed.
    private func show(_ seen: Sighting) {
        sighting = seen
        if seen.turns != turns {
            // Turning the phone on its side changes the frame, so the guide starts over in the new one.
            restart()
            turns = seen.turns
        }
        var isPassedBy = false
        if let subject = seen.subject, subject.people == 0, let meetingPoint = seen.scene.meetingPoint {
            isPassedBy = !subject.box.contains(meetingPoint)
        }
        if let subject = seen.subject, !isPassedBy {
            show(subject, in: seen.scene)
        } else if !show(seen.scene) {
            missed()
        }
    }

    // A change in what's being placed starts the guide over, so one thing isn't eased into another.
    private func begin(_ kind: FramingGuide.Kind) {
        missedFrames = 0
        if let guide, guide.kind != kind { restart() }
    }

    private func restart() {
        (guide, subject, area, aim) = (nil, nil, nil, nil)
        (isTall, isCutOff, isCentered, isSized) = (false, false, false, false)
    }

    private func show(_ seen: Subject, in scene: SceneLayout) {
        begin(.subject)
        let box = subject.map { $0.box.interpolated(to: seen.box, by: 0.4) } ?? seen.box
        let face = seen.face.map { face in subject?.face.map { $0.interpolated(to: face, by: 0.4) } ?? face }
        subject = Subject(box: box, face: face, facing: seen.facing, people: seen.people)
        // A person is never shrunk onto a crossing point like a small object.
        isTall = face != nil || FramingGuide.latch(isTall, Double(box.width * aspect / max(box.height, 0.01)), on: 0.6, off: 0.75)
        if seen.people == 0, !isTall, let horizon = scene.horizon {
            // A small object in front of a horizon is a point of interest in a landscape, like an island
            // or a boat. The horizon goes on the nearest of the composition's lines and the object across
            // onto one, at the size it is: nobody can walk up to an island. If that would push the object
            // out of the frame, it's placed on its own below, as anything else is.
            let across = Composition.nearest(composition.stops(aspect: aspect, withMiddle: composition == .auto), to: box.midX, keeping: aim?.x)
            let line = Composition.nearest(composition.stops(aspect: aspect, withMiddle: false), to: horizon, keeping: aim?.y)
            let moved = box.offsetBy(dx: across - box.midX, dy: line - horizon)
            if moved.minX >= 0.02, moved.minY >= 0.02, moved.maxX <= 0.98, moved.maxY <= 0.98 {
                aim = CGPoint(x: across, y: line)
                area = moved
                updateLines()
                place(FramingGuide(subject: box, suggested: moved))
                return
            }
        }
        aim = nil
        let chosen = composition.area(for: box, isTall: isTall, aspect: aspect, facing: seen.facing,
                                      belongsInMiddle: seen.people > 1 || scene.axis != nil, keeping: area)
        area = chosen
        updateLines()
        let eyeLine = composition.eyeLine(aspect: aspect)
        // Running off the bottom means within 3% of it, held until there's 7% to spare.
        isCutOff = face != nil && FramingGuide.latch(isCutOff, Double(1 - box.maxY), on: 0.03, off: 0.07)
        if let face, isCutOff {
            // The figure runs off the bottom of the frame, so how much of the person shows is the
            // photographer's choice, not something to correct. Only the face is placed: across on the
            // composition's line, with the eyes, a little above its middle, on the eye line.
            let spot = CGRect(x: chosen.midX - face.width / 2, y: eyeLine - face.height * 0.42, width: face.width, height: face.height)
            place(FramingGuide(subject: face, suggested: spot))
        } else {
            place(FramingGuide(subject: box, suggested: chosen, face: face, eyeLine: eyeLine))
        }
    }

    // False when the scene has nothing to place.
    private func show(_ scene: SceneLayout) -> Bool {
        let x = scene.meetingPoint?.x ?? scene.axis, y = scene.meetingPoint?.y ?? scene.horizon
        guard x != nil || y != nil else { return false }
        let kind: FramingGuide.Kind = x == nil ? .horizon : y == nil ? .axis : .point
        begin(kind)
        // A band across the frame for the horizon, an upright one for an axis, and a square for a point.
        let size = CGSize(width: kind == .horizon ? 1 : kind == .axis ? 0.02 : 0.14,
                          height: kind == .axis ? 1 : kind == .horizon ? 0.02 : 0.14 * aspect)
        let seen = CGRect(x: (x ?? 0.5) - size.width / 2, y: (y ?? 0.5) - size.height / 2, width: size.width, height: size.height)
        let box = guide.map { $0.subject.interpolated(to: seen, by: 0.4) } ?? seen
        // Across, a symmetrical scene belongs in the middle in Auto, and a meeting point may sit there
        // too. Down, the horizon never splits the frame in half unless Center is chosen.
        let across = composition == .auto && scene.axis != nil ? [0.5] : composition.stops(aspect: aspect, withMiddle: composition == .auto)
        let next = CGPoint(x: x == nil ? 0.5 : Composition.nearest(across, to: box.midX, keeping: aim?.x),
                           y: y == nil ? 0.5 : Composition.nearest(composition.stops(aspect: aspect, withMiddle: false), to: box.midY, keeping: aim?.y))
        aim = next
        let chosen = CGRect(x: next.x - size.width / 2, y: next.y - size.height / 2, width: size.width, height: size.height)
        area = chosen
        updateLines()
        place(FramingGuide(subject: box, suggested: chosen, kind: kind))
        return true
    }

    private func place(_ next: FramingGuide) {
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
        lean = tilt.map { $0 - ($0 / (.pi / 2)).rounded() * (.pi / 2) }
        isLevel = lean.map { FramingGuide.latch(isLevel, abs($0), on: FramingGuide.levelTolerance, off: FramingGuide.levelTolerance * 2) } ?? false
        // The camera tells the horizon from other edges by the phone's tilt.
        camera.level(tilt)
        updateAlignment()
    }

    private func clearGuide() {
        guide = nil
        sighting = nil
        subject = nil
        (area, aim) = (nil, nil)
        (isTall, isCutOff) = (false, false)
        updateLines()
        isCentered = false
        isSized = false
        missedFrames = 0
        updateAlignment()
    }

    private func updateLines() {
        let next = composition.lines(for: area, aspect: aspect)
        if next != lines { lines = next }
    }

    private func updateAlignment() {
        let next = guide.map { FramingHint(guide: $0, isCentered: isCentered, isSized: isSized, tilt: lean,
                                           isLevel: isLevel, aspect: aspect) }
        if next != hint { hint = next }
        let aligned = next == .linedUp
        if aligned != isAligned { isAligned = aligned }
        // Kept short of full until lined up, so a full ring always means ready.
        let value = aligned ? 1 : min(0.9, guide?.closeness(tilt: lean) ?? 0)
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
        } catch { report(error) }
    }

    func retrySave() async {
        guard activity == .idle, pendingPhoto != nil else { return }
        activity = .saving
        defer { activity = .idle }
        do { try await savePendingPhoto() }
        catch { report(error) }
    }

    private func savePendingPhoto() async throws {
        guard let data = pendingPhoto else { return }
        try await photos.save(data)
        pendingPhoto = nil
        message = "Saved to Photos"
    }
}
