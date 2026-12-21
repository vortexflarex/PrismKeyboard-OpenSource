import SwiftUI
import UIKit
import ImageIO

// Visible tiles keep one decoded frame each. ImageIO frame caching is disabled;
// we never expand an entire animation into an array of UIImages in the extension.
struct RemoteThumbnail: View {
    let url: URL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    var body: some View {
        AnimatedThumbnail(url: url, data: nil, active: visible, reduceMotion: reduceMotion)
            .onAppear { visible = true }
            .onDisappear { visible = false }
    }
}

struct AnimatedThumbnail: UIViewRepresentable {
    var url: URL?
    var data: Data?
    var active: Bool
    var reduceMotion: Bool
    #if DEBUG
    var reportsDisplayedFrames = false
    #endif
    func makeUIView(context: Context) -> AnimatedThumbnailView {
        let view = AnimatedThumbnailView()
        #if DEBUG
        view.reportsDisplayedFrames = reportsDisplayedFrames
        #endif
        return view
    }
    func updateUIView(_ view: AnimatedThumbnailView, context: Context) {
        view.update(url: url, data: data, active: active, reduceMotion: reduceMotion)
    }
    static func dismantleUIView(_ view: AnimatedThumbnailView, coordinator: ()) { view.releaseMedia() }
}

final class AnimatedThumbnailView: UIImageView {
    private static let decodeQueue = DispatchQueue(label: "org.prismkeyboard.preview-frames", qos: .userInitiated)
    private var source: CGImageSource?
    private var frameCount = 0
    private var index = 0
    private var nextFrameTime: TimeInterval = 0
    private var timer: Timer?
    private var request: Task<Void, Never>?
    private var identity: URL?
    private var localData: Data?
    private var active = false
    private var reduceMotion = false
    private var decoding = false
    private var generation = UUID()
    private var loaded = false
    #if DEBUG
    var reportsDisplayedFrames = false
    private var displayedTransitions = 0
    #endif

    init() {
        super.init(frame: .zero)
        contentMode = .scaleAspectFit
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityIdentifier = "prism.animated-preview"
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    func update(url: URL?, data: Data?, active: Bool, reduceMotion: Bool) {
        let changed = identity != url || localData != data
        if changed { releaseMedia(); identity = url; localData = data }
        self.active = active; self.reduceMotion = reduceMotion
        if !active { releaseMedia(); return }
        if !loaded && request == nil {
            loaded = true
            let token = generation
            if let data { install(data, token: token) }
            else if let url {
                request = Task { [weak self] in
                    do {
                        let bytes = try await GiphyClient.download(url, maximumBytes: 750_000)
                        try Task.checkCancellation()
                        guard let self, self.generation == token else { return }
                        self.request = nil
                        self.install(bytes, token: token)
                    } catch { if self?.generation == token { self?.request = nil } }
                }
            }
        }
        resumeIfNeeded()
    }
    private func install(_ data: Data, token: UUID) {
        guard generation == token, data.count <= 750_000,
              let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return }
        self.source = source
        frameCount = CGImageSourceGetCount(source)
        guard frameCount > 0 else { return }
        decodeFrame(0)
    }
    private func decodeFrame(_ next: Int) {
        guard !decoding, let source else { return }
        decoding = true
        let token = generation
        Self.decodeQueue.async { [weak self] in
            let decoded: (CGImage?, TimeInterval) = autoreleasepool {
                let frame = CGImageSourceCreateThumbnailAtIndex(source, next, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 140,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceShouldCache: false,
                    kCGImageSourceShouldCacheImmediately: true
                ] as CFDictionary)
                let properties = CGImageSourceCopyPropertiesAtIndex(source, next, nil) as? [CFString: Any]
                let gif = properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
                let delay = (gif?[kCGImagePropertyGIFUnclampedDelayTime] as? NSNumber)?.doubleValue
                    ?? (gif?[kCGImagePropertyGIFDelayTime] as? NSNumber)?.doubleValue ?? 0.1
                return (frame, min(10, max(0.06, delay)))
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generation == token else { return }
                self.decoding = false
                guard let frame = decoded.0, self.image == nil || self.canAnimate else { return }
                #if DEBUG
                if self.reportsDisplayedFrames {
                    if self.image != nil && next != self.index { self.displayedTransitions += 1 }
                    self.accessibilityValue = String(self.displayedTransitions)
                }
                #endif
                self.image = UIImage(cgImage: frame)
                self.index = next
                self.nextFrameTime = ProcessInfo.processInfo.systemUptime + decoded.1
                self.resumeIfNeeded()
            }
        }
    }
    private var canAnimate: Bool {
        active && !reduceMotion && window != nil && frameCount > 1
    }
    private func resumeIfNeeded() {
        guard canAnimate else {
            timer?.invalidate(); timer = nil; return
        }
        guard timer == nil, image != nil, !decoding else { return }
        let delay = max(0.01, nextFrameTime - ProcessInfo.processInfo.systemUptime)
        let clock = Timer(fire: Date(timeIntervalSinceNow: delay), interval: 0, repeats: false) { [weak self] _ in
            guard let self else { return }
            self.timer = nil
            guard self.canAnimate else { return }
            self.decodeFrame((self.index + 1) % self.frameCount)
        }
        timer = clock
        RunLoop.main.add(clock, forMode: .common)
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        resumeIfNeeded()
    }
    func releaseMedia() {
        generation = UUID()
        request?.cancel(); request = nil
        timer?.invalidate(); timer = nil
        source = nil; image = nil; frameCount = 0; index = 0
        decoding = false; loaded = false
        #if DEBUG
        displayedTransitions = 0
        accessibilityValue = nil
        #endif
    }
    deinit { request?.cancel(); timer?.invalidate() }
}
