import QuartzCore
import SwiftUI
import UIKit

/** Kinema's play button as one line in the accent, standing still. */
struct PlayMark: View {
    @Environment(\.kinema) private var theme
    let size: CGFloat

    var body: some View {
        // Drawn on the icon's own canvas, where it takes up 580 points around the middle.
        let scale = size / 580
        Path(OpeningShapes.paths(in: CGSize(width: size, height: size), scale: scale).last ?? CGMutablePath())
            .stroke(theme.colors.accent, style: StrokeStyle(lineWidth: OpeningShapes.line * scale, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/**
 * What a fresh start of Kinema opens with: the K stands still for a moment,
 * turns into the play button, rests and makes way for the app, 1.5 seconds in
 * all. The launch screen shows the same K in the same place, so it is there
 * from the first moment. A tap skips it. Not shown when Kinema comes back from
 * the background, nor with Reduce motion.
 */
struct Opening: View {
    @Environment(\.kinema) private var theme
    @Environment(\.scenePhase) private var phase
    let onDone: () -> Void

    var body: some View {
        OpeningLayer(background: UIColor(theme.colors.background), runs: phase == .active, onDone: onDone)
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}

/** Drawn by Core Animation, outside of the app: it stays smooth while Kinema is busy starting. */
private struct OpeningLayer: UIViewRepresentable {
    let background: UIColor
    let runs: Bool
    let onDone: () -> Void

    func makeUIView(context: Context) -> OpeningView { OpeningView(onDone: onDone) }

    func updateUIView(_ view: OpeningView, context: Context) {
        view.backgroundColor = background
        if runs { view.run() }
    }
}

private final class OpeningView: UIView {
    private static let still = 0.4
    private static let turn = 0.6
    private static let rest = 0.3
    private static let leave = 0.2
    /** As large as LaunchK in the launch screen, which shows 600 points of the canvas on 144 of the screen. */
    private static let side: CGFloat = 144
    private static let scale: CGFloat = 144 / 600

    private let line = CAShapeLayer()
    private let shapes = OpeningShapes.paths(in: CGSize(width: OpeningView.side, height: OpeningView.side), scale: OpeningView.scale)
    private let onDone: () -> Void
    private var started = false
    private var leaving = false

    init(onDone: @escaping () -> Void) {
        self.onDone = onDone
        super.init(frame: .zero)
        line.fillColor = nil
        line.strokeColor = UIColor(red: 0xE8 / 255, green: 0x59 / 255, blue: 0x0C / 255, alpha: 1).cgColor
        line.lineCap = .round
        line.lineJoin = .round
        line.lineWidth = OpeningShapes.line * Self.scale
        line.bounds = CGRect(x: 0, y: 0, width: Self.side, height: Self.side)
        line.path = shapes.first
        layer.addSublayer(line)
        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(skip)))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        line.position = CGPoint(x: bounds.midX, y: bounds.midY)
        CATransaction.commit()
    }

    func run() {
        guard !started else { return }
        started = true
        #if DEBUG
        // For CI's picture: at one of its steps, and it stays like that.
        if let step = ScreenshotDriver.openingStep {
            line.path = shapes[min(step, shapes.count - 1)]
            return
        }
        #endif
        let turning = CAKeyframeAnimation(keyPath: "path")
        turning.values = shapes
        turning.duration = Self.turn
        turning.beginTime = line.convertTime(CACurrentMediaTime(), from: nil) + Self.still
        turning.timingFunction = CAMediaTimingFunction(controlPoints: 0.65, 0, 0.35, 1)
        // The K before it begins, the play button after it ends.
        turning.fillMode = .both
        turning.isRemovedOnCompletion = false
        line.add(turning, forKey: "turning")
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64((Self.still + Self.turn + Self.rest) * 1_000_000_000))
            self?.fade()
        }
    }

    @objc private func skip() { fade() }

    private func fade() {
        guard !leaving else { return }
        leaving = true
        isUserInteractionEnabled = false
        UIView.animate(withDuration: Self.leave, delay: 0, options: .curveEaseIn) {
            self.alpha = 0
            self.transform = CGAffineTransform(scaleX: 1.12, y: 1.12)
        } completion: { _ in
            self.onDone()
        }
    }
}

/** "Welcome, Mia", with posters from the library that was just opened. */
struct Greeting: View {
    @Environment(\.kinema) private var theme
    let name: String
    let onDone: () -> Void
    @State private var posters: [UIImage] = []
    @State private var shown = false
    @State private var named = false

