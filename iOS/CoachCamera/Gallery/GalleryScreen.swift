import SwiftUI

// Pixlo's gallery: the photos taken with Pixlo, one at a time. The top bar names the composition the
// photo was framed with; under the photo, the day it was taken; along the bottom, a strip of
// thumbnails, the middle one full size and the others narrower. Swiping the strip scrubs through the
// photos: the one resting in the middle is the one above. Swiping the photo moves one along. Removing a photo leaves it
// in the Photos app.
struct GalleryScreen: View {
    @Environment(GalleryStore.self) private var gallery
    @Environment(Account.self) private var account
    @Environment(Subscriptions.self) private var subscriptions
    @Environment(\.dismiss) private var dismiss
    @State private var selection: UUID?
    @State private var confirmsRemove = false
    @State private var showsAccount = false
    @State private var confirmsDeleteAccount = false

    // Opens on the given photo. Set before the first layout, so the strip starts centred on it.
    init(showing photo: UUID?) {
        _selection = State(initialValue: photo)
    }

    private var current: GalleryPhoto? { gallery.photos.first { $0.id == selection } ?? gallery.latest }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if let current {
                // The photo takes what room there is first, so on a small phone it shrinks rather than
                // pushing the strip off the screen.
                GalleryPhotoView(photo: current)
                    .padding(.horizontal, 48)
                    .padding(.top, 20)
                    .gesture(swipe)
                    .layoutPriority(1)
                Text(GalleryPhotoView.day.string(from: current.date))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .padding(.top, 20)
                    .accessibilityIdentifier("galleryDate")
                // The strip sits low, near the thumb, with the room left over above it.
                Spacer(minLength: 24)
                FilmStrip(photos: gallery.photos, selection: $selection)
                    .frame(height: 110)
                    .padding(.bottom, 52)
            } else {
                Spacer()
                Text("Photos you take with Pixlo show up here.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
            }
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .sensoryFeedback(.selection, trigger: selection)
        .confirmationDialog("Remove this photo from Pixlo?", isPresented: $confirmsRemove, titleVisibility: .visible) {
            Button("Remove from Pixlo", role: .destructive, action: removeCurrent)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It stays in your Photos app.")
        }
        .confirmationDialog("Delete your account?", isPresented: $confirmsDeleteAccount, titleVisibility: .visible) {
            Button("Delete account", role: .destructive, action: deleteAccount)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteMessage)
        }
        // The account card rises from the bottom over a dimmed gallery; a tap outside closes it.
        .overlay {
            ZStack(alignment: .bottom) {
                if showsAccount {
                    Color.black.opacity(0.55)
                        .ignoresSafeArea()
                        .onTapGesture { showsAccount = false }
                        .accessibilityAddTraits(.isButton)
                        .accessibilityLabel("Close account")
                        .transition(.opacity)
                    AccountSheet(close: { showsAccount = false }, signOut: signOut, askDelete: {
                        showsAccount = false
                        confirmsDeleteAccount = true
                    })
                    .transition(.move(edge: .bottom))
                }
            }
            .animation(.snappy(duration: 0.3), value: showsAccount)
        }
    }

    // The gallery closes first, then the account goes and the sign-up screen takes over.
    private func signOut() {
        showsAccount = false
        dismiss()
        Task { await account.signOut() }
    }

    // Deleting forgets the account and the copies kept here; the photos in Photos stay.
    private func deleteAccount() {
        dismiss()
        gallery.removeAll()
        Task { await account.deleteAccount() }
    }

    private var deleteMessage: String {
        var message = "Pixlo forgets you and the photos kept here. Photos in your Photos app stay."
        if account.provider == .google { message += " Pixlo's access to your Google account is taken back." }
        if subscriptions.isPro { message += " Pixlo Pro keeps billing until you cancel it in Settings." }
        return message
    }

    // Close on the left; the account and remove on the right; the title in the middle of the screen.
    private var topBar: some View {
        HStack(spacing: 0) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier("galleryCloseButton")
            Spacer()
            Button { showsAccount = true } label: {
                Image(systemName: "person.crop.circle")
                    .font(.system(size: 21, weight: .medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Account")
            .accessibilityIdentifier("galleryAccountButton")
            Button { confirmsRemove = true } label: {
                TrashGlyph()
                    .stroke(style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .frame(width: 16, height: 19)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .disabled(current == nil)
            .opacity(current == nil ? 0 : 1)
            .accessibilityLabel("Remove from Pixlo")
            .accessibilityIdentifier("galleryRemoveButton")
        }
        .buttonStyle(.plain)
        .overlay {
            Text(current.map { $0.rule ?? "Photo" } ?? "Photos")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .padding(.horizontal, 96)
                .allowsHitTesting(false)
                .accessibilityIdentifier("galleryTitle")
        }
        .padding(.horizontal, 8)
        .padding(.top, 10)
    }

    // A swipe across the photo moves one along, and the strip moves with it.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 20).onEnded { drag in
            guard abs(drag.translation.width) > 50, abs(drag.translation.width) > abs(drag.translation.height),
                  let current, let index = gallery.photos.firstIndex(of: current) else { return }
            let target = index + (drag.translation.width < 0 ? 1 : -1)
            guard gallery.photos.indices.contains(target) else { return }
            withAnimation(.snappy) { selection = gallery.photos[target].id }
        }
    }

    // After removing, the next photo along shows, or the one before it at the end; with none left
    // the gallery closes.
    private func removeCurrent() {
        guard let current, let index = gallery.photos.firstIndex(of: current) else { return }
        let photos = gallery.photos
        let next = index + 1 < photos.count ? photos[index + 1] : index > 0 ? photos[index - 1] : nil
        withAnimation(.easeOut(duration: 0.2)) {
            gallery.remove(current)
            selection = next?.id
        }
        if next == nil { dismiss() }
    }
}

// A bin with its lid lifted off by a small handle, and two lines down its front.
private struct TrashGlyph: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, x = rect.minX, y = rect.minY
        var path = Path()
        path.move(to: CGPoint(x: x, y: y + h * 0.2))
        path.addLine(to: CGPoint(x: x + w, y: y + h * 0.2))
        path.addRoundedRect(in: CGRect(x: x + w * 0.34, y: y, width: w * 0.32, height: h * 0.2),
                            cornerSize: CGSize(width: 1.5, height: 1.5))
        path.addRoundedRect(in: CGRect(x: x + w * 0.1, y: y + h * 0.2, width: w * 0.8, height: h * 0.8),
                            cornerSize: CGSize(width: w * 0.18, height: w * 0.18))
        for line in [0.4, 0.6] {
            path.move(to: CGPoint(x: x + w * line, y: y + h * 0.42))
            path.addLine(to: CGPoint(x: x + w * line, y: y + h * 0.8))
        }
        return path
    }
}

