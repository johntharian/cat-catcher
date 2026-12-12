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

    init(pin: MapPin) {
        id = pin.id
        catID = pin.catID
        stickerFilename = pin.stickerFilename
        capturedAt = pin.capturedAt
        coordinate = pin.coordinate
    }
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
/// the view has moved on to another sticker (or been reused).
@MainActor
private final class StickerSlot {
    let imageView = UIImageView()
    private(set) var filename: String?
    private var loadTask: Task<Void, Never>?

    init() {
        imageView.contentMode = .scaleAspectFit
    }

    func show(_ filename: String, displayScale: CGFloat) {
        guard filename != self.filename else { return }
        self.filename = filename
        loadTask?.cancel()

        let maxPixelSize = StickerAnnotationView.thumbnailPixelSize(displayScale: displayScale)
        if let cached = StickerImageCache.shared.cached(filename, maxPixelSize: maxPixelSize) {
            show(cached, scale: displayScale)
            return
        }
        showPlaceholder()
        loadTask = Task { [weak self] in
            let image = await StickerImageCache.shared.image(
                named: filename, maxPixelSize: maxPixelSize, images: ImageStore.shared
            )
            guard let self, !Task.isCancelled, self.filename == filename, let image else { return }
            self.show(image, scale: displayScale)
        }
    }

    func reset() {
        loadTask?.cancel()
        loadTask = nil
        filename = nil
        imageView.image = nil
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

    /// Shows `filename`'s sticker, decoded as a thumbnail for `displayScale`.
    func showSticker(_ filename: String, displayScale: CGFloat) {
        slot.show(filename, displayScale: displayScale)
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
                slot.show(picked[picked.count - 1 - index].stickerFilename, displayScale: displayScale)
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
