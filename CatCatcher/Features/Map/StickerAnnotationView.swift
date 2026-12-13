import MapKit
import UIKit

/// A sighting on an `MKMapView`. The coordinate is KVO-observable so a moved
/// pin updates in place instead of being removed and re-added.
final class SightingAnnotation: NSObject, MKAnnotation {
    let id: UUID
    let catID: UUID
    let stickerFilename: String
    let capturedAt: Date
    @objc dynamic var coordinate: CLLocationCoordinate2D
    /// The pin this annotation was made from (at its first coordinate; see `pin`).
    private let original: MapPin

    init(pin: MapPin) {
        id = pin.id
        catID = pin.catID
        stickerFilename = pin.stickerFilename
        capturedAt = pin.capturedAt
        original = pin
        coordinate = pin.coordinate
    }

    /// The pin this annotation shows, at its current coordinate.
    var pin: MapPin { original.moved(to: coordinate) }

    /// Another person's public sighting.
    var isOthers: Bool { original.isOthers }

    /// Where this sighting's sticker comes from.
    var sticker: StickerSource {
        original.isOthers ? .remote(original.remoteStickerURL) : .file(stickerFilename)
    }
}

extension MapPin {
    /// This pin at another coordinate.
    func moved(to coordinate: CLLocationCoordinate2D) -> MapPin {
        MapPin(
            id: id, catID: catID, coordinate: coordinate,
            stickerFilename: stickerFilename, capturedAt: capturedAt,
            isOthers: isOthers, remoteStickerURL: remoteStickerURL, ownerID: ownerID,
            catName: catName, ownerName: ownerName, areaName: areaName
        )
    }
}

/// Where a map sticker's image comes from: a local file, or the public map server
/// (nil when the server gave no sticker, which shows the placeholder).
enum StickerSource: Hashable {
    case file(String)
    case remote(URL?)
}

/// How big stickers are drawn for the map's zoom: full size at street level,
/// shrinking smoothly (on a log scale) to half size at city level.
enum StickerZoom {
    /// Latitude spans at or below this show stickers at full size.
    static let streetSpan: Double = 0.01
    /// Latitude spans at or above this show stickers at `minimumFactor`.
    static let citySpan: Double = 0.2
    static let minimumFactor: CGFloat = 0.5

    /// The size factor (`minimumFactor`...1) for a visible latitude span in degrees.
    static func factor(forLatitudeDelta delta: Double) -> CGFloat {
        guard delta.isFinite, delta > 0 else { return 1 }
        let t = (log(delta) - log(streetSpan)) / (log(citySpan) - log(streetSpan))
        let clamped = min(max(t, 0), 1)
        return 1 - (1 - minimumFactor) * CGFloat(clamped)
    }
}

/// Loads a sticker thumbnail into an image view, ignoring results that arrive after
/// the view has moved on to another sticker (or been reused). Other people's
/// stickers get a thin white ring.
@MainActor
private final class StickerSlot {
    let imageView = RingedImageView(frame: .zero)
    private(set) var source: StickerSource?
    private var loadTask: Task<Void, Never>?

    init() {
        imageView.contentMode = .scaleAspectFit
    }

    func show(_ source: StickerSource, displayScale: CGFloat) {
        guard source != self.source else { return }
        self.source = source
        loadTask?.cancel()
        loadTask = nil

        let maxPixelSize = StickerAnnotationView.thumbnailPixelSize(displayScale: displayScale)
        switch source {
        case .file(let filename):
            imageView.showsRing = false
            if let cached = StickerImageCache.shared.cached(filename, maxPixelSize: maxPixelSize) {
                show(cached, scale: displayScale)
                return
            }
            showPlaceholder()
            loadTask = Task { [weak self] in
                let image = await StickerImageCache.shared.image(
                    named: filename, maxPixelSize: maxPixelSize, images: ImageStore.shared
                )
                guard let self, !Task.isCancelled, self.source == source, let image else { return }
                self.show(image, scale: displayScale)
            }
        case .remote(let url):
            imageView.showsRing = true
            if let url, let cached = RemoteImageLoader.shared.cached(url, maxPixelSize: maxPixelSize) {
                show(cached, scale: displayScale)
                return
            }
            showPlaceholder()
            guard let url else { return }
            loadTask = Task { [weak self] in
                let image = await RemoteImageLoader.shared.image(at: url, maxPixelSize: maxPixelSize)
                guard let self, !Task.isCancelled, self.source == source, let image else { return }
                self.show(image, scale: displayScale)
            }
        }
    }

    func reset() {
        loadTask?.cancel()
        loadTask = nil
        source = nil
        imageView.image = nil
        imageView.showsRing = false
    }