// The photo with rounded corners: the thumbnail at once, then the full copy. Upright photos fill a
// frame a little taller than the usual 3:4, as the design has it; wide ones show whole.
private struct GalleryPhotoView: View {
    @Environment(GalleryStore.self) private var gallery
    let photo: GalleryPhoto
    @State private var image: (id: UUID, image: UIImage)?

    var body: some View {
        // The frame sets the size; the photo fills it from behind, so a photo of another shape can't
        // stretch it.
        Color(white: 0.12)
            .aspectRatio(photo.aspect < 1 ? 0.69 : photo.aspect, contentMode: .fit)
            .overlay {
                if let shown = image?.id == photo.id ? image?.image : gallery.thumbnail(for: photo) {
                    Image(uiImage: shown).resizable().scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement()
        .accessibilityLabel("Photo, \(photo.rule ?? "no composition"), \(Self.day.string(from: photo.date))")
        .task(id: photo.id) {
            if let full = await gallery.image(for: photo), !Task.isCancelled { image = (photo.id, full) }
        }
    }

    // "9 Dec, 2026", the month in the device's own language.
    static let day: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "d MMM, yyyy"
        return formatter
    }()
}

// The thumbnails, the photo showing in the middle. Each narrows as it leaves the middle, and the
// narrowed ones close up on their neighbours. The strip snaps to a thumbnail when let go, and tapping
// one brings it to the middle.
private struct FilmStrip: View {
    @Environment(GalleryStore.self) private var gallery
    let photos: [GalleryPhoto]
    @Binding var selection: UUID?
    nonisolated static let side: CGFloat = 80
    nonisolated static let gap: CGFloat = 18

