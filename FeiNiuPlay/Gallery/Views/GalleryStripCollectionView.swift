import SwiftUI
import UIKit

/// Pure UIKit `UICollectionView` vertical strip reader for locked 120Hz ProMotion scrolling.
/// Eliminates SwiftUI `LazyVStack` dynamic-height layout thrashing and gesture-state re-renders.
struct GalleryStripCollectionView: UIViewRepresentable {
    let volumeID: String
    let images: [GalleryImage]
    let authHeaders: [String: String]
    let seamlessStrip: Bool
    let showDateDividers: Bool
    let nextVolume: GalleryVolume?
    let initialIndex: Int
    let jumpRequest: (index: Int, token: Int)?

    let onVisibleIndexChanged: (Int) -> Void
    let onSingleTap: () -> Void
    let onLongPressManage: (Int) -> Void
    let onNextVolume: (GalleryVolume) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeUIView(context: Context) -> UICollectionView {
        let layout = UICollectionViewFlowLayout()
        layout.scrollDirection = .vertical
        layout.minimumLineSpacing = seamlessStrip ? 0 : 4
        layout.minimumInteritemSpacing = 0

        let cv = UICollectionView(frame: .zero, collectionViewLayout: layout)
        cv.backgroundColor = .black
        cv.alwaysBounceVertical = true
        cv.showsVerticalScrollIndicator = false
        cv.contentInsetAdjustmentBehavior = .never
        cv.contentInset = UIEdgeInsets(top: seamlessStrip ? 0 : 56, left: 0, bottom: 120, right: 0)
        cv.register(StripImageCell.self, forCellWithReuseIdentifier: StripImageCell.reuseID)
        cv.register(StripFooterCell.self, forCellWithReuseIdentifier: StripFooterCell.reuseID)
        cv.dataSource = context.coordinator
        cv.delegate = context.coordinator
        cv.prefetchDataSource = context.coordinator

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        tap.cancelsTouchesInView = false
        cv.addGestureRecognizer(tap)

        let lp = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleLongPress(_:)))
        lp.minimumPressDuration = 0.45
        lp.allowableMovement = 20
        cv.addGestureRecognizer(lp)
        tap.require(toFail: lp)

        context.coordinator.collectionView = cv
        return cv
    }

    func updateUIView(_ uiView: UICollectionView, context: Context) {
        let coord = context.coordinator
        let oldVolume = coord.parent.volumeID
        let oldCount = coord.parent.images.count
        let oldSeamless = coord.parent.seamlessStrip
        let oldDates = coord.parent.showDateDividers

        coord.parent = self

        if let layout = uiView.collectionViewLayout as? UICollectionViewFlowLayout {
            let desiredSpacing: CGFloat = seamlessStrip ? 0 : 4
            if layout.minimumLineSpacing != desiredSpacing {
                layout.minimumLineSpacing = desiredSpacing
                uiView.contentInset = UIEdgeInsets(top: seamlessStrip ? 0 : 56, left: 0, bottom: 120, right: 0)
                layout.invalidateLayout()
            }
        }

        if oldVolume != volumeID || oldCount != images.count || oldDates != showDateDividers || oldSeamless != seamlessStrip {
            coord.didScrollInitial = false
            uiView.reloadData()
        }

        if !coord.didScrollInitial && !images.isEmpty && uiView.bounds.width > 0 {
            coord.didScrollInitial = true
            let clamped = max(0, min(initialIndex, images.count - 1))
            if clamped > 0 {
                DispatchQueue.main.async {
                    uiView.scrollToItem(at: IndexPath(item: clamped, section: 0), at: .top, animated: false)
                }
            }
        }

        if let req = jumpRequest, req.token != coord.lastJumpToken, !images.isEmpty {
            coord.lastJumpToken = req.token
            let clamped = max(0, min(req.index, images.count - 1))
            uiView.scrollToItem(at: IndexPath(item: clamped, section: 0), at: .top, animated: false)
        }
    }

    final class Coordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegateFlowLayout, UICollectionViewDataSourcePrefetching {
        var parent: GalleryStripCollectionView
        weak var collectionView: UICollectionView?
        var didScrollInitial = false
        var lastJumpToken: Int = -1
        private var lastReportedIndex: Int = -1
        private var pendingLayoutInvalidation = false
        private var activePrefetchTasks: [IndexPath: Task<Void, Never>] = [:]

        init(parent: GalleryStripCollectionView) {
            self.parent = parent
        }

        func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
            parent.images.isEmpty ? 0 : parent.images.count + 1
        }

        func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
            if indexPath.item >= parent.images.count {
                let cell = collectionView.dequeueReusableCell(withReuseIdentifier: StripFooterCell.reuseID, for: indexPath) as! StripFooterCell
                cell.configure(nextVolume: parent.nextVolume)
                return cell
            }

            let cell = collectionView.dequeueReusableCell(withReuseIdentifier: StripImageCell.reuseID, for: indexPath) as! StripImageCell
            let img = parent.images[indexPath.item]
            var dateBadge: String? = nil
            if parent.showDateDividers, let d = img.dateLabel {
                if indexPath.item == 0 || parent.images[indexPath.item - 1].dateLabel != d {
                    dateBadge = d
                }
            }
            cell.configure(
                url: img.imageURL,
                authHeaders: parent.authHeaders,
                dateBadge: dateBadge
            ) { [weak self, weak collectionView] in
                guard let self, let collectionView else { return }
                if collectionView.isDragging || collectionView.isDecelerating {
                    self.pendingLayoutInvalidation = true
                } else {
                    UIView.performWithoutAnimation {
                        collectionView.collectionViewLayout.invalidateLayout()
                    }
                }
            }
            prefetchAhead(from: indexPath.item)
            return cell
        }

        private func prefetchAhead(from index: Int) {
            let headers = parent.authHeaders
            let upper = min(parent.images.count, index + 6)
            guard index + 1 < upper else { return }
            for i in (index + 1)..<upper {
                let ip = IndexPath(item: i, section: 0)
                let url = parent.images[i].imageURL
                if GalleryImagePipeline.shared.cachedPage(for: url) != nil || activePrefetchTasks[ip] != nil {
                    continue
                }
                activePrefetchTasks[ip] = Task.detached(priority: .utility) {
                    _ = await GalleryImagePipeline.shared.loadFullPageInMemory(url: url, authHeaders: headers, maxPixelSize: 1440)
                }
            }
        }

        func collectionView(
            _ collectionView: UICollectionView,
            layout collectionViewLayout: UICollectionViewLayout,
            sizeForItemAt indexPath: IndexPath
        ) -> CGSize {
            let width = max(1, collectionView.bounds.width)
            if indexPath.item >= parent.images.count {
                return CGSize(width: width, height: 140)
            }
            let img = parent.images[indexPath.item]
            let ratio = GalleryImagePipeline.shared.cachedAspectRatio(for: img.imageURL) ?? 0.72
            let height = max(120, floor(width / max(0.2, ratio)))
            return CGSize(width: width, height: height)
        }

        func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
            if indexPath.item >= parent.images.count, let nv = parent.nextVolume {
                parent.onNextVolume(nv)
            }
        }

        func collectionView(_ collectionView: UICollectionView, prefetchItemsAt indexPaths: [IndexPath]) {
            let headers = parent.authHeaders
            for ip in indexPaths where ip.item < parent.images.count {
                let url = parent.images[ip.item].imageURL
                if GalleryImagePipeline.shared.cachedPage(for: url) != nil { continue }
                activePrefetchTasks[ip]?.cancel()
                activePrefetchTasks[ip] = Task.detached(priority: .utility) {
                    _ = await GalleryImagePipeline.shared.loadFullPageInMemory(url: url, authHeaders: headers, maxPixelSize: 1440)
                }
            }
        }

        func collectionView(_ collectionView: UICollectionView, cancelPrefetchingForItemsAt indexPaths: [IndexPath]) {
            for ip in indexPaths {
                activePrefetchTasks[ip]?.cancel()
                activePrefetchTasks.removeValue(forKey: ip)
            }
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            // Intentionally avoid firing SwiftUI state updates mid-scroll so 120Hz ProMotion stays locked.
        }

        func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) {
            flushPendingLayoutIfNeeded()
            reportTopVisibleIndex()
        }

        func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
            if !decelerate {
                flushPendingLayoutIfNeeded()
                reportTopVisibleIndex()
            }
        }

        func scrollViewDidScrollToTop(_ scrollView: UIScrollView) {
            flushPendingLayoutIfNeeded()
            reportTopVisibleIndex()
        }

        private func flushPendingLayoutIfNeeded() {
            guard pendingLayoutInvalidation, let cv = collectionView else { return }
            pendingLayoutInvalidation = false
            UIView.performWithoutAnimation {
                cv.collectionViewLayout.invalidateLayout()
            }
        }

        private func reportTopVisibleIndex() {
            guard let cv = collectionView else { return }
            let topY = cv.contentOffset.y + 60
            let visible = cv.indexPathsForVisibleItems
                .filter { $0.item < parent.images.count }
                .sorted { $0.item < $1.item }
            let target = visible.first { ip in
                guard let attrs = cv.layoutAttributesForItem(at: ip) else { return false }
                return attrs.frame.maxY > topY
            } ?? visible.first
            if let item = target?.item, item != lastReportedIndex {
                lastReportedIndex = item
                parent.onVisibleIndexChanged(item)
            }
        }

        @objc func handleTap(_ tap: UITapGestureRecognizer) {
            guard let cv = collectionView else { return }
            let pt = tap.location(in: cv)
            if let ip = cv.indexPathForItem(at: pt), ip.item >= parent.images.count, let nv = parent.nextVolume {
                parent.onNextVolume(nv)
                return
            }
            parent.onSingleTap()
        }

        @objc func handleLongPress(_ lp: UILongPressGestureRecognizer) {
            guard lp.state == .began, let cv = collectionView else { return }
            let pt = lp.location(in: cv)
            let idx = cv.indexPathForItem(at: pt)?.item ?? max(0, lastReportedIndex)
            let clamped = max(0, min(idx, max(0, parent.images.count - 1)))
            parent.onLongPressManage(clamped)
        }
    }
}

