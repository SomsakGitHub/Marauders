import SwiftUI
import UIKit

/// One page of the feed: a clip, or a photo post when it has photos. `url` is the post's `streamURL` and keys the page.
struct FeedPagerPage: Equatable {
    let url: URL
    var photoURLs: [URL]? = nil

    var isPhotoPage: Bool { !(photoURLs ?? []).isEmpty }
}

struct VerticalPagingFeedScrollView: UIViewRepresentable {
    let pages: [FeedPagerPage]
    @Binding var currentPageIndex: Int
    let engine: FeedPlayerEngine
    var onPageSettled: (Int) -> Void
    var onTap: () -> Void
    /// A double tap, or a further quick tap after one, at a point in the feed. Without it a tap pauses at once.
    var onDoubleTap: ((CGPoint) -> Void)? = nil
    /// Loads the photos of photo pages. Without it a photo page stays black.
    var photos: (any FeedPhotoLoading)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIView(context: Context) -> VerticalFeedPagingView {
        let view = VerticalFeedPagingView()
        view.delegate = context.coordinator
        view.onTap = { [weak coordinator = context.coordinator] in coordinator?.parent.onTap() }
        return view
    }
    func updateUIView(_ view: VerticalFeedPagingView, context: Context) {
        context.coordinator.parent = self
        view.onDoubleTap = onDoubleTap
        view.photoLoader = photos
        view.setPages(pages, scrollToIndex: currentPageIndex)
        view.syncPresentations(engine.presentations)
    }
    final class Coordinator: NSObject, VerticalFeedPagingViewDelegate {
        var parent: VerticalPagingFeedScrollView
        init(parent: VerticalPagingFeedScrollView) { self.parent = parent }
        func pagingViewDidSettle(on index: Int) {
            parent.currentPageIndex = index
            parent.onPageSettled(index)
        }
    }
}

@MainActor
protocol VerticalFeedPagingViewDelegate: AnyObject { func pagingViewDidSettle(on pageIndex: Int) }

/// Each surface stays at its video's content coordinate throughout a drag and snap.
final class VerticalFeedPagingView: UIView {
    weak var delegate: VerticalFeedPagingViewDelegate?
    var onTap: (() -> Void)?
    /// Set to tell double taps from single ones: a single tap then waits a moment before it reaches `onTap`.
    var onDoubleTap: ((CGPoint) -> Void)?
    /// Loads the photos of the photo pages. Without it a photo page has no photo view and stays black.
    var photoLoader: (any FeedPhotoLoading)?
    private var taps = FeedTapSequence()
    /// Readable so that tests await the tap's wait instead of racing its timer.
    private(set) var waitingTap: Task<Void, Never>?
    private let scrollView = UIScrollView()
    private var pages: [FeedPagerPage] = []
    /// The photo views of the photo pages within one of the settled page, keyed by page URL, so that a page keeps its
    /// view (its images and its selected photo) when the pages shift around it.
    private var photoViews: [URL: FeedPhotoPageView] = [:]
    /// True while `setPages` lays out, so that its layout pass does not place photo views by the old settled page.
    private var isSettingPages = false
    private var presentations: [FeedPlayerPresentation] = []
    private var hosts: [Int: FeedPlayerLayerHostView] = [:]
    private var settledIndex = 0
    private var previousSize: CGSize = .zero

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        scrollView.backgroundColor = .black
        scrollView.isPagingEnabled = true
        scrollView.showsVerticalScrollIndicator = false
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.alwaysBounceVertical = true
        scrollView.delegate = self
        addSubview(scrollView)
        let tap = UITapGestureRecognizer(target: self, action: #selector(handleTap(_:)))
        tap.cancelsTouchesInView = false
        scrollView.addGestureRecognizer(tap)
    }
    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// The photo views that exist now, in page order.
    var photoPageViews: [FeedPhotoPageView] {
        pages.compactMap { photoViews[$0.url] }
    }

    func setVideos(_ urls: [URL], scrollToIndex: Int) {
        setPages(urls.map { FeedPagerPage(url: $0) }, scrollToIndex: scrollToIndex)
    }

