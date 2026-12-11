//
//  FeedPhotoPageView.swift
//  Marauders
//

import UIKit

/// Which photos of a post hold a decoded image.
enum FeedPhotoWindow {
    /// The photos of a post that hold a decoded image: the one on screen, and on the settled page of the feed the one
    /// either side of it too. `selected` is clamped into `0..<count`; no photos gives an empty set.
    static func indexes(selected: Int, count: Int, isSettledPage: Bool) -> Set<Int> {
        guard count > 0 else { return [] }
        let selected = min(max(selected, 0), count - 1)
        guard isSettledPage else { return [selected] }
        return Set(max(0, selected - 1)...min(count - 1, selected + 1))
    }
}

/// The photos of one photo post as a horizontal paging slideshow: each photo fit on black (nothing cropped), page dots
/// under them, and a retry on a photo that failed to load. Only the photos of `FeedPhotoWindow` hold a decoded image;
/// the others are dropped as soon as they leave it. The feed's pager and the full-screen photo viewer host it.
///
/// It takes no taps of its own (the host's recognizer sees them); only the scroll view's swipe and the retry button act.
@MainActor
final class FeedPhotoPageView: UIView, UIScrollViewDelegate {
    /// The long side, in pixels, past which a photo is never decoded, whatever the screen.
    private static let maxPhotoPixels: CGFloat = 2048

    /// The gap between the page dots and the bottom of the safe area.
    static let dotsBottomMargin: CGFloat = 12

    /// The most space the page dots take above the bottom of the safe area: the margin under them and their row at the
    /// largest text size. The row is the page control's own fitting height, which grows with the text size (about 25.7
    /// pt at the default size, 28 pt at the largest, measured on the iOS 27.2 simulator; `FeedPhotoPageViewTests` checks
    /// the row of the size it runs at). A host that draws over the bottom of the slideshow, such as the photo viewer's
    /// bar, ends above it.
    static let dotsSpaceAboveSafeArea: CGFloat = dotsBottomMargin + 28

    /// One photo's page in the scroll view.
    private struct Page {
        let container: UIView
        let imageView: UIImageView
        let spinner: UIActivityIndicatorView
        let failure: UIStackView
        let message: UILabel
        let retryButton: UIButton
    }

    /// A load in flight: the URL it asked for and a token, so that an answer is applied only by the load that is
    /// still the current one for its photo.
    private struct Load {
        let url: URL
        let token: UUID
        let task: Task<Void, Never>
    }

    private let scrollView = UIScrollView()
    private let pageControl = UIPageControl()
    private let slideshow: FeedPhotoSlideshowElement
    private var pages: [Page] = []
    private var photoURLs: [URL] = []
    private var loader: (any FeedPhotoLoading)?
    private var images: [Int: UIImage] = [:]
    private var failed: Set<Int> = []
    private var loads: [Int: Load] = [:]
    /// The task of every load that has not ended yet, cancelled ones included, by its load's token. A task removes its
    /// own entry when its answer comes back, so the page never keeps more handles than it has loads in flight.
    private var inFlight: [UUID: Task<Void, Never>] = [:]
    private var laidOutSize: CGSize = .zero

    /// Whether this is the settled page of the feed: only then do the photos either side of the selected one load.
    var isSettledPage = false {
        didSet {
            guard isSettledPage != oldValue else { return }
            updateLoads()
        }
    }

    private(set) var selectedIndex = 0

    /// Says a result to VoiceOver without moving its focus: the failure of the photo on screen. The tests hand in a
    /// recorder.
    var announce: (String) -> Void = { message in
        UIAccessibility.post(notification: .announcement, argument: message)
    }

    /// What a photo that failed to load says, on its page and to VoiceOver.
    private static var failureText: String { String(localized: "Couldn’t load this photo") }

    /// The photos holding an image now.
    var loadedIndexes: Set<Int> { Set(images.keys) }

