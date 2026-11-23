import CoreVideo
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
    // The name of the rule the guide is following, shown on the viewfinder so the move it asks for
    // makes sense: "Rule of thirds", "Vanishing point", "Frame within a frame".
    private(set) var style: String?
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
    // The camera isn't allowed, which the viewfinder says, with the way to Settings.
    private(set) var isCameraDenied = false
    // Something else has the camera for now, like a call.
    private(set) var isInterrupted = false
    var pendingPhoto: Data?
    private let photos = PhotoService()
    private let level = LevelMonitor()
    private var isCentered = false
    private var isSized = false
    private var missedFrames = 0
    // Where the composition puts the subject, and whether the subject counts as tall, like a standing person.
    private var area: CGRect?
    // The last look at the frame, and the smoothed bounds shown for its subject.
    private var sighting: Sighting?
    private var smoothedSubject: (box: CGRect, face: CGRect?)?
    // Where the scene's own line or point is aimed, when there's no subject.
    private var aim: CGPoint?
    private var isTall = false
    private var isCutOff = false
    // How many looks at the frame there have been, to tell a new one from the last.
    @ObservationIgnored private var looks = 0

    func start() async {
        do {
            // If something still has the camera, it says so again once the camera is started.
            isInterrupted = false
            try await camera.start()
            guard !Task.isCancelled else { camera.stop(); return }
            lens = await camera.lens()
            ready = true
            error = nil
            isCameraDenied = false
            watchLevel()
        } catch is CancellationError { }
        catch { report(error) }
    }

    // Starts following the phone's tilt, unless it already is.
    func watchLevel() {
        level.start { [weak self] tilt in self?.updateLevel(tilt) }
    }

    private func report(_ error: Error) {
        if (error as? CameraService.CameraError) == .permission {
            isCameraDenied = true
            return
        }
        self.error = error.localizedDescription
        errorIsPermission = (error as? PhotoService.PhotoError) == .permission
    }

    func stop() {
        ready = false
        camera.stop()
        level.stop()
        clearGuide()
    }

    func trackInterruptions() async {
        for await isInterrupted in camera.interruptions() {
            guard !Task.isCancelled else { break }
            self.isInterrupted = isInterrupted
        }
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

    // A subject is placed by the composition. Without one, something of the scene's own is: where
    // leading lines meet, a ring, an opening that frames the view, the horizon, or the line a
    // symmetrical scene mirrors about. Two things take over from an object that isn't a person.
    // Leading lines that run on past it are the picture, so their meeting point is placed; when they
    // run to the object, the object is. And a ring around the object is placed, which frames it.
    private func show(_ seen: Sighting) {
        sighting = seen
        looks += 1
        if seen.turns != turns {
            // Turning the phone on its side changes the frame, so the guide starts over in the new one.
            restart()
            turns = seen.turns
        }
        var sceneLeads = false
        if let subject = seen.subject, subject.people == 0 {
            if let meetingPoint = seen.scene.meetingPoint {
                sceneLeads = !subject.box.contains(meetingPoint)
            } else if let ring = seen.scene.ring {
                sceneLeads = square(around: ring).contains(CGPoint(x: subject.box.midX, y: subject.box.midY))
            }
        }
        if let subject = seen.subject, !sceneLeads {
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

    // The square around a ring, whose radius is a share of the frame's width.
    private func square(around ring: SceneLayout.Ring) -> CGRect {
        CGRect(x: ring.center.x - ring.radius, y: ring.center.y - ring.radius * aspect, width: ring.radius * 2, height: ring.radius * 2 * aspect)
    }

    private func name(_ rule: String?) {
        if rule != style { style = rule }
    }

    private func restart() {
        (guide, smoothedSubject, area, aim) = (nil, nil, nil, nil)
        (isTall, isCutOff, isCentered, isSized) = (false, false, false, false)
    }

    private func show(_ seen: Subject, in scene: SceneLayout) {
        begin(.subject)
        let box = smoothedSubject.map { $0.box.interpolated(to: seen.box, by: 0.4) } ?? seen.box
        let face = seen.face.map { face in smoothedSubject?.face.map { $0.interpolated(to: face, by: 0.4) } ?? face }
        smoothedSubject = (box, face)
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
                name(composition.ruleName)
                place(FramingGuide(subject: box, suggested: moved))
                return
            }
        }
        aim = nil
        let chosen = composition.area(for: box, isTall: isTall, aspect: aspect, facing: seen.facing,
                                      belongsInMiddle: seen.people > 1 || scene.axis != nil, keeping: area)
        area = chosen
        updateLines()
        // In the middle, the rule is symmetry when the scene mirrors and plain centering otherwise.
        // Off-center, someone turned to one side is there for the room in front of them.
        name(chosen == Composition.centered ? (scene.axis != nil ? "Symmetry" : "Centered") : seen.facing != nil ? "Lead room" : composition.ruleName)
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

    // False when the scene has nothing to place. What's placed, in order: where leading lines meet, a
    // ring, an opening, then the scene's lines.
    private func show(_ scene: SceneLayout) -> Bool {
        let onLines = composition.stops(aspect: aspect, withMiddle: false), middle: [CGFloat] = [0.5]
        let kind: FramingGuide.Kind, seen: CGRect, across: [CGFloat], down: [CGFloat], rule: String
        if let point = scene.meetingPoint {
            (kind, rule) = (.point, "Vanishing point")
            seen = CGRect(x: point.x - 0.07, y: point.y - 0.07 * aspect, width: 0.14, height: 0.14 * aspect)
            // A meeting point may sit in the middle in Auto, and belongs there in a symmetrical scene.
            across = composition != .auto ? onLines : scene.axis != nil ? middle : onLines + middle
            down = onLines
        } else if let ring = scene.ring {
            // A ring or an opening surrounds the picture, so Auto puts it in the middle.
            (kind, rule, seen) = (.ring, "Circular", square(around: ring))
            across = composition == .auto ? middle : onLines
            down = across
        } else if let opening = scene.opening {
            (kind, rule, seen) = (.opening, "Frame within a frame", opening)
            across = composition == .auto ? middle : onLines
            down = across
        } else {
            let x = scene.axis, y = scene.mirrorLine ?? scene.horizon
            guard x != nil || y != nil else { return false }
            kind = x == nil ? .horizon : y == nil ? .axis : .point
            rule = scene.mirrorLine != nil ? "Reflection" : x != nil ? "Symmetry" : "Horizon"
            // A band across the frame for a level line, an upright one for an axis, a square for both.
            let size = CGSize(width: kind == .horizon ? 1 : kind == .axis ? 0.02 : 0.14,
                              height: kind == .axis ? 1 : kind == .horizon ? 0.02 : 0.14 * aspect)
            seen = CGRect(x: (x ?? 0.5) - size.width / 2, y: (y ?? 0.5) - size.height / 2, width: size.width, height: size.height)
            // A symmetrical scene belongs in the middle in Auto, and so does a reflection's waterline.
            // The horizon never splits the frame in half unless Center is chosen.
            across = composition == .auto ? middle : onLines
            down = composition == .auto && scene.mirrorLine != nil ? middle : onLines
        }
        begin(kind)
        let box = guide.map { $0.subject.interpolated(to: seen, by: 0.4) } ?? seen
        let next = CGPoint(x: kind == .horizon ? 0.5 : Composition.nearest(across, to: box.midX, keeping: aim?.x),
                           y: kind == .axis ? 0.5 : Composition.nearest(down, to: box.midY, keeping: aim?.y))
        aim = next
        let chosen = CGRect(x: next.x - box.width / 2, y: next.y - box.height / 2, width: box.width, height: box.height)
        area = chosen
        updateLines()
        name(rule)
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
        name(nil)
        sighting = nil
        smoothedSubject = nil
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

// "Take my photo" frames the shot through ARKit's camera, which is how it knows where the phone is,
// and ARKit's camera can't run beside this one. So this camera rests while the shot is framed and the
// phone handed over, with the level and the guide still going on the frames ARKit's camera hands
// across, and comes on only for the photo, which is then as good as any other the app takes.
extension CameraModel {
    func rest() async {
        ready = false
        await camera.rest()
        clearGuide()
        watchLevel()
    }

    #if !targetEnvironment(simulator)
    // A frame from ARKit's camera, on its side as the sensor holds it, for the guide to follow.
    func study(sideways frame: CVPixelBuffer) { camera.study(sideways: frame) }
    #endif

    // Takes the photo with nobody watching the screen. The camera comes on at 1×, the view the shot was
    // framed in, and settles. Then up to three photos are taken, each once a look at the frame shows no
    // closed eyes, until one has everyone's eyes open. That one is handed back, or else the best of
    // the three, unsaved. onRetake is called before each further photo.
    func bestPhoto(onRetake: () -> Void) async throws -> Data {
        lens = try await camera.startWide()
        await camera.settle()
        var best: (photo: Data, eyes: EyeCheck.Reading?)?
        for attempt in 1...3 {
            if attempt > 1 { onRetake() }
            await waitOutBlink()
            let photo: Data
            do { photo = try await camera.capture() } catch {
                // A retake that fails still leaves the photo already taken.
                if let best { return best.photo }
                throw error
            }
            let eyes = await Task.detached { EyeCheck.read(photo) }.value
            if let eyes, let last = best?.eyes, !eyes.isBetter(than: last) { continue }
            best = (photo, eyes)
            // Nobody whose eyes can be read counts as nobody blinking.
            if (eyes?.blinking ?? 0) == 0 { break }
        }
        guard let best else { throw CameraService.CameraError.captureFailed }
        return best.photo
    }

    // Waits for a new look at the frame that doesn't show closed eyes. A blink gets a second to pass.
    // The first look gets two to arrive: it also says the camera is running, which ARKit letting go of
    // the lens can hold up for a moment. Eyes too small to read count as open, since the finished
    // photo is checked at full size anyway.
    private func waitOutBlink() async {
        let before = looks, start = Date()
        var firstLook: Date?
        while !Task.isCancelled {
            let now = Date()
            if looks > before {
                if (sighting?.subject?.eyes ?? 1) >= EyeCheck.closed { return }
                firstLook = firstLook ?? now
            }
            if now.timeIntervalSince(firstLook ?? start) >= (firstLook == nil ? 2 : 1) { return }
            try? await Task.sleep(for: .milliseconds(30))
        }
    }
}
