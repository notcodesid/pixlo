# Pixlo

Native iPhone camera that shows you where to point the phone: **frame → follow the live guide → shoot**.

## Run the iOS app

1. Open `iOS/CoachCamera.xcodeproj` in Xcode 16 or newer.
2. Select the **CoachCamera** scheme. The project signs automatically as `com.notcodesid.pixlo` with team `6RD2R9K5BC`, the App ID registered for Pixlo; to build under another team, change both in **Signing & Capabilities**. Pixlo needs no capabilities, only the privacy descriptions in `Info.plist`.
3. Run on an iPhone running iOS 17+. The simulator has no camera, so it shows a drawn sample photo in the viewfinder and captures that instead, without asking for camera access. It can't run Vision's subject detection either, so it draws the guide around the sample's known subject, and it has no motion sensors for the level line.
4. Allow camera access. Tap the shutter to save to Photos; photo-library add permission is requested at save time.

While you frame, the app outlines the standout object nearest the middle of the screen, which is usually what you're pointing at, and marks where it should sit with four corners, centered and sized to fill most of the frame. One icon above the shutter shows the next move: an arrow to point the phone toward the subject, then arrows out or in to move closer or step back, then a turn to straighten the phone. The shutter ring fills as the shot gets closer. Once it's lined up, the corners and the ring turn green, a check appears, and the phone ticks. A level line from the motion sensors shows tilt. Detection runs on the phone with Apple's Vision framework, about ten times a second, so live video never leaves the phone. Without AI framing, the app makes no network requests.

With **AI framing** on (the sparkles button, yellow while on and shown only when a framing server is configured), the app sends a small snapshot of what the screen shows to the backend every few seconds while the shot isn't lined up. A vision model picks the subject and where it should sit, the subject's name appears above its outline, and in between answers the phone follows that subject live and moves the corners to the model's target. The first time you turn it on, the app asks for consent. If the server can't be reached, the sparkles turn red and the on-device guide keeps working.

Zoom buttons above the shutter switch between .5, 1×, 2, and 5 like the system camera: .5 is the ultra wide, and 2 and 5 use a telephoto lens where the phone has one, otherwise digital zoom (on an iPhone 15, 5 is digital). The button right of the shutter flips to the front camera for selfies; its preview and saved photos are mirrored, like the system camera's default. Changing zoom or camera starts the guide, and AI framing, over. The camera works in portrait with automatic focus/exposure. The preview fills the screen, which cuts off the sides of the sensor's 3:4 frame, and saved photos are cropped to exactly what it showed. They come out in the screen's shape, at about 60% of the sensor's width.

## Run the Swift backend

AI framing uses this server's `POST /v1/frame`. Nothing else in the app calls it; the coaching tips client (`CoachingService`) is unused.

The server uses Vapor 4 and Swift 6+. From the `coach-camera/` project directory:

```sh
cd Backend
swift run CoachServer serve --hostname 127.0.0.1 --port 8080
```

Health check:

```sh
curl http://localhost:8080/health
```

Point the app at the server with `COACH_API_BASE_URL`. In the scheme (**Edit Scheme → Run → Arguments → Environment Variables**) it applies when Xcode launches the app. As a build setting it's baked into Info.plist, so it also applies when the app opens from the home screen:

```sh
xcodebuild -project iOS/CoachCamera.xcodeproj -scheme CoachCamera \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' COACH_API_BASE_URL=http://localhost:8080 build
```

`http://localhost:8080` works in the simulator. On a physical phone, localhost is the phone itself. On the same network, including the phone's own Personal Hotspot with the Mac joined to it, run the server on the Mac's local address and point the app at the Mac's `.local` name; the first request asks for local network access:

```sh
cd Backend
swift run CoachServer serve --hostname "$(ifconfig en0 | awk '/inet6 fe80/ && /secured/ {print $2; exit}')" --port 8080
```

Build with `COACH_API_BASE_URL=http://<mac-name>.local:8080`, where `<mac-name>` is `scutil --get LocalHostName`. That address is the Mac's link-local one, reachable only from devices on the same link, and it changes when the Mac reconnects, so restart the server after reconnecting. The Mac's firewall may ask to allow `CoachServer`. Anyone on that network can use the server, which has no authentication. For testers elsewhere, use an HTTPS address. The bundled transport exceptions allow plain HTTP only for `localhost` and `.local` hosts; do not disable App Transport Security globally.

By default the backend returns labeled mock output: fixed tips and a fixed framing plan. Set `COACH_PROVIDER` to use a vision model.

### Vision providers

Keys stay on the server. Do not put them in the iOS app or commit them.

Cheap paid — DeepSeek Flash (`deepseek-flash`; this is the current name for V4 Flash vision):

```sh
export COACH_PROVIDER=deepseek
export DEEPSEEK_API_KEY=your_key
cd Backend
swift run CoachServer serve --hostname 127.0.0.1 --port 8080
```

Free tier — Gemini 3.5 Flash-Lite (Google may use free-tier data to improve its products, and free traffic is shed first when busy):

```sh
export COACH_PROVIDER=gemini
export GEMINI_API_KEY=your_key
cd Backend
swift run CoachServer serve --hostname 127.0.0.1 --port 8080
```

Optional overrides: `DEEPSEEK_MODEL` (default `deepseek-flash`), `GEMINI_MODEL` (default `gemini-3.5-flash-lite`, which answered framing requests in about 2 seconds where `gemini-3.1-flash-lite` took 12 to 20). `GET /health` reports `provider` as `mock`, `deepseek`, or `gemini`. Snapshots are sent to the selected vendor and are not stored by this server.

## Layout

```text
iOS/CoachCamera/
  App/                 SwiftUI entry point
  Camera/              Serial capture service, preview, simulator stand-in, Photos saving, image preparation
  Coaching/            Backend URL configuration, and the unused coaching tips client
  Features/            Camera screen, guide overlay, hand-drawn shapes, and observable feature state
  Framing/             Subject tracking, level sensing, guide geometry, and the AI framing client
  Resources/           App icon, usage descriptions, and app configuration
Backend/
  Sources/CoachServer/ Vapor entry point, routes, provider seam
  Tests/               HTTP contract and validation checks
docs/                  Architecture and API contract
```

## Checks

Run these from the `coach-camera/` project directory:

```sh
xcodebuild -project iOS/CoachCamera.xcodeproj -scheme CoachCamera \
  -sdk iphonesimulator -destination 'generic/platform=iOS Simulator' \
  -derivedDataPath /tmp/coach-camera-build CODE_SIGNING_ALLOWED=NO build

swift test --package-path Backend
```

In the simulator, verify the guide drawn around the sample photo's subject, Photos saving, and denied-save retry/discard. With a framing server, also verify the AI framing consent, the model's subject name and target, and the fall back to the on-device guide when the server is stopped. On a real phone, also verify the guide following a real subject, the zoom buttons switching lenses, the selfie camera's mirrored preview and saved photo, the hint icons and the filling shutter ring, the level line, the green lined-up state and its haptic tick, camera permission denial/recovery, and background/foreground camera restart.

Before deploying the backend publicly, add authentication/abuse controls and a documented image-retention policy for the external vendors. The scaffold binds to loopback and provides no public deployment configuration. No accounts, database, or server-side video analysis are included.