    /// The photos showing the retry.
    var failedIndexes: Set<Int> { failed }

    /// How many load tasks the page still keeps a handle to: the ones whose answer has not come back.
    var trackedLoadCount: Int { inFlight.count }

    /// False for a single photo: there is nowhere to go.
    var showsDots: Bool { photoURLs.count >= 2 }

    /// The one accessibility element of the slideshow: it says which photo is on screen and moves by swipe up or down.
    /// It is transparent and passes every touch through.
    let slideshowElement: UIView

    /// The identifier of `slideshowElement`: "feed.photos" until a host sets another ("viewer.photos").
    var slideshowIdentifier: String {
        get { slideshow.accessibilityIdentifier ?? "" }
        set { slideshow.accessibilityIdentifier = newValue }
    }

    override init(frame: CGRect) {
        let slideshow = FeedPhotoSlideshowElement()
        self.slideshow = slideshow
        slideshowElement = slideshow
        super.init(frame: frame)
        backgroundColor = .black
        clipsToBounds = true

        scrollView.delegate = self
        scrollView.isPagingEnabled = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.isDirectionalLockEnabled = true
        scrollView.alwaysBounceVertical = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.scrollsToTop = false
        scrollView.backgroundColor = .black
        addSubview(scrollView)

        // The slideshow element carries the position, so the dots are only looks.
        pageControl.isUserInteractionEnabled = false
        pageControl.isAccessibilityElement = false
        pageControl.accessibilityElementsHidden = true
        pageControl.hidesForSinglePage = true
        pageControl.currentPageIndicatorTintColor = .white
        pageControl.pageIndicatorTintColor = UIColor.white.withAlphaComponent(0.45)
        addSubview(pageControl)

        slideshow.accessibilityIdentifier = "feed.photos"
        slideshow.accessibilityLabel = String(localized: "Photos")
        slideshow.onIncrement = { [weak self] in
            guard let self else { return }
            self.select(self.selectedIndex + 1, animated: true)
        }
        slideshow.onDecrement = { [weak self] in
            guard let self else { return }
            self.select(self.selectedIndex - 1, animated: true)
        }
        addSubview(slideshow)

        updateSelectionDisplay()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - Content

    /// Shows the photos of a post. The same URLs again keep the images, the loads in flight and the selection.
    func configure(photoURLs: [URL], loader: any FeedPhotoLoading) {
        self.loader = loader
        guard photoURLs != self.photoURLs else {
            updateLoads()
            return
        }
        for load in loads.values {
            load.task.cancel()
        }
        loads = [:]
        images = [:]
        failed = []
        selectedIndex = 0
        self.photoURLs = photoURLs

        for page in pages {
            page.container.removeFromSuperview()
        }
        pages = photoURLs.indices.map { makePage(index: $0) }
        for page in pages {
            scrollView.addSubview(page.container)
        }
        scrollView.bounces = photoURLs.count > 1
        pageControl.numberOfPages = photoURLs.count
        layoutPages()
        scrollView.contentOffset = .zero
        updateSelectionDisplay()
        updateLoads()
        for index in pages.indices {
            refreshPage(index)
        }
    }

    /// Selects a photo at once, then scrolls to it.
    func select(_ index: Int, animated: Bool) {
        guard !photoURLs.isEmpty else { return }
        let index = min(max(index, 0), photoURLs.count - 1)
        if index != selectedIndex {
            selectedIndex = index
            updateSelectionDisplay()
            updateLoads()
        }
        let target = CGPoint(x: CGFloat(index) * scrollView.bounds.width, y: 0)
        if scrollView.contentOffset != target {
            scrollView.setContentOffset(target, animated: animated)
        }
    }

    /// What the retry button does: asks for the photo again if it is still one that should hold an image.
    func retry(_ index: Int) {
        guard failed.remove(index) != nil else { return }
        updateLoads()
        if pages.indices.contains(index) { refreshPage(index) }
    }

    /// Returns when every load started so far has finished, including the ones started while it waits. It only reads
    /// the loads in flight, so two callers may wait at once.
    func settleLoads() async {
        while let task = inFlight.values.first {
            await task.value
        }
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let sizeChanged = bounds.size != laidOutSize
        laidOutSize = bounds.size
        scrollView.frame = bounds
        slideshow.frame = bounds
        layoutPages()

        let dotsSize = pageControl.sizeThatFits(bounds.size)
        pageControl.frame = CGRect(
            x: 0, y: bounds.height - safeAreaInsets.bottom - Self.dotsBottomMargin - dotsSize.height,
            width: bounds.width, height: dotsSize.height)

        if sizeChanged {
            // A resize keeps the selected photo on screen, and a first real size starts the loads.
            scrollView.contentOffset = CGPoint(x: CGFloat(selectedIndex) * bounds.width, y: 0)
            updateLoads()
        }
    }

    private func layoutPages() {
        let size = scrollView.bounds.size
        for (index, page) in pages.enumerated() {
            page.container.frame = CGRect(x: CGFloat(index) * size.width, y: 0, width: size.width, height: size.height)
        }
        scrollView.contentSize = CGSize(width: size.width * CGFloat(pages.count), height: size.height)
    }

    private func makePage(index: Int) -> Page {
        let container = UIView()
        container.backgroundColor = .black

        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.isAccessibilityElement = false
        imageView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(imageView)

        let spinner = UIActivityIndicatorView(style: .large)
        spinner.color = .white
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(spinner)

        let message = UILabel()
        message.text = Self.failureText
        message.textColor = .white
        message.font = UIFont.preferredFont(forTextStyle: .body)
        message.adjustsFontForContentSizeCategory = true
        message.numberOfLines = 0
        message.textAlignment = .center

        var configuration = UIButton.Configuration.filled()
        configuration.title = String(localized: "Try Again")
        configuration.baseBackgroundColor = .white
        configuration.baseForegroundColor = .black
        configuration.cornerStyle = .capsule
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = UIFont.preferredFont(forTextStyle: .headline)
            return attributes
        }
        let retryButton = UIButton(
            configuration: configuration,
            primaryAction: UIAction { [weak self] _ in self?.retry(index) })
        retryButton.accessibilityIdentifier = "feed.photoRetry"
        retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true

        let failure = UIStackView(arrangedSubviews: [message, retryButton])
        failure.axis = .vertical
        failure.alignment = .center
        failure.spacing = 12
        failure.isHidden = true
        failure.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(failure)

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            imageView.topAnchor.constraint(equalTo: container.topAnchor),
            imageView.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            spinner.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            failure.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            failure.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            failure.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 24),
            failure.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -24),
        ])
        return Page(
            container: container, imageView: imageView, spinner: spinner, failure: failure, message: message,
            retryButton: retryButton)
    }

    // MARK: - Selection

    /// The selection follows the scroll offset when a drag or a scripted scroll ends.
    private func followScrollOffset() {
        let width = scrollView.bounds.width
        guard width > 0, !photoURLs.isEmpty else { return }
        let index = min(max(Int((scrollView.contentOffset.x / width).rounded()), 0), photoURLs.count - 1)
        guard index != selectedIndex else { return }
        selectedIndex = index
        updateSelectionDisplay()
        updateLoads()
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
        followScrollOffset()
    }

    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { followScrollOffset() }
    }

    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) {
        followScrollOffset()
    }

    private func updateSelectionDisplay() {
        pageControl.currentPage = selectedIndex
        pageControl.isHidden = !showsDots
        slideshow.accessibilityValue =
            photoURLs.isEmpty ? nil : String(localized: "Photo \(selectedIndex + 1) of \(photoURLs.count)")
        updateAccessibilityElements()
    }

    /// The slideshow, and the retry of the photo on screen when it failed: the photos off screen are not read.
    private func updateAccessibilityElements() {
        var elements: [Any] = [slideshow]
        if failed.contains(selectedIndex), pages.indices.contains(selectedIndex) {
            elements.append(pages[selectedIndex].message)
            elements.append(pages[selectedIndex].retryButton)
        }
        accessibilityElements = elements
    }

    // MARK: - Loading

    /// Starts the loads of the photos in the window that have neither an image nor a failure, and drops the images,
    /// failures and loads of the photos that left it. Nothing is asked for before the view has a real size: the loader
    /// refuses a size below one pixel, and that refusal would show as a failure.
    private func updateLoads() {
        let window = FeedPhotoWindow.indexes(
            selected: selectedIndex, count: photoURLs.count, isSettledPage: isSettledPage)
        for (index, load) in loads where !window.contains(index) {
            load.task.cancel()
            loads[index] = nil
            refreshPage(index)
        }
        for index in images.keys where !window.contains(index) {
            images[index] = nil
            refreshPage(index)
        }
        for index in failed where !window.contains(index) {
            failed.remove(index)
            refreshPage(index)
        }
        guard let loader, bounds.width > 0, bounds.height > 0 else { return }
        let scale = max(traitCollection.displayScale, 1)
        let maxPixelSize = min(Self.maxPhotoPixels, max(bounds.width, bounds.height) * scale)
        for index in window.sorted()
        where images[index] == nil && loads[index] == nil && !failed.contains(index) {
            start(index, loader: loader, maxPixelSize: maxPixelSize)
        }
        updateAccessibilityElements()
    }

    /// One task per photo. It holds the view weakly, so it ends by itself when the view goes away.
    private func start(_ index: Int, loader: any FeedPhotoLoading, maxPixelSize: CGFloat) {
        let url = photoURLs[index]
        let token = UUID()
        let task = Task { [weak self] in
            let image = await loader.photo(at: url, maxPixelSize: maxPixelSize)
            // The load has ended, whether or not its answer is still wanted: forget its handle first.
            self?.inFlight[token] = nil
            guard !Task.isCancelled else { return }
            self?.finish(index, url: url, token: token, image: image)
        }
        loads[index] = Load(url: url, token: token, task: task)
        inFlight[token] = task
        refreshPage(index)
    }

    /// Applies an answer only if its load is still the current one for that photo, so the photo is still in the window
    /// and its URL is still the one asked for.
    private func finish(_ index: Int, url: URL, token: UUID, image: UIImage?) {
        guard let load = loads[index], load.token == token, load.url == url,
            photoURLs.indices.contains(index), photoURLs[index] == url
        else { return }
        loads[index] = nil
        if let image {
            images[index] = image
        } else {
            failed.insert(index)
        }
        refreshPage(index)
        updateAccessibilityElements()
        // The failure of the photo on screen is a result VoiceOver says (an announcement, so its focus stays where it
        // is); a photo off screen, or any photo of a feed page next to the settled one, says nothing: its retry is read
        // once it is on screen.
        if image == nil, index == selectedIndex, isSettledPage {
            announce(Self.failureText)
        }
    }

    private func refreshPage(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        let page = pages[index]
        page.imageView.image = images[index]
        if loads[index] != nil {
            page.spinner.startAnimating()
        } else {
            page.spinner.stopAnimating()
        }
        page.failure.isHidden = !failed.contains(index)
    }
}

/// The slideshow's accessibility element: adjustable, and transparent to touches so the scroll view under it and the
/// host's recognizers see them.
private final class FeedPhotoSlideshowElement: UIView {
    var onIncrement: (() -> Void)?
    var onDecrement: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isAccessibilityElement = true
        accessibilityTraits = .adjustable
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        nil
    }

    override func accessibilityIncrement() {
        onIncrement?()
    }

    override func accessibilityDecrement() {
        onDecrement?()
    }
}
