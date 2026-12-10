import SwiftUI
import UIKit

// Asks the zoomed photo to open. `from` is the card on screen at that moment (a pinch may have made it
// bigger); `point` is where on the screen the double tap or pinch was, which stays over the same part
// of the photo as it zooms. With no scale, it opens as big as the card already looks.
struct ZoomRequest: Equatable {
    let id = UUID()
    let from: CGRect
    let point: CGPoint
    let scale: CGFloat?
}

// The gallery's photo zoomed in, over the whole screen, uncropped. It flies out of the card and grows,
// then it's a scroll view like the Photos app's: pinch between 1× and 4× with a bounce past either end,
// drag to look round, and a flick glides on and stops at the edges. A double tap, or pinching back
// down to the whole photo, flies it back into the card. All frames are on the screen's coordinates.
struct ZoomablePhoto: UIViewRepresentable {
    let image: UIImage?
    let request: ZoomRequest?
    // Where the card is when the photo flies back to it.
    let card: CGRect
    var onClosing: () -> Void
    var onClosed: () -> Void

    func makeUIView(context: Context) -> PhotoZoomView { PhotoZoomView() }

    func updateUIView(_ view: PhotoZoomView, context: Context) {
        view.image = image
        view.card = card
        view.onClosing = onClosing
        view.onClosed = onClosed
        if let request, request.id != view.lastRequest {
            view.lastRequest = request.id
            view.open(request)
        }
    }
}

final class PhotoZoomView: UIView, UIScrollViewDelegate {
    var image: UIImage? {
        didSet { if image !== oldValue { imageView.image = image } }
    }
    var card: CGRect = .zero
    var onClosing: () -> Void = {}
    var onClosed: () -> Void = {}
    var lastRequest: UUID?

    private let backdrop = UIView()
    private let scrollView = UIScrollView()
    private let imageView = UIImageView()
    private var isOpen = false
    // The photo while it flies between the card and the scroll view.
    private var flyer: (clip: UIView, image: UIImageView)?
    static let maxZoom: CGFloat = 4
    static let cardCorner: CGFloat = 18