    private func show(_ image: CGImage, scale: CGFloat) {
        imageView.image = UIImage(cgImage: image, scale: scale, orientation: .up)
        imageView.tintColor = nil
    }

    private func showPlaceholder() {
        let config = UIImage.SymbolConfiguration(pointSize: 26, weight: .regular)
        imageView.image = UIImage(systemName: "cat.fill", withConfiguration: config)?
            .withRenderingMode(.alwaysTemplate)
        imageView.tintColor = UIColor.systemOrange.withAlphaComponent(0.35)
    }
}

/// A sticker image view that can draw a thin white ring around its sticker, marking
/// another person's cat. The ring is a rounded rectangle hugging the drawn (aspect-fit)
/// image, just outside it, with no fill, so the sticker is never covered. It follows the
/// view's size (zoom) and rotation (groups).
private final class RingedImageView: UIImageView {
    private let ring = CAShapeLayer()

    override var image: UIImage? {
        didSet { if showsRing { setNeedsLayout() } }
    }

    var showsRing = false {
        didSet {
            guard showsRing != oldValue else { return }
            ring.isHidden = !showsRing
            setNeedsLayout()
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        ring.fillColor = UIColor.clear.cgColor
        ring.strokeColor = UIColor.white.cgColor
        ring.isHidden = true
        layer.insertSublayer(ring, at: 0)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard showsRing else { return }
        let side = min(bounds.width, bounds.height)
        let lineWidth = max(1.5, (side * 0.045).rounded(.toNearestOrAwayFromZero))
        let drawn = Self.aspectFitRect(for: image?.size, in: bounds)
        // Centred on a line just outside the image, so the stroke doesn't cover the sticker.
        let ringRect = drawn.insetBy(dx: -lineWidth / 2, dy: -lineWidth / 2)
        let cornerRadius = min(ringRect.width, ringRect.height) * 0.14
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.lineWidth = lineWidth
        ring.frame = bounds
        ring.path = UIBezierPath(roundedRect: ringRect, cornerRadius: cornerRadius).cgPath
        CATransaction.commit()
    }

    /// Where `.scaleAspectFit` draws an image of `size` in `bounds` (all of `bounds` if unknown).
    private static func aspectFitRect(for size: CGSize?, in bounds: CGRect) -> CGRect {
        guard let size, size.width > 0, size.height > 0 else { return bounds }
        let scale = min(bounds.width / size.width, bounds.height / size.height)
        let width = size.width * scale
        let height = size.height * scale
        return CGRect(x: bounds.midX - width / 2, y: bounds.midY - height / 2, width: width, height: height)
    }
}

/// Draws a sighting as its own sticker: aspect-fit in a square (56 pt at street
/// level, smaller when zoomed out), with a soft shadow.
final class StickerAnnotationView: MKAnnotationView {
    static let reuseIdentifier = "sticker"
    /// The full (street-level) size.
    static let size: CGFloat = 56

    /// Thumbnails are always decoded for the full size, so every zoom shares one cache entry.
    static func thumbnailPixelSize(displayScale: CGFloat) -> Int {
        Int((size * displayScale).rounded(.up))
    }

    private let slot = StickerSlot()

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: Self.size, height: Self.size)
        clusteringIdentifier = "cat"
        collisionMode = .circle
        slot.imageView.frame = bounds
        addSubview(slot.imageView)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 2)
        isAccessibilityElement = true
        accessibilityLabel = "Cat sighting"
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var annotation: (any MKAnnotation)? {
        didSet { clusteringIdentifier = "cat" }
    }

    /// Resizes for the map's zoom. Changes the bounds (not a transform) so MapKit's
    /// clustering collides on the drawn size; the view stays centred on its coordinate.
    func setZoomFactor(_ factor: CGFloat) {
        let side = (Self.size * factor).rounded()
        guard bounds.width != side else { return }
        bounds = CGRect(x: 0, y: 0, width: side, height: side)
        slot.imageView.frame = bounds
    }

    /// Shows the sighting's sticker, decoded as a thumbnail for `displayScale`;
    /// another person's sticker is ringed.
    func showSticker(_ sticker: StickerSource, displayScale: CGFloat) {
        slot.show(sticker, displayScale: displayScale)
        if case .remote = sticker {
            accessibilityLabel = "Someone else's cat sighting"
        } else {
            accessibilityLabel = "Cat sighting"
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        slot.reset()
    }
}

