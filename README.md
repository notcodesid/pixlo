<p align="center">
  <img src="iOS/CoachCamera/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="96" alt="Pixlo app icon">
</p>

<h1 align="center">Pixlo</h1>

<p align="center">
  The iPhone camera that helps you frame the shot.<br>
  <a href="https://pixlo-mocha.vercel.app">Website</a> ·
  <a href="https://testflight.apple.com/join/utVYrzza">Join the TestFlight beta</a> ·
  <a href="docs/architecture.md">How it works</a>
</p>

<p align="center">
  <a href="https://github.com/notcodesid/pixlo/actions/workflows/build.yml"><img src="https://github.com/notcodesid/pixlo/actions/workflows/build.yml/badge.svg" alt="Build status"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue.svg" alt="MIT license"></a>
</p>

Pixlo finds your subject, shows where it looks best in the photo, and turns green when the shot is lined up. You don't need to know any photography rules. Everything runs on the phone: there is no account and no server.

<p align="center">
  <img src="docs/images/guide.jpg" width="200" alt="The camera shows an orange box around a woman in a canoe, white corner marks where she should sit, and an arrow pointing left">
  <img src="docs/images/lined-up.jpg" width="200" alt="The same shot lined up: the corner marks and the shutter ring are green, with a check mark">
  <img src="docs/images/compositions.jpg" width="200" alt="The row of compositions under the viewfinder, with Middle chosen">
  <img src="docs/images/gallery.jpg" width="200" alt="Pixlo's gallery showing a saved photo and a strip of thumbnails">
</p>

## What it does

- **Finds the subject.** A person, a group, or the thing that stands out, using Apple's Vision framework on live camera frames.
- **Shows where it should go.** The subject is boxed in orange and its target is drawn in white. One hint at a time says what to do next: point the phone, step closer or back, or straighten up.
- **Tells you when it's right.** The marks and the shutter ring turn green, with a small tap you can feel.
- **Reads the scene too.** It looks for a horizon, lines that lead into the photo, symmetry, reflections, circles and openings like doors and windows.
- **Takes full-quality photos.** Up to 48 megapixels on iPhones that have a 48 megapixel camera, saved to Photos exactly as the camera delivered them.
- **Keeps a gallery.** Each photo is kept with the composition it was taken with.

### Compositions

There are 15, each with a plain name. The usual name for the rule is in brackets.

| About your subject | About the scene |
| --- | --- |
| **Auto**: Pixlo picks for you | **Lines** (leading lines): lines lead into the photo |
| **Side** (rule of thirds): put it to one side | **Frame** (frame within a frame): shoot through a door or window |
| **Off-center** (golden ratio): a bit off the middle | **Mirror** (symmetry): both sides match |
| **Curve** (golden spiral): your eye curls into it | **Water** (reflection): show it and its reflection |
| **Corner** (golden triangles): lines run corner to corner | **Sky** (horizon): keep the horizon high or low |
| **Middle** (centered): right in the middle | **Circle** (circular): put the round shape in the middle |
| **Close** (fill the frame): get close so it fills the photo | |
| **Space** (negative space): keep it small, with lots of empty space | |
| **Facing** (lead room): leave space in front of them | |

## Build and run

You need a Mac with Xcode 26, which is the version Pixlo is built with. Older versions haven't been tried. The app runs on iOS 17 or later.

1. Clone the repo and open the project:

   ```sh
   git clone https://github.com/notcodesid/pixlo.git
   cd pixlo
   open iOS/CoachCamera.xcodeproj
   ```

2. Choose the **CoachCamera** scheme and an iPhone simulator, then press Run. Xcode downloads the one package the app uses (RevenueCat) the first time.

3. To run on your own iPhone, open the target's **Signing & Capabilities** tab, choose your team, and change the bundle identifier to one of your own.

To build from the command line:

```sh
xcodebuild build -project iOS/CoachCamera.xcodeproj -scheme CoachCamera \
  -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' ARCHS=arm64 CODE_SIGNING_ALLOWED=NO
```

Good to know:

- **The simulator has no camera.** `SimulatorCamera` draws a sample scene with a figure in it, so you can try the guide without a phone. Scene compositions such as Lines and Water need a real camera.
- **Purchases are simulated in Debug builds.** They use RevenueCat's Test Store, so nothing is ever charged. Release builds use Pixlo's own RevenueCat key. If you ship your own app from this code, replace both keys in [`Subscriptions.swift`](iOS/CoachCamera/Subscriptions/Subscriptions.swift) with your own.
- **The names differ.** The Xcode target, scheme and Swift module are called `CoachCamera`. The built app is called Pixlo.

## Project layout

```
iOS/CoachCamera/
  App/            App entry point
  Camera/         Camera session, preview, photo capture, simulator stand-in
  Features/       Camera screen, its model, the intro
  Framing/        Subject tracking, scene reading, the guide, the level
  Gallery/        Pixlo's own gallery and photo zoom
  Settings/       Settings sheet and legal links
  Subscriptions/  Pixlo Pro, the free photo limit, the paywall
  Resources/      Assets, fonts, Info.plist, privacy manifest
docs/
  architecture.md How each part works, and how the detection was checked
```

[`docs/architecture.md`](docs/architecture.md) explains the design in detail, including what hasn't been tested on a real phone yet.

## Contributing

Bug reports, ideas and pull requests are welcome. Please read [CONTRIBUTING.md](CONTRIBUTING.md) first, and follow the [Code of Conduct](CODE_OF_CONDUCT.md). To report a security problem, see [SECURITY.md](SECURITY.md).

## Privacy

Pixlo studies camera frames on the phone and doesn't upload them. It has no account and no server. The full policy is at [pixlo-mocha.vercel.app/privacy](https://pixlo-mocha.vercel.app/privacy).

## License

The code is released under the [MIT License](LICENSE). A few things in this repo are not covered by it:

- **The Pixlo name, logo and app icon.** You're welcome to build on the code, but please give your app its own name and icon.
- **The sample photos** in `Assets.xcassets` (`Welcome`, `Paywall` and `Intro`) come from [Unsplash](https://unsplash.com) and stay under the [Unsplash License](https://unsplash.com/license).
- **The Caveat font** is under the SIL Open Font License. See [`Caveat-OFL.txt`](iOS/CoachCamera/Resources/Fonts/Caveat-OFL.txt).
