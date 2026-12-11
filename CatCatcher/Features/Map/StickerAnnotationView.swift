import MapKit
import UIKit

/// A sighting on an `MKMapView`. The coordinate is KVO-observable so a moved
/// pin updates in place instead of being removed and re-added.
final class SightingAnnotation: NSObject, MKAnnotation {
    let id: UUID
    let stickerFilename: String
    @objc dynamic var coordinate: CLLocationCoordinate2D

    init(pin: MapPin) {
        id = pin.id
        stickerFilename = pin.stickerFilename
        coordinate = pin.coordinate
    }
}

/// Draws a sighting as its own sticker: aspect-fit in 56 pt, with a soft shadow.
final class StickerAnnotationView: MKAnnotationView {
    static let reuseIdentifier = "sticker"
    static let size: CGFloat = 56

    private let imageView = UIImageView()
    private var loadTask: Task<Void, Never>?
    private var filename: String?

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: Self.size, height: Self.size)
        clusteringIdentifier = "cat"
        collisionMode = .circle
        imageView.frame = bounds
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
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

    /// Shows `filename`'s sticker, decoded as a thumbnail for `displayScale`.
    func showSticker(_ filename: String, displayScale: CGFloat) {
        guard filename != self.filename else { return }
        self.filename = filename
        loadTask?.cancel()

        let maxPixelSize = Int((Self.size * displayScale).rounded(.up))
        if let cached = StickerImageCache.shared.cachedThumbnail(filename, maxPixelSize: maxPixelSize) {
            show(cached, scale: displayScale)
            return
        }
        showPlaceholder()
        loadTask = Task { [weak self] in
            let image = await StickerImageCache.shared.thumbnail(
                named: filename, maxPixelSize: maxPixelSize, images: ImageStore.shared
            )
            guard let self, !Task.isCancelled, self.filename == filename, let image else { return }
            self.show(image, scale: displayScale)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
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

/// Nearby stickers merged into one warm orange badge with their count.
final class StickerClusterView: MKAnnotationView {
    static let reuseIdentifier = "stickerCluster"
    private static let size: CGFloat = 44

    private let countLabel = UILabel()

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: Self.size, height: Self.size)
        collisionMode = .circle
        displayPriority = .defaultHigh

        let badge = UIView(frame: bounds)
        badge.backgroundColor = .systemOrange
        badge.layer.cornerRadius = Self.size / 2
        badge.layer.borderColor = UIColor.white.cgColor
        badge.layer.borderWidth = 3
        addSubview(badge)

        countLabel.frame = bounds
        countLabel.textAlignment = .center
        countLabel.textColor = .white
        countLabel.adjustsFontSizeToFitWidth = true
        countLabel.minimumScaleFactor = 0.6
        let base = UIFont.systemFont(ofSize: 17, weight: .bold)
        countLabel.font = base.fontDescriptor.withDesign(.rounded)
            .map { UIFont(descriptor: $0, size: 17) } ?? base
        addSubview(countLabel)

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

    override func prepareForDisplay() {
        super.prepareForDisplay()
        let count = (annotation as? MKClusterAnnotation)?.memberAnnotations.count ?? 0
        countLabel.text = "\(count)"
        accessibilityLabel = "\(count) cat sightings"
    }
}
