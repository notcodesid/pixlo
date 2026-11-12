# Architecture

## Capture and state

`CameraService` owns an AVFoundation session, one camera input at a time, and photo output. The back camera is the virtual device spanning its lenses (triple, dual wide, or dual camera, else the wide lens), so zooming switches lenses the way the system camera does. Its zoom factor 1 is the widest lens; when that's the ultra wide, the first switch-over factor is what the system camera labels 1×, and the zoom buttons offer .5, 1, 2, and 5 wherever the device's available zoom range reaches. Flipping swaps in the front wide camera, which has no zoom buttons. A new input gets new connections, so the frame output is rotated upright again and, for the front camera, mirrored to match its mirrored preview; photos are mirrored the same way at capture. `CameraModel` treats a zoom or flip as a new picture and clears the guide. A dedicated serial queue handles session configuration/start/stop/capture and delegate continuation state. SwiftUI uses the preview layer only for display. The preview shows the camera's whole 3:4 frame under the top buttons, like the system camera, so the framing guide covers exactly what is saved. Photos match the system camera's defaults: HEIF where the phone can encode it, quality prioritized over speed, at the size the light allows. In good light that's the largest the camera offers (48 megapixels on phones with a 48 MP sensor). Indoors it's up to 24, and in dim light 12, where the sensor's pixels are combined in fours to catch more light, as the system camera does. The phone doesn't step down by itself when 48 MP is asked for, so `CameraService` reads the light from the exposure the camera has settled on; its two thresholds are estimates that haven't been tuned on a phone. Tapping the viewfinder focuses and exposes on that point and shows a yellow square there; once the scene changes, the camera goes back to focusing on its own. An `AVCaptureVideoDataOutput` on the same session delivers upright preview frames to `SubjectTracker` on its own queue; if that output can't be added, photos still work without the guide.

`CameraModel` owns UI state on the main actor. Camera startup follows scene activity. Camera operations are unavailable until startup succeeds. Only one save runs at a time. Backgrounding stops the camera and the level sensor and clears the guide.

A shutter capture saves the photo data exactly as the camera delivered it, with no crop or second compression, so its HDR gain map and metadata are kept. If saving fails, one pending photo stays in memory with retry/discard actions; leaving the app process loses that unsaved photo.

## Framing guide

### What the camera looks for

`SubjectTracker` studies at most ten frames a second, dropping late ones, and reports each look as a `Sighting`: a subject, if there is one, the scene around it, and how the phone is held. Looks reach `CameraModel` through an `AsyncStream`.

The hold is the quarter turn the phone's tilt is nearest (upright, top to the right, upside down, top to the left), changed only once the tilt is within 30° of another. Everything in a look is given in the frame as the photo will be seen in that hold, normalized with a top-left origin: 3:4 upright, 4:3 on its side. Camera frames are always upright on screen, so Vision is told which way up the photo is (`.right` for a quarter turn clockwise), and the scene grid is turned to match.

The subject comes from three Vision requests: objectness-based saliency, face landmarks, and human rectangles. With no face, it is the salient object nearest the middle (the largest of those covering the middle, otherwise the closest), since that's usually what the phone is pointed at. With faces, it is the nearest person and anyone about as near (a face at least 60% as tall); smaller faces are people in the background. Each person's box is the detected body around their face, else the salient object around it, else a head-and-shoulders guess from the face, cut to the frame. A group's box and face are the boxes around all of theirs.

A person alone also carries which way they face on screen. That comes from where the nose sits across the face's outline: past 65% of the way toward one side counts as turned that way, held until it's back within 55%. In full profile the outline no longer spans the face, so Vision's own yaw decides.