    override init(frame: CGRect) {
        super.init(frame: frame)
        isHidden = true
        backdrop.backgroundColor = .black
        backdrop.alpha = 0
        addSubview(backdrop)
        scrollView.delegate = self
        scrollView.minimumZoomScale = 1
        scrollView.maximumZoomScale = Self.maxZoom
        scrollView.bouncesZoom = true
        scrollView.alwaysBounceVertical = true
        scrollView.alwaysBounceHorizontal = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.decelerationRate = .normal
        scrollView.isAccessibilityElement = true
        scrollView.accessibilityLabel = "Zoomed photo"
        scrollView.accessibilityHint = "Double-tap to go back."
        scrollView.accessibilityTraits = .image
        imageView.contentMode = .scaleToFill
        scrollView.addSubview(imageView)
        addSubview(scrollView)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapped))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        backdrop.frame = bounds
        if scrollView.frame != bounds {
            scrollView.frame = bounds
            if isOpen, flyer == nil { reset(scale: scrollView.zoomScale) }
        }
    }

    // While closed the view lets every touch through to the gallery under it.
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        isOpen ? super.hitTest(point, with: event) : nil
    }

    override func accessibilityPerformEscape() -> Bool {
        close()
        return true
    }

    // MARK: Opening and closing

    func open(_ request: ZoomRequest) {
        guard let image, !isOpen, bounds.width > 0 else { return }
        isOpen = true
        isHidden = false
        let from = convert(request.from, from: nil)
        let point = convert(request.point, from: nil)
        let start = Self.cover(image.size, in: from)
        let fit = fitSize
        let scale = min(Self.maxZoom, max(1.3, request.scale ?? start.width / fit.width))
        // The part of the photo under the finger on the card ends up under the finger zoomed in.
        let share = CGPoint(x: min(1, max(0, (point.x - start.minX) / start.width)),
                            y: min(1, max(0, (point.y - start.minY) / start.height)))
        reset(scale: scale)
        let content = CGPoint(x: share.x * imageView.frame.width, y: share.y * imageView.frame.height)
        scrollView.contentOffset = clamped(CGPoint(x: content.x - point.x, y: content.y - point.y))
        let target = imageView.convert(imageView.bounds, to: self)
        scrollView.isHidden = true

        let clip = UIView(frame: from)
        clip.clipsToBounds = true
        clip.layer.cornerRadius = Self.cardCorner
        clip.layer.cornerCurve = .continuous
        let flying = UIImageView(image: image)
        flying.frame = start.offsetBy(dx: -from.minX, dy: -from.minY)
        clip.addSubview(flying)
        addSubview(clip)
        flyer = (clip, flying)
        UIView.animate(springDuration: 0.42, bounce: 0.12, initialSpringVelocity: 0, delay: 0, options: [.allowUserInteraction]) {
            self.backdrop.alpha = 1
            clip.frame = self.bounds
            clip.layer.cornerRadius = 0
            flying.frame = target
        } completion: { _ in
            self.scrollView.isHidden = false
            clip.removeFromSuperview()
            self.flyer = nil
            UIAccessibility.post(notification: .screenChanged, argument: self.scrollView)
        }
    }

    func close() {
        guard isOpen, let image else { return }
        isOpen = false
        onClosing()
        let current = imageView.convert(imageView.bounds, to: self)
        let to = convert(card, from: nil)
        let clip = UIView(frame: bounds)
        clip.clipsToBounds = true
        clip.layer.cornerCurve = .continuous
        let flying = UIImageView(image: image)
        flying.frame = current
        clip.addSubview(flying)
        addSubview(clip)
        flyer = (clip, flying)
        scrollView.isHidden = true
        UIView.animate(springDuration: 0.4, bounce: 0.1, initialSpringVelocity: 0, delay: 0, options: []) {
            self.backdrop.alpha = 0
            clip.frame = to
            clip.layer.cornerRadius = Self.cardCorner
            flying.frame = Self.cover(image.size, in: to).offsetBy(dx: -to.minX, dy: -to.minY)
        } completion: { _ in
            clip.removeFromSuperview()
            self.flyer = nil
            self.isHidden = true
            self.scrollView.setZoomScale(1, animated: false)
            self.onClosed()
        }
    }

    @objc private func doubleTapped() { close() }

    // MARK: Layout

    // The whole photo fitted to the screen: zoom 1.
    private var fitSize: CGSize {
        guard let size = image?.size, size.width > 0, size.height > 0 else { return bounds.size }
        let k = min(bounds.width / size.width, bounds.height / size.height)
        return CGSize(width: size.width * k, height: size.height * k)
    }

    private func reset(scale: CGFloat) {
        scrollView.setZoomScale(1, animated: false)
        imageView.frame = CGRect(origin: .zero, size: fitSize)
        scrollView.contentSize = fitSize
        scrollView.setZoomScale(scale, animated: false)
        centre()
    }

    // A photo smaller than the screen sits in its middle.
    private func centre() {
        let size = imageView.frame.size
        let x = max(0, (bounds.width - size.width) / 2), y = max(0, (bounds.height - size.height) / 2)
        scrollView.contentInset = UIEdgeInsets(top: y, left: x, bottom: y, right: x)
    }

    private func clamped(_ offset: CGPoint) -> CGPoint {
        let inset = scrollView.contentInset, size = scrollView.contentSize
        return CGPoint(x: min(max(offset.x, -inset.left), max(-inset.left, size.width + inset.right - bounds.width)),
                       y: min(max(offset.y, -inset.top), max(-inset.top, size.height + inset.bottom - bounds.height)))
    }

    // A photo of this size filling a rect, cropped at the sides or the top and bottom, as the card shows it.
    static func cover(_ size: CGSize, in rect: CGRect) -> CGRect {
        guard size.width > 0, size.height > 0 else { return rect }
        let k = max(rect.width / size.width, rect.height / size.height)
        let w = size.width * k, h = size.height * k
        return CGRect(x: rect.midX - w / 2, y: rect.midY - h / 2, width: w, height: h)
    }

    // MARK: UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { imageView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { centre() }

    // Pinched back down to the whole photo: back into the card.
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        if isOpen, flyer == nil, !scrollView.isHidden, scale <= 1.05 { close() }
    }
}
