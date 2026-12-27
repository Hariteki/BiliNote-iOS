import SwiftUI

struct NotePhoto: View {
    let item: NoteScreenshot
    var fullScreen = false
    @State private var image: UIImage?
    @State private var missing = false

    var body: some View {
        Group {
            if let image {
                if fullScreen {
                    ZoomPhoto(image: image, label: item.label)
                } else {
                    Image(uiImage: image).resizable().scaledToFit().accessibilityLabel(item.label)
                }
            } else if missing {
                ContentUnavailableView("截图不可用", systemImage: "photo")
            } else {
                ProgressView("正在读取截图")
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: item.url) {
            guard image == nil else { return }
            let data = await Self.load(item.url)
            guard !Task.isCancelled else { return }
            image = data.flatMap { UIImage(data: $0) }
            missing = image == nil
        }
    }

    private static nonisolated func load(_ url: URL) async -> Data? {
        try? Data(contentsOf: url, options: .mappedIfSafe)
    }
}

struct NoteGallery: View {
    let items: [NoteScreenshot]
    @State var selected: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            TabView(selection: $selected) {
                ForEach(items) { item in
                    NotePhoto(item: item, fullScreen: true)
                        .tag(item.id)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: items.count > 1 ? .automatic : .never))
            .navigationTitle(items.first(where: { $0.id == selected })?.label ?? "原片截图")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭", systemImage: "xmark") { dismiss() }
                }
                if let item = items.first(where: { $0.id == selected }) {
                    ToolbarItem(placement: .topBarTrailing) { ShareLink(item: item.url) }
                }
            }
        }
    }
}

/// 图片与滚动区初始大小相同，UIScrollView 在放大后才接管拖动，正常倍率时保留左右翻页。
private struct ZoomPhoto: UIViewRepresentable {
    let image: UIImage
    let label: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeUIView(context: Context) -> PhotoScrollView {
        let view = PhotoScrollView()
        view.photo.image = image
        view.photo.accessibilityLabel = label
        return view
    }

    func updateUIView(_ view: PhotoScrollView, context: Context) {
        view.reduceMotion = reduceMotion
    }

    final class PhotoScrollView: UIScrollView, UIScrollViewDelegate {
        let photo = UIImageView()
        var reduceMotion = false
        private var lastSize: CGSize = .zero

        init() {
            super.init(frame: .zero)
            delegate = self
            maximumZoomScale = 5
            showsHorizontalScrollIndicator = false
            showsVerticalScrollIndicator = false
            contentInsetAdjustmentBehavior = .never
            photo.contentMode = .scaleAspectFit
            photo.isAccessibilityElement = true
            addSubview(photo)
            let tap = UITapGestureRecognizer(target: self, action: #selector(doubleTap(_:)))
            tap.numberOfTapsRequired = 2
            addGestureRecognizer(tap)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            guard bounds.size != lastSize else { return }
            lastSize = bounds.size
            zoomScale = 1
            photo.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { photo }

        @objc private func doubleTap(_ sender: UITapGestureRecognizer) {
            if zoomScale > minimumZoomScale {
                setZoomScale(minimumZoomScale, animated: !reduceMotion)
            } else {
                let point = sender.location(in: photo)
                let size = CGSize(width: bounds.width / 2.5, height: bounds.height / 2.5)
                zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                width: size.width, height: size.height), animated: !reduceMotion)
            }
        }
    }
}