/// Nearby stickers merged into a group: a fanned stack of up to three of its
/// stickers (distinct cats first, newest in front) with an orange count badge.
final class StickerClusterView: MKAnnotationView {
    static let reuseIdentifier = "stickerCluster"
    /// The full (street-level) size.
    static let size: CGFloat = 64

    /// Set by the map before display; used to decode thumbnails at the right resolution.
    var displayScale: CGFloat = 3

    private let slots = (0..<3).map { _ in StickerSlot() }
    private var shownCount = 0
    private let badge = UIView()
    private let countLabel = UILabel()

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: Self.size, height: Self.size)
        collisionMode = .circle
        displayPriority = .defaultHigh

        for slot in slots {
            addSubview(slot.imageView)
        }

        badge.backgroundColor = .systemOrange
        badge.layer.borderColor = UIColor.white.cgColor
        badge.layer.borderWidth = 2
        addSubview(badge)

        countLabel.textAlignment = .center
        countLabel.textColor = .white
        countLabel.adjustsFontSizeToFitWidth = true
        countLabel.minimumScaleFactor = 0.5
        badge.addSubview(countLabel)

        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.25
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 2)
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    /// Resizes for the map's zoom, like `StickerAnnotationView.setZoomFactor(_:)`.
    func setZoomFactor(_ factor: CGFloat) {
        let side = (Self.size * factor).rounded()
        guard bounds.width != side else { return }
        bounds = CGRect(x: 0, y: 0, width: side, height: side)
        setNeedsLayout()
    }

    /// Shows the current cluster's stickers and count. Safe to call repeatedly.
    func showMembers() {
        let members = (annotation as? MKClusterAnnotation)?.memberAnnotations
            .compactMap { $0 as? SightingAnnotation } ?? []
        let picked = Self.pickStickers(from: members)
        // Back to front: the newest pick is drawn last, on top, in the middle.
        for (index, slot) in slots.enumerated() {
            if index < picked.count {
                slot.show(picked[picked.count - 1 - index].sticker, displayScale: displayScale)
                slot.imageView.isHidden = false
            } else {
                slot.reset()
                slot.imageView.isHidden = true
            }
        }
        shownCount = picked.count

        let count = (annotation as? MKClusterAnnotation)?.memberAnnotations.count ?? 0
        countLabel.text = "\(count)"
        accessibilityLabel = "\(count) cat sightings"
        setNeedsLayout()
    }

    /// Up to three sightings to draw, newest first: one per cat, then (if there
    /// are fewer than three cats) the newest remaining sightings.
    static func pickStickers(from members: [SightingAnnotation]) -> [SightingAnnotation] {
        let newestFirst = members.sorted { $0.capturedAt > $1.capturedAt }
        var picked: [SightingAnnotation] = []
        var cats: Set<UUID> = []
        for member in newestFirst where picked.count < 3 && cats.insert(member.catID).inserted {
            picked.append(member)
        }
        for member in newestFirst where picked.count < 3 && !picked.contains(where: { $0 === member }) {
            picked.append(member)
        }
        return picked
    }

    override func prepareForDisplay() {
        super.prepareForDisplay()
        showMembers()
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        for slot in slots { slot.reset() }
        shownCount = 0
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let side = bounds.width
        let thumb = side * 0.72
        // Horizontal offsets (fractions of the side) and rotations, back to front.
        let layout: [(x: CGFloat, degrees: CGFloat)] = switch shownCount {
        case 3: [(-0.16, -10), (0.16, 10), (0, 0)]
        case 2: [(-0.1, -8), (0.1, 8)]
        default: [(0, 0)]
        }
        for (index, slot) in slots.enumerated() {
            let view = slot.imageView
            view.transform = .identity
            view.bounds = CGRect(x: 0, y: 0, width: thumb, height: thumb)
            if index < layout.count {
                let place = layout[index]
                view.center = CGPoint(x: bounds.midX + place.x * side, y: bounds.midY + side * 0.04)
                view.transform = CGAffineTransform(rotationAngle: place.degrees * .pi / 180)
            }
        }

        let badgeSide = max(16, (side * 0.34).rounded())
        badge.frame = CGRect(x: side - badgeSide * 0.8, y: -badgeSide * 0.2, width: badgeSide, height: badgeSide)
        badge.layer.cornerRadius = badgeSide / 2
        countLabel.frame = badge.bounds.insetBy(dx: 2, dy: 0)
        let fontSize = (badgeSide * 0.55).rounded()
        let base = UIFont.systemFont(ofSize: fontSize, weight: .bold)
        countLabel.font = base.fontDescriptor.withDesign(.rounded)
            .map { UIFont(descriptor: $0, size: fontSize) } ?? base
        bringSubviewToFront(badge)
    }
}
