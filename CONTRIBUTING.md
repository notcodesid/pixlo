# Contributing to Pixlo

Thanks for wanting to help. Bug reports, ideas and pull requests are all welcome.

By taking part, you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Reporting a bug or suggesting an idea

Open an [issue](https://github.com/notcodesid/pixlo/issues/new/choose) and pick the form that fits. For a bug, it helps most to say which iPhone and iOS version you have, what you were pointing the camera at, and what you expected to happen. A screenshot or screen recording is even better.

For a security problem, don't open a public issue. See [SECURITY.md](SECURITY.md).

## Making a change

1. For anything bigger than a small fix, open an issue first so we can agree on the approach before you spend time on it.
2. Fork the repo and create a branch from `master`.
3. Set up the project as described in the [README](README.md#build-and-run).
4. Make your change, and keep the pull request about one thing.
5. Check that the app builds. A build check also runs on every pull request.
6. Open the pull request and fill in the template.

### Testing

There are no automated tests yet, so please try your change by hand and say in the pull request what you tried.

The simulator has no camera. It shows a drawn sample scene, which is enough for layout and for the subject guide, but not for reading real scenes. If your change touches the camera, the subject tracking or the scene reading, please try it on a real iPhone, or say clearly that you couldn't.

### What we look for

- **Follow the code around you.** The app is SwiftUI, with AVFoundation for the camera and Vision for finding the subject. Match the naming and structure of the file you're in.
- **Use plain words on screen.** Pixlo is for people who don't know photography terms. A composition is called "Side", not "Rule of thirds". New text should read the same way.
- **Keep it accessible.** Give controls a VoiceOver label, and respect Reduce Motion for anything animated.
- **Keep everything on the phone.** Pixlo has no account and no server, and camera frames never leave the device. Changes that send data anywhere need a very good reason and a discussion first.
- **Avoid new dependencies.** The app uses one package, RevenueCat. Please ask before adding another.
- **Update the docs.** If you change how something works, update [`docs/architecture.md`](docs/architecture.md) in the same pull request.
- **Only add images you have the right to share.** Say where a new photo or drawing comes from and what its license is.

### Commit messages

Write a short subject line that says what changed, such as "Keep the guide on one subject". Add a body when the reason isn't obvious.

## License

By contributing, you agree that your contribution is released under the [MIT License](LICENSE) that covers this project.
