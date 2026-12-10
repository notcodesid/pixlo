import SwiftUI

// Pixlo's gallery: the photos taken with Pixlo, one at a time. The top bar names the composition the
// photo was framed with; under the photo, the day it was taken; along the bottom, a strip of
// thumbnails, the middle one full size and the others narrower. Swiping the strip scrubs through the
// photos: the one resting in the middle is the one above. Swiping the photo moves one along: it follows
// the finger and the next one slides in. A double tap or a pinch zooms the photo: it grows out of its
// card to fill the screen, uncropped, and the bars fade away (see ZoomablePhoto). Removing a photo
// leaves it in the Photos app.
struct GalleryScreen: View {
    @Environment(GalleryStore.self) private var gallery
    @Environment(\.dismiss) private var dismiss
    @State private var selection: UUID?
    @State private var confirmsRemove = false
    @State private var showsSettings = false
    // The full copy of the photo showing, once it has loaded.
    @State private var full: (id: UUID, image: UIImage)?
    // Zooming: the bars are hidden while zoomed; the card is hidden while the photo is out of it.
    @State private var zoomRequest: ZoomRequest?
    @State private var zoomed = false
    @State private var cardHidden = false
    @State private var card: CGRect = .zero
    // A pinch on the card grows it before it opens; a swipe moves it sideways.
    @State private var pinch: CGFloat = 1
    @State private var pinchAnchor: UnitPoint = .center
    @State private var swipe: CGFloat = 0
    private static let swipeGap: CGFloat = 32

    // Opens on the given photo. Set before the first layout, so the strip starts centred on it.
    init(showing photo: UUID?) {
        _selection = State(initialValue: photo)
    }

    private var current: GalleryPhoto? { gallery.photos.first { $0.id == selection } ?? gallery.latest }

    private var currentImage: UIImage? {
        guard let current else { return nil }
        if let full, full.id == current.id { return full.image }
        return gallery.thumbnail(for: current)
    }

    private func neighbour(_ step: Int) -> GalleryPhoto? {
        guard let current, let index = gallery.photos.firstIndex(of: current),
              gallery.photos.indices.contains(index + step) else { return nil }
        return gallery.photos[index + step]
    }