The scene is read by `SceneAnalyzer` from the frame shrunk to square cells of brightness and color, 72 along the short side and 96 along the long one (`SceneGrid`, scaled with vImage from the camera's bi-planar YCbCr frames):

- **Horizon:** the line where rows change the most, the same way across at least 80% of the width (95% for a faint one), with open sky above: smoother than what's below, and brighter or blue. The line is tested at the phone's lean from its hold, which is how a level line in the world crosses the frame. A table edge or the foot of a wall can pass for one.
- **Meeting point:** where leading lines, like rails or the two sides of a pier, run together. Strong slanted edges vote along their own lines; the busiest spot is refined to the point nearest the lines passing it, and counts only when those lines are at least 30% of the frame's slanted edges, arrive from both sides in two or more directions, and meet in the upper 69% of the frame. Lines along the ground run to the horizon; edges that meet low in the frame, like a laptop's sides seen from above, lead nowhere.
- **Symmetry:** how alike the two sides are about an upright line near the middle, comparing softened edges. A score of 0.55 counts as symmetrical, until it drops below 0.45.
- **Mirror line:** the level line a reflection mirrors about, the waterline. Brightness and color are compared above and below each line between 30% and 70% of the height, on a grid half as fine and with whatever is the same along a whole row or column taken out. It counts at a score of 0.65 with the line between 35% and 65%. Only a clean mirror passes, and so does a subject that's alike top and bottom, like a cup seen from above.
- **Ring:** a circle that shows nearly all the way round, like a wheel or a round window. Strong edges vote for the middles of the circles they could lie on; around the busiest spot, the radius is taken whose edges cover the most of the circle. It counts when they cover 22 of 24 equal slices with 140 cells or more, at a radius of at least 18% of the short side.
- **Opening:** a bright view with a dark surround on at least three sides of the frame, like the view through a window or between trees. It's the largest bright patch, between 8% and 65% of the frame and reaching no more than one of its edges; the panes of a barred window are joined. A bright thing on a dark background passes too.

The scene is read only within 20° of level for the hold, and the mirror line within about 6°. Held flat, as over a table, the horizon, the meeting point and the mirror line are skipped. Each reading has to hold in about the same place for three looks before it's reported, and survives three missed ones.

### Where things go

`CameraModel` smooths successive boxes and turns each look into a `FramingGuide`: where the thing is and where it should sit, by the chosen `Composition`. The guide works in the frame as the photo will be seen. The screen stays upright, so the overlay turns the guide's boxes, the composition's lines, and the hint's arrow back by the hold to draw them. Center puts a subject in the middle, filling up to 72% of the frame's width or 62% of its height. The other compositions put it off-center on two lines each way, a set share of the frame in from its edges: Thirds at one third, Golden at the golden ratio's 38.2%, Spiral at 27.6% (the eye of a golden spiral fitted to the frame), and Diagonal where lines from two corners meet the frame's diagonal at right angles (golden triangles; 36% in a 3:4 frame). A tall subject (narrower than about two thirds of its height on screen, like a standing person) goes on the left or right line at full height, and a compact one on any of the four points where the lines cross, at up to 44% of the width or 33% of the height. Among those places the guide takes the one whose middle is nearest the subject, keeping it until another is clearly nearer, so the next move is the shortest one. Auto chooses the same way between centered and thirds. The top-left button steps through Auto, Thirds, Golden, Spiral, Diagonal, and Center, and the choice is kept in `UserDefaults`. Each composition draws its own lines on the viewfinder, turned toward the place being aimed at: a grid, the diagonal with its two perpendiculars, or the spiral winding into that corner.

People get more rules:

- **Lead room:** someone turned to one side is only placed on the side they face away from, so the space is in front of them, and Auto leaves the middle.
- **Eye line:** in a close portrait, where the face is 30% or more of the subject's height, the target moves to put the eyes on the composition's upper line (the upper third for Center and Auto). That fades out by 15%, so a full-length person is placed by their whole figure.
- **Cropped figures:** when the figure runs off the bottom of the frame, how much of the person shows is the photographer's choice, so only the face is placed, across on the composition's line with the eyes on the eye line, and there's no closer or back hint.
- **Groups:** Auto keeps a group in the middle. A person or a group always counts as tall.

A subject in a scene that's symmetrical is also kept in the middle by Auto.

Two things in the scene change how an object, as opposed to a person, is placed:

- **A horizon behind a small object:** an island or a boat is a point of interest in a landscape. The horizon goes on the nearest of the composition's lines and the object across onto one, at the size it is, with no closer or back hint. If that would push the object out of the frame, the object is placed on its own.
- **Leading lines that run on past it:** when the meeting point lies outside the object's box, the lines are the picture, so the meeting point is placed and not the object. When they run to the object, the object is placed.

With no subject, something of the scene's own is placed, at the size it is. In order:

- **Where leading lines meet:** on the nearest of the composition's lines both ways. Auto allows the middle across.
- **A ring:** in the middle in Auto, which is the circular composition; otherwise on the composition's lines.
- **An opening:** the same, which is a frame within a frame.
- **The scene's lines:** the axis of a symmetrical scene across the frame, in the middle in Auto. A reflection's mirror line down the frame, also in the middle in Auto. The horizon down the frame on the nearest of the composition's lines, never in the middle unless Center is chosen.

A ring also takes over from an object, though not a person, whose middle lies inside it: the ring is what frames the object. An opening never takes over from a subject, since a bright subject on a dark background looks like one.

The viewfinder names the rule the guide is following, at the top: Rule of thirds, Golden ratio, Golden spiral, Golden triangles, Centered, Symmetry, Lead room, Vanishing point, Circular, Frame within a frame, Reflection, or Horizon. In Auto that says which rule was picked.

The guide scores two parts: the offset from the target's center (within 7% of the frame counts as on target) and the size difference (within 30%). Each part counts as right once its score drops below 1 and stays right until it passes 1.6, so the guide doesn't flicker at the edge. After about half a second with nothing to place, the guide clears.

### Level, hints, and marks

`LevelMonitor` reads gravity from Core Motion 30 times a second and reports roll as `atan2(x, −y)`. It reports nothing while the phone is close to flat, where roll isn't meaningful. Level is judged from the nearest upright or sideways hold, so a phone turned for a wide shot can be level too: within 2°, held until 4°. `FramingHint` picks one next move at a time, in a fixed order: point the phone toward the subject (an arrow from the target toward the subject, in the screen's proportions), then move closer or step back, then straighten the phone. The shot is lined up when the subject is on target in position and size and, whenever a level reading exists, the phone is level. The shutter ring fills with the average of how close each part is and stops short of full until the shot is lined up. Lined up turns the target marks and the shutter ring green, shows a check in place of the hint, and plays one haptic tick.

