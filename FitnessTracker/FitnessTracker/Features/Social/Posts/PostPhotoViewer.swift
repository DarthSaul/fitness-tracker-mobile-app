import SwiftUI
import UIKit

/// A post's photos full screen, on black, each shown whole at its own
/// shape (never cropped). Swipe between photos, pinch or double-tap to zoom,
/// swipe down or tap ✕ to close. Opened by tapping a photo on a post card.
struct PostPhotoViewer: View {
    let photos: [PostPhotoDTO]

    @Environment(\.dismiss) private var dismiss
    @State private var selection: String
    /// How far the current photo is being dragged down to close; fades the
    /// backdrop as it grows.
    @State private var dismissOffset: CGFloat = 0

    init(photos: [PostPhotoDTO], initialIndex: Int) {
        self.photos = photos
        let index = photos.indices.contains(initialIndex) ? initialIndex : 0
        _selection = State(initialValue: photos.isEmpty ? "" : photos[index].id)
    }

    private var currentIndex: Int {
        photos.firstIndex { $0.id == selection } ?? 0
    }

    private var backdropOpacity: Double {
        1 - min(abs(dismissOffset) / 400, 0.6)
    }

    var body: some View {
        TabView(selection: $selection) {
            ForEach(photos) { photo in
                ZoomablePhoto(
                    photo: photo,
                    isCurrent: photo.id == selection,
                    dismissOffset: $dismissOffset,
                    onDismiss: { dismiss() }
                )
                .tag(photo.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: photos.count > 1 ? .always : .never))
        .background(Color.black.opacity(backdropOpacity).ignoresSafeArea())
        .overlay(alignment: .top) { topBar }
        .statusBarHidden()
        .presentationBackground(.clear)
    }

    private var topBar: some View {
        HStack {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(.white.opacity(0.18), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")

            Spacer()

            if photos.count > 1 {
                Text("\(currentIndex + 1) of \(photos.count)")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.white)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .opacity(dismissOffset == 0 ? 1 : 0)
        .animation(.easeOut(duration: 0.15), value: dismissOffset == 0)
    }
}

/// One page of the viewer. Zoom and pan run on a native zooming
/// `UIScrollView` (as in Photos), which tracks the finger 1:1, keeps the
/// pinch anchored under the fingers, decelerates and rubber-bands at the
/// edges. At 1× a vertical drag moves the photo to close the viewer; zoomed
/// in, a drag pans instead (and paging waits until the photo is back at 1×).
private struct ZoomablePhoto: View {
    let photo: PostPhotoDTO
    let isCurrent: Bool
    @Binding var dismissOffset: CGFloat
    let onDismiss: () -> Void

    private static let dismissThreshold: CGFloat = 120
    private static let dismissVelocity: CGFloat = 900

    @State private var dragDown: CGFloat = 0

    var body: some View {
        ZoomScrollView(
            aspectRatio: photo.aspectRatio,
            isCurrent: isCurrent,
            onDismissDrag: { translation in
                dragDown = translation
                dismissOffset = translation
            },
            onDismissEnd: { translation, velocity in
                if abs(translation) > Self.dismissThreshold
                    || abs(velocity) > Self.dismissVelocity {
                    onDismiss()
                } else {
                    withAnimation(.spring(duration: 0.3)) {
                        dragDown = 0
                        dismissOffset = 0
                    }
                }
            }
        ) {
            image
        }
        .offset(y: dragDown)
        .accessibilityElement()
        .accessibilityLabel("Photo")
        .accessibilityAddTraits(.isImage)
    }

    private var image: some View {
        AsyncImage(url: URL(string: photo.url)) { phase in
            switch phase {
            case .success(let image):
                image.resizable().scaledToFit()
            case .failure:
                placeholder {
                    Image(systemName: "photo")
                        .font(.system(size: 32))
                        .foregroundStyle(.white.opacity(0.6))
                }
            default:
                placeholder { ProgressView().tint(.white) }
            }
        }
        .id(photo.id)
    }

    /// Reserves the photo's own shape while it loads or if it fails.
    private func placeholder(@ViewBuilder _ content: () -> some View) -> some View {
        Color.white.opacity(0.06)
            .aspectRatio(photo.aspectRatio, contentMode: .fit)
            .overlay { content() }
    }
}

// MARK: - Zooming scroll view

/// Hosts SwiftUI `content` (laid out at the photo's aspect-fit size) inside
/// a zooming `UIScrollView`. Double-tap zooms in on the tapped point or back
/// out; a mostly-vertical one-finger drag at 1× reports dismiss progress.
private struct ZoomScrollView<Content: View>: UIViewRepresentable {
    let aspectRatio: CGFloat
    let isCurrent: Bool
    /// Vertical translation (points) of an in-progress dismiss drag.
    let onDismissDrag: (CGFloat) -> Void
    /// Final vertical translation and velocity (points/second); (0, 0) when
    /// the drag was cancelled.
    let onDismissEnd: (CGFloat, CGFloat) -> Void
    @ViewBuilder let content: Content

    func makeCoordinator() -> Coordinator {
        Coordinator(host: UIHostingController(rootView: content))
    }

    func makeUIView(context: Context) -> PhotoZoomScrollView {
        let host = context.coordinator.host
        host.view.backgroundColor = .clear
        host.safeAreaRegions = []
        let scrollView = PhotoZoomScrollView(contentView: host.view)
        scrollView.aspectRatio = aspectRatio

        let dismissPan = UIPanGestureRecognizer(
            target: context.coordinator,
            action: #selector(Coordinator.handleDismissPan(_:))
        )
        dismissPan.maximumNumberOfTouches = 1
        dismissPan.delegate = context.coordinator
        scrollView.addGestureRecognizer(dismissPan)
        scrollView.dismissPan = dismissPan
        context.coordinator.scrollView = scrollView
        return scrollView
    }

    func updateUIView(_ scrollView: PhotoZoomScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.host.rootView = content
        coordinator.onDismissDrag = onDismissDrag
        coordinator.onDismissEnd = onDismissEnd
        if scrollView.aspectRatio != aspectRatio {
            scrollView.aspectRatio = aspectRatio
        }
        if !isCurrent, scrollView.zoomScale != scrollView.minimumZoomScale {
            scrollView.setZoomScale(scrollView.minimumZoomScale, animated: false)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let host: UIHostingController<Content>
        weak var scrollView: PhotoZoomScrollView?
        var onDismissDrag: (CGFloat) -> Void = { _ in }
        var onDismissEnd: (CGFloat, CGFloat) -> Void = { _, _ in }

        init(host: UIHostingController<Content>) {
            self.host = host
        }

        @objc func handleDismissPan(_ pan: UIPanGestureRecognizer) {
            // Window coordinates: the view itself moves with the drag, so
            // measuring in its own space would feed back into the offset.
            let translation = pan.translation(in: nil).y
            switch pan.state {
            case .changed:
                onDismissDrag(translation)
            case .ended:
                onDismissEnd(translation, pan.velocity(in: nil).y)
            case .cancelled, .failed:
                onDismissEnd(0, 0)
            default:
                break
            }
        }

        /// Only at 1× and only for mostly-vertical drags, so horizontal
        /// swipes still page and zoomed drags pan.
        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let pan = gesture as? UIPanGestureRecognizer,
                  let scrollView, !scrollView.isZoomedIn else { return false }
            let velocity = pan.velocity(in: nil)
            return abs(velocity.y) > abs(velocity.x)
        }

        func gestureRecognizer(
            _ gesture: UIGestureRecognizer,
            shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
        ) -> Bool {
            true
        }
    }
}

/// A `UIScrollView` that zooms one content view sized to the photo's
/// aspect-fit rect, keeping it centered while it's smaller than the screen.
private final class PhotoZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private static let maxScale: CGFloat = 4
    private static let doubleTapScale: CGFloat = 2.5

    let contentView: UIView
    weak var dismissPan: UIPanGestureRecognizer?
    var aspectRatio: CGFloat = 1 {
        didSet {
            laidOutSize = nil
            setNeedsLayout()
        }
    }
    /// The bounds size the content was last fitted to.
    private var laidOutSize: CGSize?

    var isZoomedIn: Bool { zoomScale > minimumZoomScale + 0.01 }

    init(contentView: UIView) {
        self.contentView = contentView
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .clear
        minimumZoomScale = 1
        maximumZoomScale = Self.maxScale
        showsVerticalScrollIndicator = false
        showsHorizontalScrollIndicator = false
        contentInsetAdjustmentBehavior = .never
        addSubview(contentView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, laidOutSize != bounds.size else { return }
        laidOutSize = bounds.size
        zoomScale = minimumZoomScale
        let ratio = aspectRatio > 0 ? aspectRatio : 1
        let fitted = bounds.width / bounds.height > ratio
            ? CGSize(width: bounds.height * ratio, height: bounds.height)
            : CGSize(width: bounds.width, height: bounds.width / ratio)
        contentView.frame = CGRect(origin: .zero, size: fitted)
        contentSize = fitted
        centerContent()
    }

    /// Insets the content so it sits centered while smaller than the view.
    private func centerContent() {
        let size = contentView.frame.size
        let horizontal = max(0, (bounds.width - size.width) / 2)
        let vertical = max(0, (bounds.height - size.height) / 2)
        contentInset = UIEdgeInsets(top: vertical, left: horizontal, bottom: vertical, right: horizontal)
    }

    @objc private func handleDoubleTap(_ tap: UITapGestureRecognizer) {
        if isZoomedIn {
            setZoomScale(minimumZoomScale, animated: true)
            return
        }
        let point = tap.location(in: contentView)
        let size = CGSize(
            width: bounds.width / Self.doubleTapScale,
            height: bounds.height / Self.doubleTapScale
        )
        zoom(
            to: CGRect(
                x: point.x - size.width / 2,
                y: point.y - size.height / 2,
                width: size.width,
                height: size.height
            ),
            animated: true
        )
    }

    // MARK: UIScrollViewDelegate

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { contentView }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { centerContent() }

    /// A second finger landing mid pull-down turns it into a pinch: cancel
    /// the dismiss drag so the photo springs back into place.
    func scrollViewWillBeginZooming(_ scrollView: UIScrollView, with view: UIView?) {
        guard let dismissPan, dismissPan.state == .began || dismissPan.state == .changed else { return }
        dismissPan.isEnabled = false
        dismissPan.isEnabled = true
    }
}
