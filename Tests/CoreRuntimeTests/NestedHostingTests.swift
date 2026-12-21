// SwiftUI inside UIKit inside SwiftUI: a representable's controller hosts a UIHostingController;
// the inner tree paints at the outer node's position and takes presses through the outer
// runtime, the representable and the hosting view.
#if !os(WASI)
import Testing
import SwiftUI
import SwiftUIWebCore
import SwiftUIWebHeadless
import Foundation

@Suite @MainActor struct NestedHostingTests {
    @MainActor final class Model {
        var tapped = 0
    }

    struct Inner: View {
        let model: Model
        var body: some View {
            HStack(spacing: 0) {
                Color.red.frame(width: 40, height: 20)
                Color.blue.frame(width: 40, height: 20).onTapGesture { model.tapped += 1 }
            }
        }
    }

    final class Hosting: UIViewController {
        /// No archive to decode on the web: nil, as for an archive this class cannot read.
        required init?(coder: NSCoder) { return nil }

        let model: Model
        init(_ model: Model) { self.model = model; super.init(nibName: nil, bundle: nil) }
        override func viewDidLoad() {
            super.viewDidLoad()
            let hosting = UIHostingController(rootView: Inner(model: model))
            addChild(hosting)
            hosting.view.frame = view.bounds
            hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(hosting.view)
            hosting.didMove(toParent: self)
        }
    }

    struct Outer: UIViewControllerRepresentable {
        let model: Model
        func makeUIViewController(context: Context) -> Hosting { Hosting(model) }
        func updateUIViewController(_ uiViewController: Hosting, context: Context) {}
    }

    @Test func innerTreePaintsAndTakesPresses() {
        var environment = EnvironmentValues()
        environment.platformProfile = .iOS
        let runtime = Runtime(environment: environment)
        runtime.textEngine = RecordedTextEngine(entries: [:])
        let model = Model()
        runtime.mount(Outer(model: model).frame(width: 80, height: 20).padding(10)._probe("outer"))
        runtime.layout(in: CGSize(width: 200, height: 100))
        let outer = runtime.probeFrames["outer"]!
        #expect(outer == CGRect(x: 50, y: 30, width: 100, height: 40))
        let commands = runtime.render(scale: 2).commands.map(\.description)
        // The inner runtime's list is concatenated at the hosted view's origin, in iOS's system colours.
        #expect(commands.contains("concat(1, 0, 0, 1, 60, 40)"), "\(commands)")
        #expect(commands.contains("fillRect(0, 0, 40, 20) #FF383C"), "\(commands)")
        #expect(commands.contains("fillRect(40, 0, 40, 20) #0088FF"), "\(commands)")
        runtime.pointerDown(at: CGPoint(x: 120, y: 50))
        runtime.pointerUp(at: CGPoint(x: 120, y: 50))
        #expect(model.tapped == 1)
    }

    @Observable final class Width { var value: CGFloat = 80 }

    /// Fades in once it is wider than 100 points, so a resize from outside starts its animation
    /// inside the outer runtime's layout.
    struct WidthFadingInner: View {
        var body: some View {
            GeometryReader { proxy in
                Color.red.opacity(proxy.size.width > 100 ? 1 : 0)
                    .animation(.linear(duration: 0.3), value: proxy.size.width > 100)
            }
        }
    }

    final class WidthFadingHosting: UIViewController {
        required init?(coder: NSCoder) { return nil }
        init() { super.init(nibName: nil, bundle: nil) }
        override func viewDidLoad() {
            super.viewDidLoad()
            let hosting = UIHostingController(rootView: WidthFadingInner())
            addChild(hosting)
            hosting.view.frame = view.bounds
            hosting.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            view.addSubview(hosting.view)
            hosting.didMove(toParent: self)
        }
    }

    struct WidthFadingOuter: UIViewControllerRepresentable {
        func makeUIViewController(context: Context) -> WidthFadingHosting { WidthFadingHosting() }
        func updateUIViewController(_ uiViewController: WidthFadingHosting, context: Context) {}
    }

    struct WidthFadingScreen: View {
        let width: Width
        var body: some View { WidthFadingOuter().frame(width: width.value, height: 20) }
    }

    /// An animation that the inner content starts while the outer runtime lays it out (here a
    /// resize from outside) keeps the outer host's frames coming until it ends.
    @Test func anInnerAnimationKeepsTheOuterFramesComing() {
        UIKitScene.shared.removeAllWindows()
        var environment = EnvironmentValues()
        environment.platformProfile = .iOS
        let runtime = Runtime(environment: environment)
        runtime.textEngine = RecordedTextEngine(entries: [:])
        let width = Width()
        runtime.mount(WidthFadingScreen(width: width))
        runtime.layout(in: CGSize(width: 300, height: 100))
        _ = runtime.render(scale: 2)
        #expect(!runtime.isAnimating)
        width.value = 160
        runtime.layout(in: CGSize(width: 300, height: 100))
        _ = runtime.render(scale: 2)
        #expect(runtime.isAnimating)
        _ = runtime.advanceFrame(elapsed: 0.4)
        runtime.layout(in: CGSize(width: 300, height: 100))
        _ = runtime.render(scale: 2)
        #expect(!runtime.isAnimating)
    }
}
#endif