What's being placed is drawn in orange until it's there, and its target in white: an outline and corner marks for a subject, a line across the frame with a tick at each side for the horizon, the same turned upright for an axis, and a small circle with corner marks for a meeting point. The guide overlay, the composition lines, the hint, the shutter ring and the level line each read the model themselves, so their frequent updates redraw only them.

The simulator can't create the inference context for Vision's saliency model, even on the CPU, so `SimulatorCamera` reports the drawn sample figure as a person instead, and no scene.

### How the detection was checked

The scene thresholds were set on 194 varied photos labelled by eye, in 3:4 and again cropped to 4:3, then the Swift code was run on the same photos on a Mac. Upright, the horizon was found in the right place on 26, in the wrong place on 1, and on 6 photos without one, each of which had a subject. The meeting point was found on 4 rail and pier photos in each shape and on no others. Facing was checked on portraits of people turned each way and their mirror images: right on all 22 clear ones, never the wrong way.

The holds were checked by turning each photo the way the screen would show it with the phone held each way up. Both sideways holds read the same horizon on all 194 wide photos, and the tracker found the same faces, facing the same way, as Vision does in the upright photo, on 25 portraits in all four holds.

The mirror line, the ring and the opening were set on 593 more photos, 409 upright and 184 wide, and the Swift code agrees with the reference on them: the same 8 mirror lines, the same rings plus one more real one, and 17 of the 19 openings.

- **Mirror line:** of 17 photos with a reflection, only the 2 cleanest were found. The other 6 found were scenes alike top and bottom, such as a cup from above and a tunnel.
- **Ring:** 10 found, all real circles but one, a head, where the person is placed and not the ring.
- **Opening:** 17 found. About 12 are framed views; the rest are bright things on a dark background, where a subject is normally found and the opening ignored.

None of this has been checked on live camera frames. Which way the motion sensor reports a sideways hold, and so which of the two sideways holds a phone is in, can only be confirmed on a phone.

## Intro

`IntroScreen` is shown once, before the camera, until it has been seen through or skipped (`hasSeenIntro` in user defaults). Five pages, drawn like the app icon in blue on white: what Pixlo is, how the guide works, the compositions, "Take my photo", and the two permissions. The small cameras on the pages are dark like the real screen and use its colors, and they move between their two states unless Reduce Motion is on. The last page asks for the camera and for adding to Photos, so neither prompt interrupts the first shot, least of all one taken by "Take my photo" with nobody at the screen.

## Hand-off ("Take my photo")