private final class StripImageCell: UICollectionViewCell {
    static let reuseID = "StripImageCell"

    private let imageView = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)
    private let dateLabel = UILabel()
    private var loadTask: Task<Void, Never>?
    private var currentURL: URL?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = true
        contentView.isOpaque = true
        contentView.backgroundColor = .black

        imageView.isOpaque = true
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.backgroundColor = .black
        imageView.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(imageView)

        spinner.color = UIColor.white.withAlphaComponent(0.7)
        spinner.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(spinner)

        dateLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        dateLabel.textColor = .systemCyan
        dateLabel.backgroundColor = UIColor.black.withAlphaComponent(0.68)
        dateLabel.layer.cornerRadius = 10
        dateLabel.layer.masksToBounds = true
        dateLabel.textAlignment = .center
        dateLabel.translatesAutoresizingMaskIntoConstraints = false
        dateLabel.isHidden = true
        contentView.addSubview(dateLabel)

        NSLayoutConstraint.activate([
            imageView.topAnchor.constraint(equalTo: contentView.topAnchor),
            imageView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            imageView.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            imageView.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),

            spinner.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),

            dateLabel.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
            dateLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 12),
            dateLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 82),
            dateLabel.heightAnchor.constraint(equalToConstant: 22),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        currentURL = nil
        imageView.image = nil
        spinner.stopAnimating()
        dateLabel.isHidden = true
    }

    func configure(
        url: URL,
        authHeaders: [String: String],
        dateBadge: String?,
        onRatioDiscovered: @escaping () -> Void
    ) {
        currentURL = url
        if let dateBadge {
            dateLabel.text = "  \(dateBadge)  "
            dateLabel.isHidden = false
        } else {
            dateLabel.isHidden = true
        }

        if let cached = GalleryImagePipeline.shared.cachedPage(for: url, maxPixelSize: 1440) {
            imageView.image = cached
            spinner.stopAnimating()
            return
        }

        imageView.image = nil
        spinner.startAnimating()
        let hadRatio = GalleryImagePipeline.shared.cachedAspectRatio(for: url) != nil

        loadTask = Task { @MainActor [weak self] in
            let loaded = await GalleryImagePipeline.shared.loadFullPageInMemory(url: url, authHeaders: authHeaders, maxPixelSize: 1440)
            guard let self, !Task.isCancelled, self.currentURL == url else { return }
            self.spinner.stopAnimating()
            if let loaded {
                self.imageView.image = loaded
                if !hadRatio {
                    onRatioDiscovered()
                }
            }
        }
    }
}