    var body: some View {
        GeometryReader { geometry in
            // Measured on the screen, where the strip's middle and each thumbnail's are both plain to read.
            let middle = geometry.frame(in: .global).midX
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: Self.gap) {
                        ForEach(photos) { photo in
                            thumbnail(photo)
                                .visualEffect { content, place in
                                    let steps = (place.frame(in: .global).midX - middle) / (Self.side + Self.gap)
                                    // Narrowed about its own middle first, then moved.
                                    return content
                                        .scaleEffect(x: Self.width(steps), y: Self.height(steps))
                                        .offset(x: Self.closing(steps))
                                        .opacity(Self.light(steps))
                                }
                                .id(photo.id)
                        }
                    }
                    .scrollTargetLayout()
                    .frame(maxHeight: .infinity)
                }
                // The first and last thumbnails can come to the middle too.
                .contentMargins(.horizontal, max((geometry.size.width - Self.side) / 2, 0), for: .scrollContent)
                .scrollTargetBehavior(.viewAligned)
                .scrollPosition(id: $selection, anchor: .center)
                // The scroll position given before the first layout lands off by the margin, so the
                // strip is brought to the photo showing once it's laid out.
                .onAppear {
                    DispatchQueue.main.async { if let selection { proxy.scrollTo(selection, anchor: .center) } }
                }
            }
        }
        .accessibilityIdentifier("galleryStrip")
    }

    // The thumbnail in the middle is full size. Those beside it stay flat and face you, only narrower,
    // as if seen round a gentle curve: barely narrower just off the middle, 87 percent as wide next to
    // it, about half two places out, and nearly as tall.
    nonisolated static func narrowing(_ places: CGFloat) -> CGFloat {
        let degrees = min(66, places <= 1 ? 30 * places : 30 + 28 * (places - 1))
        return cos(degrees * .pi / 180)
    }

    nonisolated static func width(_ steps: CGFloat) -> CGFloat { narrowing(abs(steps)) }

    nonisolated static func height(_ steps: CGFloat) -> CGFloat {
        let places = abs(steps)
        return max(0.75, places <= 1 ? 1 - 0.03 * places : 0.97 - 0.13 * (places - 1))
    }

    // Those two places out and further are darker.
    nonisolated static func light(_ steps: CGFloat) -> Double {
        let places = Double(abs(steps))
        return max(0.3, places <= 1 ? 1 - 0.05 * places : 0.95 - 0.35 * (places - 1))
    }

    // How far a thumbnail moves towards the middle so the gaps stay even as the ones nearer the middle
    // narrow: the distance it would sit at if every place between were as wide as it looks.
    nonisolated static func closing(_ steps: CGFloat) -> CGFloat {
        let distance = abs(steps), parts = 16
        var along: CGFloat = 0
        for part in 0..<parts {
            let at = (CGFloat(part) + 0.5) * distance / CGFloat(parts)
            along += (side * narrowing(at) + gap) * distance / CGFloat(parts)
        }
        let sign: CGFloat = steps < 0 ? -1 : 1
        return sign * along - steps * (side + gap)
    }

    private func thumbnail(_ photo: GalleryPhoto) -> some View {
        let isCurrent = photo.id == selection
        return Button { withAnimation(.snappy) { selection = photo.id } } label: {
            ZStack {
                Color(white: 0.15)
                if let image = gallery.thumbnail(for: photo) {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .frame(width: Self.side, height: Self.side)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(photo.rule ?? "Photo"), \(GalleryPhotoView.day.string(from: photo.date))")
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

// Left of the shutter, like the system camera: the latest photo, small, which opens the gallery and,
// from there, the account. An empty frame until the first photo is taken.
struct LastPhotoButton: View {
    @Environment(GalleryStore.self) private var gallery
    @State private var showsGallery = false

    var body: some View {
        Button { showsGallery = true } label: {
            ZStack {
                if let latest = gallery.latest, let image = gallery.thumbnail(for: latest) {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .overlay { RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.9), lineWidth: 1.5) }
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else {
                    // Before the first photo, an empty frame: the gallery holds the account too.
                    RoundedRectangle(cornerRadius: 8)
                        .stroke(.white.opacity(0.6), lineWidth: 1.5)
                        .frame(width: 40, height: 40)
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .animation(.spring(duration: 0.3), value: gallery.latest)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photos taken with Pixlo")
        .accessibilityHint("Your account is here too.")
        .accessibilityIdentifier("lastPhotoButton")
        .fullScreenCover(isPresented: $showsGallery) { GalleryScreen(showing: gallery.latest?.id) }
    }
}