The phone's owner frames a shot, walks into it, and hands the phone to someone else, who is guided back to where the shot was framed. It opens from the person button at the top of the camera, as its own screen (`HandoffScreen`).

`HandoffModel` runs an ARKit world-tracking session, which follows where the phone is in the room. ARKit tracks through its own camera, and the main camera can't run beside it. So the main camera rests while this screen is open (`CameraModel.rest`), the shot is framed and found again through ARKit's camera, and the main camera comes on only for the photo.

**Framing.** The composition guide works here as it does in the main camera. ARKit hands over each frame as the sensor holds it, on its side; ten times a second one is turned upright (`SubjectTracker.read(sideways:)`, a plain quarter turn of the brightness and color planes) and studied like one of the main camera's own, so the same `CameraModel` guide, lines, rule label, level and hint show. The composition can be changed from the top bar.

**Finding the shot again.** Setting the shot remembers the camera's position and angle. From then on `HandoffOffset` works out how far the phone is from that place, in the terms of the person holding it: meters right, up and forward, and radians to turn, tilt and roll. ARKit's camera space is fixed to the phone (+x down its long side toward the Home button end, +y toward its right edge, +z out of the screen), so the directions hold however the phone is held. `HandoffMove` picks one thing to say at a time: move the phone sideways or up (within 10 cm counts as there), step forward or back (15 cm), turn or tilt (3°), straighten (3°), then hold still. The screen says it in words, with centimeters rounded to 5, and shows the framed shot faintly over the live view.

**The photo.** Once the phone has been at least half a meter away and comes back to the place and holds for 0.4 seconds, the photo is taken by itself; the shutter button takes one at any time. ARKit pauses and lets go of the lens, and `CameraModel.bestPhoto` starts the main camera on the back lens at 1×, the view ARKit's camera showed, waits for focus and exposure to settle, and captures the way the main camera always does: HEIF, full processing, as large as the light allows. Then ARKit runs again without starting over and finds its place in the room it already knows. The switch takes a second or two, during which the phone has to be held still and nothing tracks it.

**Blinks.** Nobody is watching the screen when the photo is taken, so `EyeCheck` looks for closed eyes. How open an eye is, is the area inside its outline (from Vision's face landmarks) over the square of the outline's length: about 0.2 open, under 0.1 closed, and under 0.12 counts as closed. Before each photo the camera waits up to a second for a look at the frame with no closed eyes. The finished photo is then read at 2400 pixels, and someone counts as blinking only if Core Image's blink detector agrees. If someone is, the photo is taken again, up to three in all, and the one with the fewest people blinking is saved. On 52 portraits the photo check called 19 of 23 closed-eye faces closed, missing faces in profile or behind glasses, and 1 of 29 open-eye faces closed, a person looking down.

While ARKit doesn't know where the phone is, the screen says what to do about it: move around slowly at the start, slow down, or point at something with more detail. The offset maths is checked against poses with known answers, the frame turning pixel for pixel, and the blink check on photos. None of the rest has been tried on a phone: whether tracking survives a real hand-off, when the camera is covered and the phone moves fast; how long the switch between the two cameras takes and whether ARKit picks up cleanly after it; and whether ARKit's view and the photo's match exactly.

## Current limits

The screen stays upright however the phone is held. A photo taken with the phone held sideways is saved the right way up, using `AVCaptureDevice.RotationCoordinator`; that hasn't been confirmed for the front camera, whose photos are also mirrored. No pinch or continuous zoom, flash controls, or manual exposure. When the camera isn't allowed, the viewfinder says so with a button to Settings. When something else takes the camera, like a call, the viewfinder says "Camera paused" and the shutter waits; the session carries on by itself afterwards, and is started again if the system's media services restart. Neither has been tried on a phone. Test preview/capture orientation and field of view on real hardware. Without a face, the guide follows the salient object nearest the middle, which can be the wrong one in a cluttered scene. A horizon behind a person or a tall object isn't placed: tilting the phone moves both together, and only changing the camera's height changes where the horizon crosses a figure. Leading lines are only found when they're strong and straight, as on rails and piers. Simulator builds, which have no camera, use `SimulatorCamera` instead of `CameraService`: it skips the permission request, shows a drawn 3:4 sample photo in place of the preview, returns that photo as JPEG data from each capture, and reports the sample's known subject for the guide. Photos saving works there; real subject and scene detection, the level line, camera permission, session restart, and real capture need an iPhone.