    private static let row = 4
    /** Long enough to read and to see the posters arrive; a tap is faster. */
    private static let stay = 2.6
    private static let most = 4.5

    var body: some View {
        let gap: CGFloat = 10
        GeometryReader { proxy in
            let width = max(0, min(proxy.size.width - 48, 420))
            let side = max(0, (width - gap * CGFloat(Self.row - 1)) / CGFloat(Self.row))
            VStack(spacing: 28) {
                VStack(spacing: gap) {
                    ForEach(Array(stride(from: 0, to: posters.count, by: Self.row)), id: \.self) { start in
                        HStack(spacing: gap) {
                            ForEach(start..<min(start + Self.row, posters.count), id: \.self) { index in
                                Image(uiImage: posters[index])
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: side, height: side * 1.5)
                                    .clipShape(RoundedRectangle(cornerRadius: theme.radii.xs, style: .continuous))
                                    .opacity(shown ? 1 : 0)
                                    .scaleEffect(shown || theme.reduceMotion ? 1 : 0.86)
                                    .animation(theme.reduceMotion ? nil : .easeOut(duration: 0.5).delay(Double(index) * 0.07), value: shown)
                            }
                        }
                    }
                }
                // Its room is there from the start, so the name doesn't jump. It
                // goes to the middle when there is nothing to show.
                .frame(width: width, height: shown && posters.isEmpty ? 0 : side * 3 + gap, alignment: .bottom)
                .accessibilityHidden(true)
                Text("Welcome, \(name)")
                    .font(KFont.headlineLarge)
                    .foregroundStyle(theme.colors.ink)
                    .multilineTextAlignment(.center)
                    .opacity(named ? 1 : 0)
                    .offset(y: named || theme.reduceMotion ? 0 : 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 24)
        .background { PlainBackdrop() }
        .contentShape(Rectangle())
        .onTapGesture(perform: onDone)
        .accessibilityAddTraits(.isButton)
        .task {
            withAnimation(theme.reduceMotion ? nil : .easeOut(duration: 0.5)) { named = true }
            let began = Date()
            posters = await Self.load()
            // One frame without them, so they fade in rather than being there.
            try? await Task.sleep(nanoseconds: 50_000_000)
            withAnimation(theme.reduceMotion || !posters.isEmpty ? nil : .easeInOut(duration: 0.35)) { shown = true }
            #if DEBUG
            if ScreenshotDriver.holds { return ScreenshotDriver.noteLoaded("greeting") }
            #endif
            let left = Self.most - Date().timeIntervalSince(began)
            try? await Task.sleep(nanoseconds: UInt64(max(0, min(Self.stay, left)) * 1_000_000_000))
            if !Task.isCancelled { onDone() }
        }
    }

    /** Two full rows of posters or one, never a row with gaps. Fewer than a row stand in the middle. */
    private static func load() async -> [UIImage] {
        let graph = AppGraph.shared
        guard let client = graph.auth.client else { return [] }
        let found = Task { () -> [UIImage] in
            var query = ItemQuery(includeTypes: ["Movie", "Series"])
            query.sortBy = ["Random"]
            query.imageTypes = ["Primary"]
            query.totalCount = false
            query.limit = ScreenshotContent.titles == nil ? row * 2 : 200
            let items = (try? await client.items(query).items) ?? []
            let urls = items.compactMap { $0.posterImage.flatMap { graph.imageURL($0, width: 360) } }.prefix(row * 2)
            return await withTaskGroup(of: (Int, UIImage?).self) { group in
                for (index, url) in urls.enumerated() {
                    group.addTask { (index, await ImageLoader.shared.image(url, pixelSize: 540)) }
                }
                var images: [Int: UIImage] = [:]
                for await (index, image) in group { images[index] = image }
                return images.sorted { $0.key < $1.key }.map(\.value)
            }
        }
        // A slow server doesn't keep anybody waiting.
        let late = Task {
            #if DEBUG
            // A picture for CI waits for the demo server at the other end of the world.
            if ScreenshotDriver.holds { return }
            #endif
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            found.cancel()
        }
        let images = await found.value
        late.cancel()
        return images.count < row ? images : Array(images.prefix(images.count / row * row))
    }
}