private final class StripFooterCell: UICollectionViewCell {
    static let reuseID = "StripFooterCell"
    private let titleLabel = UILabel()
    private let subLabel = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.backgroundColor = .black

        let card = UIView()
        card.backgroundColor = UIColor.white.withAlphaComponent(0.10)
        card.layer.cornerRadius = 16
        card.layer.borderWidth = 1
        card.layer.borderColor = UIColor.white.withAlphaComponent(0.2).cgColor
        card.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(card)

        titleLabel.font = .systemFont(ofSize: 16, weight: .bold)
        titleLabel.textColor = .white
        titleLabel.textAlignment = .center

        subLabel.font = .systemFont(ofSize: 12, weight: .medium)
        subLabel.textColor = UIColor.white.withAlphaComponent(0.72)
        subLabel.textAlignment = .center

        let stack = UIStackView(arrangedSubviews: [titleLabel, subLabel])
        stack.axis = .vertical
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(stack)

        NSLayoutConstraint.activate([
            card.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 18),
            card.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -18),
            card.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 20),
            card.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -20),

            stack.centerXAnchor.constraint(equalTo: card.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: card.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: card.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: card.trailingAnchor, constant: -12),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(nextVolume: GalleryVolume?) {
        if let nv = nextVolume {
            titleLabel.text = "本卷已浏览完毕"
            subLabel.text = "点击无缝进入下一卷：\(nv.name)（\(nv.imageCount) 张）"
        } else {
            titleLabel.text = "已是最后一卷"
            subLabel.text = "该画师所有分卷已浏览完毕"
        }
    }
}