    var body: some View {
        ZStack {
            VStack(spacing: 0) {
                topBar
                    .opacity(zoomed ? 0 : 1)
                    .allowsHitTesting(!zoomed)
                if let current {
                    // The photo takes what room there is first, so on a small phone it shrinks rather than
                    // pushing the strip off the screen.
                    photoCard(current)
                        .padding(.horizontal, 48)
                        .padding(.top, 20)
                        .layoutPriority(1)
                    Group {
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
                    }
                    .opacity(zoomed ? 0 : 1)
                    .allowsHitTesting(!zoomed)
                } else {
                    Spacer()
                    Text("Photos you take with Pixlo show up here.")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.6))
                    Spacer()
                }
            }
            ZoomablePhoto(image: currentImage, request: zoomRequest, card: card,
                          onClosing: { withAnimation(.easeOut(duration: 0.25)) { zoomed = false } },
                          onClosed: { cardHidden = false })
                .ignoresSafeArea()
                .accessibilityHidden(!zoomed)
        }
        .background(Color.black.ignoresSafeArea())
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .statusBarHidden(zoomed)
        .persistentSystemOverlays(zoomed ? .hidden : .automatic)
        .sensoryFeedback(.selection, trigger: selection)
        .task(id: current?.id) {
            guard let current else { return }
            if let image = await gallery.image(for: current), !Task.isCancelled { full = (current.id, image) }
        }
        .confirmationDialog("Remove this photo from Pixlo?", isPresented: $confirmsRemove, titleVisibility: .visible) {
            Button("Remove from Pixlo", role: .destructive, action: removeCurrent)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It stays in your Photos app.")
        }
        .settingsSheet(isPresented: $showsSettings)
    }

    // The photo in its card, with the ones either side of it slid in while a swipe moves it.
    private func photoCard(_ photo: GalleryPhoto) -> some View {
        GalleryPhotoView(photo: photo, image: currentImage)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { card = $0 }
            .background {
                GeometryReader { place in
                    if swipe != 0 {
                        let step = place.size.width + Self.swipeGap
                        if let before = neighbour(-1) {
                            GalleryPhotoView(photo: before, image: nil).frame(width: place.size.width).offset(x: -step)
                        }
                        if let after = neighbour(1) {
                            GalleryPhotoView(photo: after, image: nil).frame(width: place.size.width).offset(x: step)
                        }
                    }
                }
            }
            .offset(x: swipe)
            .scaleEffect(pinch, anchor: pinchAnchor)
            .opacity(cardHidden ? 0 : 1)
            .contentShape(Rectangle())
            .onTapGesture(count: 2, coordinateSpace: .global) { point in
                openZoom(from: card, at: point, scale: 2.5)
            }
            .gesture(swipeGesture)
            .simultaneousGesture(pinchGesture)
            .accessibilityAction(named: "Zoom in") {
                openZoom(from: card, at: CGPoint(x: card.midX, y: card.midY), scale: 2.5)
            }
    }

    private func openZoom(from rect: CGRect, at point: CGPoint, scale: CGFloat?) {
        guard currentImage != nil, !zoomed else { return }
        zoomRequest = ZoomRequest(from: rect, point: point, scale: scale)
        cardHidden = true
        withAnimation(.easeOut(duration: 0.25)) { zoomed = true }
    }

    // Pinching the card makes it bigger under the fingers; let go past a little and it opens zoomed in,
    // as big as it looked. A smaller pinch springs back.
    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                guard !zoomed, swipe == 0 else { return }
                pinchAnchor = value.startAnchor
                let m = value.magnification
                pinch = m < 1 ? 1 - (1 - m) * 0.4 : m
            }
            .onEnded { value in
                guard !zoomed else { return }
                if value.magnification > 1.12 {
                    let anchor = CGPoint(x: card.minX + value.startAnchor.x * card.width,
                                         y: card.minY + value.startAnchor.y * card.height)
                    let grown = CGRect(x: anchor.x - (anchor.x - card.minX) * pinch, y: anchor.y - (anchor.y - card.minY) * pinch,
                                       width: card.width * pinch, height: card.height * pinch)
                    openZoom(from: grown, at: anchor, scale: nil)
                    var still = Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) { pinch = 1 }
                } else {
                    withAnimation(.spring(duration: 0.35, bounce: 0.35)) { pinch = 1 }
                }
            }
    }

    // The card follows a sideways swipe; at the first or last photo it gives only a little. Let go far
    // enough, or with a flick, and it slides on to the next photo; otherwise it springs back.
    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { drag in
                guard !zoomed, pinch == 1, abs(drag.translation.width) > abs(drag.translation.height) else { return }
                let dx = drag.translation.width
                swipe = neighbour(dx < 0 ? 1 : -1) == nil ? dx * 0.3 : dx
            }
            .onEnded { drag in
                guard !zoomed else { return }
                let step = card.width + Self.swipeGap
                let dx = drag.translation.width, flung = drag.predictedEndTranslation.width
                let direction = dx < -60 || flung < -step / 2 ? 1 : dx > 60 || flung > step / 2 ? -1 : 0
                guard direction != 0, abs(dx) > abs(drag.translation.height), let next = neighbour(direction) else {
                    withAnimation(.spring(duration: 0.35, bounce: 0.3)) { swipe = 0 }
                    return
                }
                withAnimation(.spring(duration: 0.28, bounce: 0)) {
                    swipe = -CGFloat(direction) * step
                } completion: {
                    var still = Transaction()
                    still.disablesAnimations = true
                    withTransaction(still) {
                        selection = next.id
                        swipe = 0
                    }
                }
            }
    }

    // Close on the left; Settings and remove on the right; the title in the middle of the screen.
    private var topBar: some View {
        HStack(spacing: 0) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.system(size: 18, weight: .semibold)).frame(width: 44, height: 44)
            }
            .accessibilityLabel("Close")
            .accessibilityIdentifier("galleryCloseButton")
            Spacer()
            Button { showsSettings = true } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 21, weight: .medium))
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Settings")
            .accessibilityIdentifier("gallerySettingsButton")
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
            Text(current.map { $0.rule.map(Composition.title(forRule:)) ?? "Photo" } ?? "Photos")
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

// The photo with rounded corners: the full copy when the gallery has it, else the thumbnail. Upright
// photos fill a frame a little taller than the usual 3:4, as the design has it; wide ones show whole.
private struct GalleryPhotoView: View {
    @Environment(GalleryStore.self) private var gallery
    let photo: GalleryPhoto
    let image: UIImage?

    var body: some View {
        // The frame sets the size; the photo fills it from behind, so a photo of another shape can't
        // stretch it.
        Color(white: 0.12)
            .aspectRatio(photo.aspect < 1 ? 0.69 : photo.aspect, contentMode: .fit)
            .overlay {
                if let shown = image ?? gallery.thumbnail(for: photo) {
                    Image(uiImage: shown).resizable().scaledToFill()
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
        .accessibilityElement()
        .accessibilityLabel("Photo, \(photo.rule ?? "no composition"), \(Self.day.string(from: photo.date))")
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
// from there, Settings. An empty frame until the first photo is taken.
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
                    // Before the first photo, an empty frame: the gallery holds Settings too.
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
        .accessibilityHint("Settings and Pixlo Pro are here too.")
        .accessibilityIdentifier("lastPhotoButton")
        .fullScreenCover(isPresented: $showsGallery) { GalleryScreen(showing: gallery.latest?.id) }
    }
}