    func setPages(_ newPages: [FeedPagerPage], scrollToIndex: Int) {
        let changed = pages != newPages
        pages = newPages
        let target = min(max(scrollToIndex, 0), max(newPages.count - 1, 0))
        if changed {
            isSettingPages = true
            setNeedsLayout()
            layoutIfNeeded()
            isSettingPages = false
        }
        if !scrollView.isDragging && !scrollView.isDecelerating, target != settledIndex || changed {
            settledIndex = target
            scrollToSettledPage()
        }
        positionSurfaces()
        updatePhotoPages()
    }
    func syncPresentations(_ newPresentations: [FeedPlayerPresentation]) {
        presentations = newPresentations
        for presentation in newPresentations {
            let host: FeedPlayerLayerHostView
            if let existing = hosts[presentation.id] {
                host = existing
            } else {
                host = FeedPlayerLayerHostView()
                hosts[presentation.id] = host
                scrollView.addSubview(host)
            }
            host.attach(layer: presentation.layer)
        }
        positionSurfaces()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        let resized = bounds.size != previousSize
        previousSize = bounds.size
        scrollView.frame = bounds
        scrollView.contentSize = CGSize(width: bounds.width, height: bounds.height * CGFloat(pages.count))
        if resized && !scrollView.isDragging && !scrollView.isDecelerating { scrollToSettledPage() }
        positionSurfaces()
        if !isSettingPages { updatePhotoPages() }
    }
    private func positionSurfaces() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        for presentation in presentations {
            guard let host = hosts[presentation.id] else { continue }
            guard let url = presentation.url, let index = pages.firstIndex(where: { $0.url == url }) else {
                host.isHidden = true
                continue
            }
            host.isHidden = false
            host.frame = CGRect(x: 0, y: CGFloat(index) * bounds.height, width: bounds.width, height: bounds.height)
        }
    }
    /// Gives each photo page within one of the settled page a photo view at its place, and removes the others.
    private func updatePhotoPages() {
        var desired: [URL: (index: Int, photoURLs: [URL])] = [:]
        if let photoLoader {
            for index in (settledIndex - 1)...(settledIndex + 1) where pages.indices.contains(index) {
                guard let photoURLs = pages[index].photoURLs, !photoURLs.isEmpty else { continue }
                desired[pages[index].url] = (index, photoURLs)
            }
            for (url, page) in desired {
                let view: FeedPhotoPageView
                if let existing = photoViews[url] {
                    view = existing
                } else {
                    view = FeedPhotoPageView()
                    photoViews[url] = view
                    scrollView.addSubview(view)
                }
                // The frame first: the view asks for its photos only once it has a size.
                view.frame = CGRect(
                    x: 0, y: CGFloat(page.index) * bounds.height, width: bounds.width, height: bounds.height)
                view.isSettledPage = page.index == settledIndex
                view.configure(photoURLs: page.photoURLs, loader: photoLoader)
            }
        }
        for (url, view) in photoViews where desired[url] == nil {
            view.removeFromSuperview()
            photoViews[url] = nil
        }
    }
    /// Whether the settled page is a photo post: a single tap on one does nothing.
    private var isOnPhotoPage: Bool {
        pages.indices.contains(settledIndex) && pages[settledIndex].isPhotoPage
    }
    private func scrollToSettledPage() {
        guard bounds.height > 0 else { return }
        let offset = CGPoint(x: 0, y: CGFloat(settledIndex) * bounds.height)
        if scrollView.contentOffset != offset { scrollView.setContentOffset(offset, animated: false) }
    }
    private func settle() {
        guard bounds.height > 0, !pages.isEmpty else { return }
        settledIndex = min(max(Int(round(scrollView.contentOffset.y / bounds.height)), 0), pages.count - 1)
        updatePhotoPages()
        delegate?.pagingViewDidSettle(on: settledIndex)
        // No surface is moved here. Paging only selects which audio/video should play.
    }
    @objc private func handleTap(_ recognizer: UITapGestureRecognizer) {
        handleTap(at: recognizer.location(in: self), time: CACurrentMediaTime())
    }

    func handleTap(at point: CGPoint, time: TimeInterval) {
        guard let onDoubleTap else {
            if !isOnPhotoPage { onTap?() }
            return
        }
        waitingTap?.cancel()
        waitingTap = nil
        switch taps.tap(at: time) {
        case .heart:
            onDoubleTap(point)
        case .waitForSecondTap:
            waitingTap = Task { [weak self] in
                try? await Task.sleep(for: .seconds(FeedTapSequence.doubleTapInterval))
                guard !Task.isCancelled, let self else { return }
                waitingTap = nil
                if !isOnPhotoPage { onTap?() }
            }
        }
    }
}

extension VerticalFeedPagingView: UIScrollViewDelegate {
    func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        // A swipe starts the taps afresh: a tap still waiting for a second one does not pause the clip being swiped
        // away from, and bolts do not run on into the next clip.
        waitingTap?.cancel()
        waitingTap = nil
        taps = FeedTapSequence()
    }
    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { settle() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { settle() }
    }
}
