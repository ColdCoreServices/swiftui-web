// UIView (Docs/elements/UIKit/UIView.md): the view tree over the layer tree. Geometry goes
// through the layer (frame, bounds, center, transform); subviews are the layer's sublayers in
// order; layout is the needs-layout cycle with autoresizing; input is hit testing plus the
// responder chain.
import WebFoundation   // NSCoder, for init?(coder:)

/// An object that manages the content for a rectangular area on the screen.
@preconcurrency @MainActor
open class UIView: UIResponder, UITraitEnvironment, UITraitChangeObservable {
    /// The layer class this view creates (`CALayer` unless overridden).
    open class var layerClass: AnyClass { CALayer.self }

    /// The view's Core Animation layer.
    public let layer: CALayer

    public init(frame: CGRect) {
        layer = (Self.layerClass as? CALayer.Type)?.init() ?? CALayer()
        super.init()
        layer.view = self
        layer.contentsScale = UIScreen.main.scale
        self.frame = frame
    }

    #if canImport(ObjectiveC)
    /// Sent as a message, as UIKit's `-init` is, so a metatype constructs the subclass it names
    /// (Runestone's `View()` on a `UIView`-constrained generic; swift-objc-wasm patch 0005).
    @objc public dynamic convenience override init() {
        self.init(frame: .zero)
    }
    #else
    public convenience override init() {
        self.init(frame: .zero)
    }
    #endif

    /// A view from an archive: a storyboard scene's custom view class is made this way, and the
    /// builder sets its frame after (App/StoryboardBuilder.swift); the view is a zero-size one, as
    /// `init(frame: .zero)` makes. UIKit's own subclasses return nil here, except UIButton for a
    /// storyboard's coder.
    public required init?(coder: NSCoder) {
        layer = (Self.layerClass as? CALayer.Type)?.init() ?? CALayer()
        super.init()
        layer.view = self
        layer.contentsScale = UIScreen.main.scale
    }

    // MARK: Geometry

    open var frame: CGRect {
        get { layer.frame }
        set {
            let oldBounds = bounds
            layer.frame = newValue
            if oldBounds.size != newValue.size { sizeDidChange(from: oldBounds.size) }
        }
    }

    open var bounds: CGRect {
        get { layer.bounds }
        set {
            let old = layer.bounds
            layer.bounds = newValue
            if old.size != newValue.size { sizeDidChange(from: old.size) }
        }
    }

    open var center: CGPoint {
        get { layer.position }
        set { layer.position = newValue }
    }

    open var transform: CGAffineTransform {
        get { layer.affineTransform() }
        set { layer.setAffineTransform(newValue) }
    }

    open var transform3D: CATransform3D {
        get { layer.transform }
        set { layer.transform = newValue }
    }

    /// Autoresizing to the subviews, then a layout pass.
    private func sizeDidChange(from old: CGSize) {
        drawingCache = nil
        if autoresizesSubviews {
            for subview in subviews where !subview.autoresizingMask.isEmpty && subview.translatesAutoresizingMaskIntoConstraints {
                subview.applyAutoresizing(from: old, to: bounds.size)
            }
        }
        setNeedsLayout()
    }

    // MARK: Appearance

    open var backgroundColor: UIColor? {
        didSet { layer.backgroundColor = backgroundColor.map { $0.rgba(for: traitCollection.userInterfaceStyle).cgColor } }
    }
    open var alpha: CGFloat {
        get { CGFloat(layer.opacity) }
        set { layer.opacity = Float(newValue) }
    }
    open var isHidden: Bool {
        get { layer.isHidden }
        set { layer.isHidden = newValue; superview?.hiddenChildDidChange() }
    }
    open var isOpaque = true
    open var clipsToBounds: Bool {
        get { layer.masksToBounds }
        set { layer.masksToBounds = newValue }
    }
    open var clearsContextBeforeDrawing = true
    open var contentMode: ContentMode = .scaleToFill { didSet { setNeedsDisplay() } }
    /// The tint: this view's, else the nearest ancestor's, else the system blue.
    open var tintColor: UIColor! {
        get { _tintColor ?? superview?.tintColor ?? .tintColor }
        set { _tintColor = newValue; tintColorDidChange() }
    }
    private var _tintColor: UIColor?
    open func tintColorDidChange() {
        setNeedsDisplay()
        for subview in subviews where subview._tintColor == nil { subview.tintColorDidChange() }
    }
    open var tintAdjustmentMode: TintAdjustmentMode = .automatic
    open var overrideUserInterfaceStyle: UIUserInterfaceStyle = .unspecified {
        willSet { traitsBeforeOverrides = traitCollection }
        didSet {
            guard overrideUserInterfaceStyle != oldValue else { return }
            propagateTraitChange(from: traitsBeforeOverrides)
            setNeedsDisplay()
        }
    }
    /// Observers registered with `registerForTraitChanges` (UITraitChangeObservable).
    public var traitChangeObservers: [TraitChangeObserver] = []
    open var tag = 0
    open var accessibilityIdentifier: String?
    open var semanticContentAttribute: UISemanticContentAttribute = .unspecified
    open var preservesSuperviewLayoutMargins = false
    open var insetsLayoutMarginsFromSafeArea = true
    open var layoutMargins = UIEdgeInsets(top: 8, left: 8, bottom: 8, right: 8) { didSet { hasExplicitLayoutMargins = true; setNeedsLayout() } }
    /// Whether the app set `layoutMargins` (a controller's root view otherwise takes the system
    /// minimum margins: 16 sideways, the safe area vertically; Layout/NSLayoutConstraint.swift).
    var hasExplicitLayoutMargins = false
    open var directionalLayoutMargins: NSDirectionalEdgeInsets {
        get { NSDirectionalEdgeInsets(top: layoutMargins.top, leading: layoutMargins.left, bottom: layoutMargins.bottom, trailing: layoutMargins.right) }
        set { layoutMargins = UIEdgeInsets(top: newValue.top, left: newValue.leading, bottom: newValue.bottom, right: newValue.trailing) }
    }
    /// The safe area: the window's insets shrink through the tree (a browser page has none),
    /// plus what a container controller's bars cover of this view (`containerSafeAreaInsets`).
    open var safeAreaInsets: UIEdgeInsets {
        guard let superview else { return containerSafeAreaInsets }
        let outer = superview.safeAreaInsets
        let f = frame
        let s = superview.bounds
        let own = containerSafeAreaInsets
        return UIEdgeInsets(top: max(own.top, outer.top - f.minY), left: max(own.left, outer.left - f.minX),
                            bottom: max(own.bottom, outer.bottom - (s.maxY - f.maxY)), right: max(own.right, outer.right - (s.maxX - f.maxX)))
    }
    /// The insets a navigation or tab bar controller's bars cover of this (a child's) view.
    var containerSafeAreaInsets = UIEdgeInsets.zero { didSet { if containerSafeAreaInsets != oldValue { setNeedsLayout() } } }
    open func safeAreaInsetsDidChange() {}

    // MARK: Tree

    public private(set) var subviews: [UIView] = []
    public private(set) weak var superview: UIView?

    /// The window this view is in, if any.
    open var window: UIWindow? {
        var view: UIView? = self
        while let v = view {
            if let window = v as? UIWindow { return window }
            view = v.superview
        }
        return nil
    }

    /// The view controller whose view this is, for the responder chain.
    weak var owningViewController: UIViewController?

    override open var next: UIResponder? {
        owningViewController ?? superview
    }

    open func addSubview(_ view: UIView) {
        insertSubview(view, at: subviews.count)
    }

    open func insertSubview(_ view: UIView, at index: Int) {
        guard view !== self else { return }
        let oldWindow = view.window
        let newWindow = window
        if view.superview === self {
            subviews.removeAll { $0 === view }
        } else {
            view.willMove(toSuperview: self)
            view.removeFromSuperviewQuietly()
        }
        if oldWindow !== newWindow { view.willMoveTree(toWindow: newWindow) }
        let previousTraits = view.traitCollection
        let position = min(index, subviews.count)
        subviews.insert(view, at: position)
        view.superview = self
        // A view made under other traits (a cell built before it joins a dark window) resolves
        // its dynamic colours again for the traits it inherits here, as UIKit does on moving.
        if view.traitCollection.userInterfaceStyle != previousTraits.userInterfaceStyle { view.propagateTraitChange(from: previousTraits) }
        if view.layer.superlayer === layer {
            layer.move(view.layer, to: position)
        } else {
            layer.insertSublayer(view.layer, at: UInt32(position))
        }
        didAddSubview(view)
        view.didMoveToSuperview()
        if oldWindow !== newWindow { view.didMoveTree(toWindow: newWindow) }
        view.setNeedsLayout()
        setNeedsLayout()
    }

    open func insertSubview(_ view: UIView, aboveSubview sibling: UIView) {
        guard let index = subviews.firstIndex(where: { $0 === sibling }) else { return addSubview(view) }
        insertSubview(view, at: index + 1)
    }

    open func insertSubview(_ view: UIView, belowSubview sibling: UIView) {
        guard let index = subviews.firstIndex(where: { $0 === sibling }) else { return addSubview(view) }
        insertSubview(view, at: index)
    }

    open func removeFromSuperview() {
        guard let superview else { return }
        let oldWindow = window
        superview.willRemoveSubview(self)
        willMove(toSuperview: nil)
        if oldWindow != nil { willMoveTree(toWindow: nil) }
        removeFromSuperviewQuietly()
        didMoveToSuperview()
        if oldWindow != nil { didMoveTree(toWindow: nil) }
        superview.setNeedsLayout()
    }

    private func removeFromSuperviewQuietly() {
        guard let superview else { return }
        superview.subviews.removeAll { $0 === self }
        layer.removeFromSuperlayer()
        self.superview = nil
    }

    open func bringSubviewToFront(_ view: UIView) {
        guard view.superview === self else { return }
        subviews.removeAll { $0 === view }
        subviews.append(view)
        layer.move(view.layer, to: subviews.count - 1)
    }

    open func sendSubviewToBack(_ view: UIView) {
        guard view.superview === self else { return }
        subviews.removeAll { $0 === view }
        subviews.insert(view, at: 0)
        layer.move(view.layer, to: 0)
    }

    open func exchangeSubview(at index1: Int, withSubviewAt index2: Int) {
        guard subviews.indices.contains(index1), subviews.indices.contains(index2) else { return }
        subviews.swapAt(index1, index2)
        layer.move(subviews[index1].layer, to: index1)
        layer.move(subviews[index2].layer, to: index2)
    }

    open func isDescendant(of view: UIView) -> Bool {
        var current: UIView? = self
        while let v = current {
            if v === view { return true }
            current = v.superview
        }
        return false
    }

    /// Resigns the first responder (a text field's keyboard) if it is this view or one inside
    /// it; whether it did. `force` makes no difference: a field resigns when asked.
    @discardableResult
    open func endEditing(_ force: Bool) -> Bool {
        guard let responder = UIKitScene.shared.firstResponder as? UIView, responder.isDescendant(of: self) else { return false }
        return responder.resignFirstResponder()
    }

    open func viewWithTag(_ tag: Int) -> UIView? {
        if self.tag == tag { return self }
        for subview in subviews {
            if let found = subview.viewWithTag(tag) { return found }
        }
        return nil
    }

    // MARK: Focus (Events/Keyboard.swift)

    /// Whether the view takes keyboard focus (controls and cells do; a plain view does not).
    open var canBecomeFocused: Bool { false }
    /// Focus moved to or from this view.
    open func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {}
    open var preferredFocusEnvironments: [any UIFocusEnvironment] { [] }

    // Tree change hooks
    open func willMove(toSuperview newSuperview: UIView?) {}
    open func didMoveToSuperview() {}
    open func willMove(toWindow newWindow: UIWindow?) {}
    open func didMoveToWindow() {}
    open func didAddSubview(_ subview: UIView) {}
    open func willRemoveSubview(_ subview: UIView) {}
    func hiddenChildDidChange() { setNeedsLayout() }

    private func willMoveTree(toWindow window: UIWindow?) {
        willMove(toWindow: window)
        for subview in subviews { subview.willMoveTree(toWindow: window) }
    }

    private func didMoveTree(toWindow window: UIWindow?) {
        // Appearance proxies apply as the view enters a window (uk-appearance).
        if window != nil { _UIAppearanceRegistry.shared.apply(to: self) }
        didMoveToWindow()
        if window == nil, isFirstResponder { resignFirstResponder() }
        for subview in subviews { subview.didMoveTree(toWindow: window) }
    }

    // MARK: Traits

    open var traitCollection: UITraitCollection {
        var traits = superview?.traitCollection ?? UIScreen.main.traitCollection
        // A view controller's overrides reach its view and the subtree, under the view's own.
        owningViewController?.traitOverrides.apply(to: &traits)
        traitOverrides.apply(to: &traits)
        if overrideUserInterfaceStyle != .unspecified { traits.userInterfaceStyle = overrideUserInterfaceStyle }
        // The content size limits hold the category this view and its subtree see between them.
        if traits.preferredContentSizeCategory != .unspecified {
            if let maximum = maximumContentSizeCategory, maximum != .unspecified, traits.preferredContentSizeCategory > maximum {
                traits.preferredContentSizeCategory = maximum
            }
            if let minimum = minimumContentSizeCategory, minimum != .unspecified, traits.preferredContentSizeCategory < minimum {
                traits.preferredContentSizeCategory = minimum
            }
        }
        return traits
    }

    /// The largest content size category this view and its subtree see (nil, or unspecified,
    /// sets no limit): a larger one in the inherited traits is read as this one.
    open var maximumContentSizeCategory: UIContentSizeCategory? {
        willSet { traitsBeforeOverrides = traitCollection }
        didSet { if maximumContentSizeCategory != oldValue { contentSizeLimitsDidChange() } }
    }

    /// The smallest content size category this view and its subtree see (nil, or unspecified,
    /// sets no limit).
    open var minimumContentSizeCategory: UIContentSizeCategory? {
        willSet { traitsBeforeOverrides = traitCollection }
        didSet { if minimumContentSizeCategory != oldValue { contentSizeLimitsDidChange() } }
    }

    /// The limits this view and its ancestors set, for debugging ("" when there are none).
    open var appliedContentSizeCategoryLimitsDescription: String {
        var parts: [String] = []
        var view: UIView? = self
        while let current = view {
            if let minimum = current.minimumContentSizeCategory, minimum != .unspecified { parts.append("\(type(of: current)): minimum \(minimum.rawValue)") }
            if let maximum = current.maximumContentSizeCategory, maximum != .unspecified { parts.append("\(type(of: current)): maximum \(maximum.rawValue)") }
            view = current.superview
        }
        return parts.joined(separator: "\n")
    }

    private func contentSizeLimitsDidChange() {
        propagateTraitChange(from: traitsBeforeOverrides)
        setNeedsLayout()
        setNeedsDisplay()
    }

    /// Traits this view and its subtree see instead of the inherited ones (a hosted tree takes
    /// SwiftUI's environment this way; Docs/elements/Representable.md).
    open var traitOverrides = UITraitOverrides() {
        willSet { traitsBeforeOverrides = traitCollection }
        didSet {
            guard traitOverrides != oldValue else { return }
            propagateTraitChange(from: traitsBeforeOverrides)
            setNeedsLayout()
            setNeedsDisplay()
        }
    }
    private var traitsBeforeOverrides: UITraitCollection?

    /// The direction the view lays out in: forced by `semanticContentAttribute`, else the
    /// trait collection's.
    open var effectiveUserInterfaceLayoutDirection: UIUserInterfaceLayoutDirection {
        switch semanticContentAttribute {
        case .forceLeftToRight: return .leftToRight
        case .forceRightToLeft: return .rightToLeft
        default:
            // A superview's forced attribute reaches its subviews (UIKit sets their layout
            // direction trait); else the trait collection's.
            if let superview { return superview.effectiveUserInterfaceLayoutDirection }
            return traitCollection.layoutDirection == .rightToLeft ? .rightToLeft : .leftToRight
        }
    }

    open func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
        // Dynamic colours re-resolve: the layer keeps a resolved value.
        if let backgroundColor { layer.backgroundColor = backgroundColor.rgba(for: traitCollection.userInterfaceStyle).cgColor }
    }

    /// The appearance this view paints in: the override, else the inherited one.
    func effectiveStyle(_ inherited: UIUserInterfaceStyle) -> UIUserInterfaceStyle {
        if overrideUserInterfaceStyle != .unspecified { return overrideUserInterfaceStyle }
        return traitOverrides.userInterfaceStyle ?? inherited
    }

    /// Tells the subtree the traits changed: `traitCollectionDidChange`, the registered
    /// observers, and the owning view controller's callback.
    func propagateTraitChange(from previous: UITraitCollection?) {
        traitCollectionDidChange(previous)
        notifyTraitObservers(previous: previous)
        if let controller = owningViewController {
            controller.traitCollectionDidChange(previous)
            controller.notifyTraitObservers(previous: previous)
        }
        for subview in subviews { subview.propagateTraitChange(from: previous) }
    }

    // MARK: Layout

    open var autoresizingMask: AutoresizingMask = []
    open var autoresizesSubviews = true
    /// Off for a view placed by constraints (Layout/LayoutEngine.swift).
    open var translatesAutoresizingMaskIntoConstraints = true { didSet { superview?.setNeedsLayout() } }
    private(set) var needsLayout = true
    /// Constraints, guides and the update-constraints flag (Layout/NSLayoutConstraint.swift).
    let layoutState = ViewLayoutState()

    open func setNeedsLayout() {
        needsLayout = true
        UIKitScene.shared.setNeedsFrame()
    }

    /// Lays out the subtree now if anything in it needs it. Constraints are solved first for
    /// the whole tree from its root, as UIKit's window engine does, then `layoutSubviews` runs
    /// top-down.
    open func layoutIfNeeded() {
        if superview == nil {
            solveConstraintsIfNeeded()
        } else if needsLayout || subtreeNeedsLayout {
            var root: UIView = self
            while let parent = root.superview { root = parent }
            root.solveConstraintsIfNeeded()
        }
        layoutSubtreeIfNeeded()
    }

    private var subtreeNeedsLayout: Bool { needsLayout || subviews.contains { $0.subtreeNeedsLayout } }

    private func layoutSubtreeIfNeeded() {
        if needsLayout {
            needsLayout = false
            owningViewController?.viewWillLayoutSubviews()
            owningViewController?.layoutContainedViews()
            layoutSubviews()
            owningViewController?.viewDidLayoutSubviews()
        }
        for subview in subviews { subview.layoutSubtreeIfNeeded() }
    }

    /// Positions the subviews. The default does nothing (autoresizing already ran; the
    /// constraint engine placed the constrained subviews before this).
    open func layoutSubviews() {}

    /// Updates the constraints for the view. Override to add or change constraints; call super
    /// last (Layout/NSLayoutConstraint.swift).
    open func updateConstraints() {}

    /// Marks the view's drawing stale: `draw(_:)` runs again at the next frame.
    open func setNeedsDisplay() {
        drawingCache = nil
        layer.setNeedsDisplay()
    }
    open func setNeedsDisplay(_ rect: CGRect) { setNeedsDisplay() }

    /// The size that fits the view's content within `size`. The default returns the current size.
    open func sizeThatFits(_ size: CGSize) -> CGSize { bounds.size }

    open func sizeToFit() {
        let size = sizeThatFits(CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        frame = CGRect(origin: frame.origin, size: size)
    }

    /// The natural size of the view's content, `noIntrinsicMetric` on an axis without one.
    open var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: UIView.noIntrinsicMetric) }
    /// The size Auto Layout hugs and resists compressing to: the intrinsic content size, or a
    /// container's content size where UIKit keeps it in constraints of its own (a stack view).
    var _layoutIntrinsicSize: CGSize { intrinsicContentSize }

    /// The insets from the view's frame to the rectangle layout aligns (Auto Layout positions
    /// and sizes this rectangle, not the frame; the intrinsic content size is its size). Zero
    /// by default.
    open var alignmentRectInsets: UIEdgeInsets { .zero }

    open func alignmentRect(forFrame frame: CGRect) -> CGRect {
        let insets = alignmentRectInsets
        return CGRect(x: frame.minX + insets.left, y: frame.minY + insets.top,
                      width: frame.width - insets.left - insets.right, height: frame.height - insets.top - insets.bottom)
    }

    open func frame(forAlignmentRect alignmentRect: CGRect) -> CGRect {
        let insets = alignmentRectInsets
        return CGRect(x: alignmentRect.minX - insets.left, y: alignmentRect.minY - insets.top,
                      width: alignmentRect.width + insets.left + insets.right, height: alignmentRect.height + insets.top + insets.bottom)
    }
    open func invalidateIntrinsicContentSize() { superview?.setNeedsLayout() }

    private var hugging: [NSLayoutConstraint.Axis: UILayoutPriority] = [:]
    private var compression: [NSLayoutConstraint.Axis: UILayoutPriority] = [:]
    open func contentHuggingPriority(for axis: NSLayoutConstraint.Axis) -> UILayoutPriority { hugging[axis] ?? .defaultLow }
    open func setContentHuggingPriority(_ priority: UILayoutPriority, for axis: NSLayoutConstraint.Axis) { hugging[axis] = priority; superview?.setNeedsLayout() }
    open func contentCompressionResistancePriority(for axis: NSLayoutConstraint.Axis) -> UILayoutPriority { compression[axis] ?? .defaultHigh }
    open func setContentCompressionResistancePriority(_ priority: UILayoutPriority, for axis: NSLayoutConstraint.Axis) { compression[axis] = priority; superview?.setNeedsLayout() }

    /// The smallest size that satisfies the view's constraints: a solve of the subtree with the
    /// target proposed at the fitting priorities; without constraints, the intrinsic size where
    /// it has one, else what fits the target.
    open func systemLayoutSizeFitting(_ targetSize: CGSize) -> CGSize {
        systemLayoutSizeFitting(targetSize, withHorizontalFittingPriority: .fittingSizeLevel, verticalFittingPriority: .fittingSizeLevel)
    }

    open func systemLayoutSizeFitting(_ targetSize: CGSize, withHorizontalFittingPriority horizontal: UILayoutPriority, verticalFittingPriority vertical: UILayoutPriority) -> CGSize {
        if let constrained = constrainedSizeFitting(targetSize, horizontal: horizontal, vertical: vertical) { return constrained }
        // The fitting size is a frame: the alignment rect's intrinsic size plus its insets
        // (uikit/controls/intrinsic: a switch fits 68 wide from a 66 pt alignment rect).
        var intrinsic = intrinsicContentSize
        let insets = alignmentRectInsets
        if intrinsic.width >= 0 { intrinsic.width += insets.left + insets.right }
        if intrinsic.height >= 0 { intrinsic.height += insets.top + insets.bottom }
        let fitted = sizeThatFits(targetSize)
        let width = horizontal == .required ? targetSize.width : (intrinsic.width >= 0 ? intrinsic.width : fitted.width)
        let height = vertical == .required ? targetSize.height : (intrinsic.height >= 0 ? intrinsic.height : fitted.height)
        return CGSize(width: width, height: height)
    }

    /// Resizes for a superview that grew from `old` to `new` (the flexible parts share the delta
    /// in proportion to their sizes).
    func applyAutoresizing(from old: CGSize, to new: CGSize) {
        var f = frame
        let mask = autoresizingMask
        func resize(_ origin: inout CGFloat, _ length: inout CGFloat, oldTotal: CGFloat, newTotal: CGFloat,
                    flexibleLeading: Bool, flexibleSize: Bool, flexibleTrailing: Bool) {
            let leading = origin, trailing = oldTotal - origin - length
            let flexible = (flexibleLeading ? leading : 0) + (flexibleSize ? length : 0) + (flexibleTrailing ? trailing : 0)
            let delta = newTotal - oldTotal
            guard delta != 0 else { return }
            if flexible <= 0 {
                // Nothing flexible with a size: flexible parts share equally.
                let count = CGFloat([flexibleLeading, flexibleSize, flexibleTrailing].filter { $0 }.count)
                guard count > 0 else { return }
                if flexibleLeading { origin += delta / count }
                if flexibleSize { length += delta / count }
                return
            }
            if flexibleLeading { origin += delta * leading / flexible }
            if flexibleSize { length += delta * length / flexible }
        }
        resize(&f.origin.x, &f.size.width, oldTotal: old.width, newTotal: new.width,
               flexibleLeading: mask.contains(.flexibleLeftMargin), flexibleSize: mask.contains(.flexibleWidth), flexibleTrailing: mask.contains(.flexibleRightMargin))
        resize(&f.origin.y, &f.size.height, oldTotal: old.height, newTotal: new.height,
               flexibleLeading: mask.contains(.flexibleTopMargin), flexibleSize: mask.contains(.flexibleHeight), flexibleTrailing: mask.contains(.flexibleBottomMargin))
        frame = f
    }

    /// The first and last text baselines of this view's content laid out in `size`, from the
    /// top: a plain view's are its top and bottom edges, as its baseline anchors are (labels
    /// override this with their lines').
    func textBaselines(in size: CGSize) -> (first: CGFloat, last: CGFloat) { (0, size.height) }

    // MARK: Drawing

    /// Draws the view's content with the current graphics context (`UIGraphicsGetCurrentContext()`,
    /// `UIBezierPath`, `UIColor.setFill`); the default draws nothing (Drawing/GraphicsContext.swift).
    open func draw(_ rect: CGRect) {}

    /// Updates the layer when it needs display (Core Animation's `CALayerDelegate`), before it
    /// paints: the default does nothing (the view's content is `draw(_:)`'s); a subclass may
    /// set `layer.contents` here, which then shows in place of the view's own content.
    #if canImport(ObjectiveC)
    /// `@objc`, as the layer delegate's requirement is, so `#selector(display(_:))` names it
    /// (Gifu's image view asks whether UIImageView responds to it before calling super).
    @objc open func display(_ layer: CALayer) {}
    #else
    open func display(_ layer: CALayer) {}
    #endif

    /// Renders the view and its subviews into the current graphics context at `rect` (a
    /// snapshot for an image renderer: EnvironmentOverrides' screenshot, decision 0021). The
    /// layer tree paints as the host paints it, scaled to the rect; `afterScreenUpdates` is
    /// accepted (there is no pending update to wait for in a recording).
    @discardableResult
    open func drawHierarchy(in rect: CGRect, afterScreenUpdates: Bool) -> Bool {
        guard let context = UIGraphicsGetCurrentContext() else { return false }
        var list = DisplayList()
        let origin = context.paintOrigin
        let scale = bounds.width > 0 && bounds.height > 0 ? CGSize(width: rect.width / bounds.width, height: rect.height / bounds.height) : CGSize(width: 1, height: 1)
        let scales = scale.width != 1 || scale.height != 1
        if scales {
            list.append(.save)
            list.append(.concat(CGAffineTransform(translationX: origin.x + rect.minX, y: origin.y + rect.minY).scaledBy(x: scale.width, y: scale.height).translatedBy(x: -origin.x - rect.minX, y: -origin.y - rect.minY)))
        }
        layer.paint(into: &list, context: PaintContext(origin: CGPoint(x: origin.x + rect.minX - frame.minX, y: origin.y + rect.minY - frame.minY), scale: context.scale),
                    style: traitCollection.userInterfaceStyle)
        if scales { list.append(.restore) }
        context.append(painted: list)
        return true
    }

    /// Paints the view's own content (labels, images) at the layer's coordinates; the built-in
    /// views override this in place of `draw(_:)`. The default runs `draw(_:)`.
    func drawContent(into list: inout DisplayList, context: PaintContext, style: UIUserInterfaceStyle) {
        drawCustomContent(into: &list, context: context)
        _hostedPaint(into: &list, context: context)
    }

    /// What `draw(_:)` last recorded, kept until `setNeedsDisplay`, a size change or another
    /// appearance (UIKit keeps the layer's backing store the same way).
    final class DrawingCache {
        var commands: [DisplayCommand]
        let scale: CGFloat
        let style: UIUserInterfaceStyle
        let usesBlending: Bool
        init(commands: [DisplayCommand], scale: CGFloat, style: UIUserInterfaceStyle, usesBlending: Bool) {
            self.commands = commands; self.scale = scale; self.style = style; self.usesBlending = usesBlending
        }
    }
    var drawingCache: DrawingCache?

    // MARK: Coordinate conversion

    open func convert(_ point: CGPoint, to view: UIView?) -> CGPoint { layer.convert(point, to: view?.layer) }
    open func convert(_ point: CGPoint, from view: UIView?) -> CGPoint { layer.convert(point, from: view?.layer) }
    open func convert(_ rect: CGRect, to view: UIView?) -> CGRect { layer.convert(rect, to: view?.layer) }
    open func convert(_ rect: CGRect, from view: UIView?) -> CGRect { layer.convert(rect, from: view?.layer) }

    // MARK: Hit testing and input

    open var isUserInteractionEnabled = true
    open var isMultipleTouchEnabled = false
    open var isExclusiveTouch = false

    /// Whether points outside the bounds cannot hit descendants (scroll views clip).
    var clipsHitTesting: Bool { false }

    /// The finger lifted after this view left its window: it gets no `touchesEnded`, so a control
    /// stops its press here instead, with no action sent.
    func pressDidEndOutsideWindow() {}

    /// The deepest descendant that should receive a touch at `point` (in this view's coordinates).
    open func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        guard isUserInteractionEnabled, !isHidden, alpha > 0.01 else { return nil }
        let inside = self.point(inside: point, with: event)
        guard inside || !clipsToBounds else { return nil }
        for subview in subviews.reversed() {
            let local = convert(point, to: subview)
            if let hit = subview.hitTest(local, with: event) { return hit }
        }
        return inside ? self : nil
    }

    open func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.contains(point)
    }

    private var storedGestureRecognizers: [UIGestureRecognizer]?

    /// The recognizers attached to the view (nil when there are none). Setting it, as UIKit
    /// allows, detaches the recognizers the new array leaves out and attaches the ones it adds
    /// (Dime removes its pan by name with `gestureRecognizers?.removeAll(where:)`).
    open var gestureRecognizers: [UIGestureRecognizer]? {
        get { storedGestureRecognizers }
        set {
            var kept: [UIGestureRecognizer] = []
            for recognizer in newValue ?? [] where !kept.contains(where: { $0 === recognizer }) { kept.append(recognizer) }
            for old in storedGestureRecognizers ?? [] where !kept.contains(where: { $0 === old }) && old.view === self {
                old.view = nil
            }
            storedGestureRecognizers = kept.isEmpty ? nil : kept
            for recognizer in kept where recognizer.view !== self {
                recognizer.view?.removeGestureRecognizer(recognizer)
                recognizer.view = self
            }
        }
    }
    /// The interactions (Events/Hover.swift).
    var storedInteractions: [any UIInteraction] = []

    open func addGestureRecognizer(_ recognizer: UIGestureRecognizer) {
        recognizer.view?.removeGestureRecognizer(recognizer)
        storedGestureRecognizers = (storedGestureRecognizers ?? []) + [recognizer]
        recognizer.view = self
    }

    open func removeGestureRecognizer(_ recognizer: UIGestureRecognizer) {
        storedGestureRecognizers?.removeAll { $0 === recognizer }
        if storedGestureRecognizers?.isEmpty == true { storedGestureRecognizers = nil }
        recognizer.view = nil
    }

    // `@objc dynamic` with the runtime, so an app can override it from an extension
    // (Runestone's `extension TextView: UIGestureRecognizerDelegate`): a Swift class's member
    // needs `dynamic` for that, where UIKit's, declared in Objective-C, doesn't.
    #if canImport(ObjectiveC)
    @objc dynamic open func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { true }
    #else
    open func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { true }
    #endif

    // MARK: Accessibility

    open var isAccessibilityElement = false
    open var accessibilityLabel: String?
    open var accessibilityValue: String?
    open var accessibilityHint: String?
    open var accessibilityTraits: UIAccessibilityTraits = .none
    open var accessibilityElementsHidden = false
    /// The identifier the scene reports this view under in its semantics tree.
    lazy var semanticsIdentifier: Int = UIKitScene.nextSemanticsIdentifier()
    /// The rest of the accessibility properties (Views/UIAccessibility.swift).
    let accessibilityState = ViewAccessibilityState()

    /// Subclasses add their state to the semantics node (a switch's `isOn`, a text field's
    /// input, a slider's range).
    func decorateSemantics(_ node: inout SemanticsNode) {}

    /// Assistive technology activated this element (a button press); true when handled.
    @discardableResult
    open func accessibilityActivate() -> Bool {
        guard let control = self as? UIControl else { return false }
        control.sendActions(for: [.touchUpInside, .primaryActionTriggered])
        return true
    }

    /// Assistive technology adjusted this element (an adjustable's swipe up or down).
    open func accessibilityIncrement() {}
    open func accessibilityDecrement() {}
    func accessibilitySetValue(_ value: Double) {}
    /// The custom actions assistive technology offers on this element.
    open var accessibilityCustomActions: [UIAccessibilityCustomAction]? {
        get { accessibilityState.customActions }
        set { accessibilityState.customActions = newValue; UIKitScene.shared.setNeedsFrame() }
    }

    /// The elements this container exposes, in order, in place of its subviews' elements
    /// (views, or anything else, which is skipped); nil walks the subviews in paint order.
    open var accessibilityElements: [Any]? {
        get { accessibilityState.elements }
        set { accessibilityState.elements = newValue; UIKitScene.shared.setNeedsFrame() }
    }

    /// A modal view hides its siblings from assistive technology.
    open var accessibilityViewIsModal: Bool {
        get { accessibilityState.isModal }
        set { accessibilityState.isModal = newValue; UIKitScene.shared.setNeedsFrame() }
    }

    /// The element's frame for assistive technology, in the window's coordinates (the view's
    /// frame unless set).
    open var accessibilityFrame: CGRect {
        get { accessibilityState.frame ?? convert(bounds, to: nil) }
        set { accessibilityState.frame = newValue; UIKitScene.shared.setNeedsFrame() }
    }

    open var shouldGroupAccessibilityChildren: Bool {
        get { accessibilityState.groupsChildren }
        set { accessibilityState.groupsChildren = newValue }
    }

    open var accessibilityContainerType: UIAccessibilityContainerType {
        get { accessibilityState.containerType }
        set { accessibilityState.containerType = newValue }
    }

    open var accessibilityNavigationStyle: UIAccessibilityNavigationStyle {
        get { accessibilityState.navigationStyle }
        set { accessibilityState.navigationStyle = newValue }
    }

    open var accessibilityIgnoresInvertColors: Bool {
        get { accessibilityState.ignoresInvertColors }
        set { accessibilityState.ignoresInvertColors = newValue }
    }

    open var accessibilityLanguage: String? {
        get { accessibilityState.language }
        set { accessibilityState.language = newValue }
    }

    /// Assistive technology asked to dismiss (the two-finger scrub): a view that handles it
    /// returns true; the default asks the superview.
    open func accessibilityPerformEscape() -> Bool { superview?.accessibilityPerformEscape() ?? false }

    /// The two-finger double tap: a view that handles it returns true; the default asks the
    /// superview.
    open func accessibilityPerformMagicTap() -> Bool { superview?.accessibilityPerformMagicTap() ?? false }

    /// The custom action named `name` on this element, run; true when it ran and succeeded.
    func performAccessibilityCustomAction(named name: String) -> Bool {
        guard let action = accessibilityCustomActions?.first(where: { $0.name == name }) else { return false }
        return action.perform()
    }


    // MARK: Hosting SPI (App/HostingViewSPI.swift)

    /// Paints a hosted scene at the view's origin (SwiftUIWeb's `UIHostingController`); the
    /// default paints nothing. `drawContent` calls this after `draw(_:)`.
    open func _hostedPaint(into list: inout DisplayList, context: PaintContext) {}
    /// The hosted scene's accessibility elements, frames in the view's coordinates, or nil for a
    /// view that hosts nothing (its subviews are walked instead).
    open func _hostedSemantics() -> [SemanticsNode]? { nil }
    /// Whether the hosted scene owns the element with this identifier.
    open func _hostedHandles(semanticsIdentifier: Int) -> Bool { false }
    open func _hostedActivate(semanticsIdentifier: Int) {}
    open func _hostedAdjust(semanticsIdentifier: Int, increment: Bool) {}
    open func _hostedSetValue(semanticsIdentifier: Int, value: Double) {}
    open func _hostedPerformAccessibilityAction(semanticsIdentifier: Int, name: String) {}
    /// The hosted scene's queued accessibility events (announcements, focus moves).
    open func _hostedTakeAccessibilityEvents() -> [AccessibilityEvent] { [] }
    open func _hostedFocus(semanticsIdentifier: Int?, keyboard: Bool) {}
    open func _hostedBlur(semanticsIdentifier: Int) {}
    open func _hostedTextField(_ semanticsIdentifier: Int, didChange text: String) {}
    open func _hostedTextFieldDidSubmit(_ semanticsIdentifier: Int) {}
    open func _hostedTextField(_ semanticsIdentifier: Int, focused: Bool) {}
    /// The hosted scene's text field with keyboard focus.
    open var _hostedFocusedTextFieldIdentifier: Int? { nil }
    /// Advances the hosted scene's clocks; true while it needs another frame.
    open func _hostedAdvanceFrame(elapsed: Double) -> Bool { false }
    /// Whether the hosted content still animates or has work pending after a frame: an
    /// animation it started during the frame's render needs the next one.
    open var _hostedIsAnimating: Bool { false }
    /// A wheel scroll at `point` (the view's coordinates); true when the hosted scene took it.
    open func _hostedScrollWheel(by delta: CGSize, at point: CGPoint) -> Bool { false }

    // MARK: Nested types

    public struct AutoresizingMask: OptionSet, Hashable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let flexibleLeftMargin = AutoresizingMask(rawValue: 1)
        public static let flexibleWidth = AutoresizingMask(rawValue: 2)
        public static let flexibleRightMargin = AutoresizingMask(rawValue: 4)
        public static let flexibleTopMargin = AutoresizingMask(rawValue: 8)
        public static let flexibleHeight = AutoresizingMask(rawValue: 16)
        public static let flexibleBottomMargin = AutoresizingMask(rawValue: 32)
    }

    public enum ContentMode: Int, Sendable {
        case scaleToFill = 0, scaleAspectFit, scaleAspectFill, redraw, center, top, bottom, left, right
        case topLeft, topRight, bottomLeft, bottomRight
    }

    public enum TintAdjustmentMode: Int, Sendable {
        case automatic = 0, normal, dimmed
    }

    public struct AnimationOptions: OptionSet, Hashable, Sendable {
        public let rawValue: UInt
        public init(rawValue: UInt) { self.rawValue = rawValue }
        public static let layoutSubviews = AnimationOptions(rawValue: 1 << 0)
        public static let allowUserInteraction = AnimationOptions(rawValue: 1 << 1)
        public static let beginFromCurrentState = AnimationOptions(rawValue: 1 << 2)
        public static let `repeat` = AnimationOptions(rawValue: 1 << 3)
        public static let autoreverse = AnimationOptions(rawValue: 1 << 4)
        public static let overrideInheritedDuration = AnimationOptions(rawValue: 1 << 5)
        public static let overrideInheritedCurve = AnimationOptions(rawValue: 1 << 6)
        public static let allowAnimatedContent = AnimationOptions(rawValue: 1 << 7)
        public static let showHideTransitionViews = AnimationOptions(rawValue: 1 << 8)
        public static let overrideInheritedOptions = AnimationOptions(rawValue: 1 << 9)
        public static let curveEaseInOut = AnimationOptions(rawValue: 0 << 16)
        public static let curveEaseIn = AnimationOptions(rawValue: 1 << 16)
        public static let curveEaseOut = AnimationOptions(rawValue: 2 << 16)
        public static let curveLinear = AnimationOptions(rawValue: 3 << 16)
        // The transitions `transition(with:duration:options:...)` takes; here each applies its
        // changes at once (Kingfisher's image transitions name the flips).
        public static let transitionNone = AnimationOptions(rawValue: 0 << 20)
        public static let transitionFlipFromLeft = AnimationOptions(rawValue: 1 << 20)
        public static let transitionFlipFromRight = AnimationOptions(rawValue: 2 << 20)
        public static let transitionCurlUp = AnimationOptions(rawValue: 3 << 20)
        public static let transitionCurlDown = AnimationOptions(rawValue: 4 << 20)
        public static let transitionCrossDissolve = AnimationOptions(rawValue: 5 << 20)
        public static let transitionFlipFromTop = AnimationOptions(rawValue: 6 << 20)
        public static let transitionFlipFromBottom = AnimationOptions(rawValue: 7 << 20)
        public static let preferredFramesPerSecondDefault = AnimationOptions(rawValue: 0 << 24)
        public static let preferredFramesPerSecond60 = AnimationOptions(rawValue: 3 << 24)
        public static let preferredFramesPerSecond30 = AnimationOptions(rawValue: 7 << 24)
    }

    // MARK: Animation (Layers/LayerAnimation.swift)

    /// Whether animation blocks animate (`setAnimationsEnabled`).
    public private(set) static var areAnimationsEnabled = true
    public class func setAnimationsEnabled(_ enabled: Bool) { areAnimationsEnabled = enabled }

    /// Runs `animations` recording the layer changes it makes as an animation of `duration`
    /// seconds after `delay`, with the curve `options` name (ease in-out by default); the model
    /// takes the new values at once and painting interpolates. `completion` runs when the
    /// animation ends (at once when nothing animated).
    open class func animate(withDuration duration: Double, delay: Double = 0, options: AnimationOptions = [], animations: @escaping () -> Void, completion: ((Bool) -> Void)? = nil) {
        run(duration: duration, delay: delay, curve: options.curve, options: options, animations: animations, completion: completion)
    }

    open class func animate(withDuration duration: Double, animations: @escaping () -> Void) {
        run(duration: duration, delay: 0, curve: .easeInOut, animations: animations, completion: nil)
    }

    open class func animate(withDuration duration: Double, delay: Double, usingSpringWithDamping damping: CGFloat, initialSpringVelocity velocity: CGFloat,
                            options: AnimationOptions = [], animations: @escaping () -> Void, completion: ((Bool) -> Void)? = nil) {
        run(duration: duration, delay: delay, curve: .spring(damping: Double(damping), velocity: Double(velocity)), options: options, animations: animations, completion: completion)
    }

    /// A spring described by its duration and bounce, as SwiftUI's `Spring(duration:bounce:)`
    /// (iOS 17; swift-navigation's `UIKitAnimation` springs come this way): a bounce of 0 settles
    /// without overshoot, larger ones overshoot more (the damping ratio is 1 − bounce), and a
    /// negative bounce settles as 0 does (this spring is at most critically damped).
    open class func animate(springDuration duration: Double = 0.5, bounce: CGFloat = 0, initialSpringVelocity velocity: CGFloat = 0, delay: Double = 0,
                            options: AnimationOptions = [], animations: () -> Void, completion: ((Bool) -> Void)? = nil) {
        let damping = bounce >= 0 ? 1 - Double(bounce) : 1 / (1 + Double(bounce))
        run(duration: duration, delay: delay, curve: .spring(damping: damping, velocity: Double(velocity)), options: options, animations: animations, completion: completion)
    }

    /// A transition (cross dissolve, flips): the changes apply at once; `completion` runs when
    /// the duration has passed.
    open class func transition(with view: UIView, duration: Double, options: AnimationOptions = [], animations: (() -> Void)?, completion: ((Bool) -> Void)? = nil) {
        animations?()
        if let completion {
            if duration > 0 { UIKitScene.shared.schedule(after: duration) { completion(true) } } else { completion(true) }
        }
    }

    /// Repeats the animations inside an animation block `count` times, playing back each time when
    /// `autoreverses` (here the enclosing block's whole animation repeats).
    open class func modifyAnimations(withRepeatCount count: CGFloat, autoreverses: Bool, animations: () -> Void) {
        if let group = UIViewAnimationContext.current {
            group.repeatCount = Double(count)
            group.autoreverses = autoreverses
        }
        animations()
    }

    /// Runs `actions` with animation recording off, inside an animation block or not.
    open class func performWithoutAnimation(_ actions: () -> Void) {
        let previous = UIViewAnimationContext.disabled
        UIViewAnimationContext.disabled = true
        actions()
        UIViewAnimationContext.disabled = previous
    }

    /// Runs `animations` as an animation with a property animator's timing curve (SwiftUI's
    /// `UIView.animate(_:changes:completion:)` comes through here with a SwiftUI animation's).
    public class func _animate(duration: Double, delay: Double, timing: any UITimingCurveProvider, options: AnimationOptions = [],
                               animations: () -> Void, completion: ((Bool) -> Void)?) {
        run(duration: duration, delay: delay, curve: timing.animationCurve.curve, options: options, animations: animations, completion: completion)
    }

    private class func run(duration: Double, delay: Double, curve: UIKitWebCore.AnimationCurve, options: AnimationOptions = [], animations: () -> Void, completion: ((Bool) -> Void)?) {
        guard areAnimationsEnabled, !UIViewAnimationContext.disabled, duration + delay > 0 else {
            animations()
            completion?(true)
            return
        }
        let group = UIViewAnimationGroup(duration: duration, delay: delay, curve: curve)
        group.completion = completion
        // `.repeat` plays for ever (its completion never comes), `.autoreverse` plays back each
        // odd cycle, `.beginFromCurrentState` starts a running property from where it shows.
        if options.contains(.repeat) { group.repeatCount = .infinity }
        group.autoreverses = options.contains(.autoreverse)
        group.beginsFromCurrentState = options.contains(.beginFromCurrentState)
        let outer = UIViewAnimationContext.current
        UIViewAnimationContext.current = group
        animations()
        UIViewAnimationContext.current = outer
        if group.entries.isEmpty {
            // Nothing animated: the completion still waits the duration out, as UIKit's does.
            UIKitScene.shared.schedule(after: duration + delay) { completion?(true) }
            return
        }
        UIKitScene.shared.add(group)
    }
}

extension UIView {
    /// The named timing curves (`UIViewPropertyAnimator(duration:curve:)`).
    public enum AnimationCurve: Int, Sendable { case easeInOut = 0, easeIn, easeOut, linear }
}

extension UIView.AnimationOptions {
    /// The timing curve the options name.
    var curve: UIKitWebCore.AnimationCurve {
        let bits = rawValue & (3 << 16)
        switch bits {
        case UIView.AnimationOptions.curveEaseIn.rawValue: return .easeIn
        case UIView.AnimationOptions.curveEaseOut.rawValue: return .easeOut
        case UIView.AnimationOptions.curveLinear.rawValue: return .linear
        default: return .easeInOut
        }
    }
}

/// The reading direction a view lays out for.
public enum UISemanticContentAttribute: Int, Sendable {
    case unspecified = 0, playback, spatial, forceLeftToRight, forceRightToLeft
}

/// Accessibility traits a view reports.
public struct UIAccessibilityTraits: OptionSet, Hashable, Sendable {
    public let rawValue: UInt64
    public init(rawValue: UInt64) { self.rawValue = rawValue }
    public static let none = UIAccessibilityTraits([])
    public static let button = UIAccessibilityTraits(rawValue: 1 << 0)
    public static let link = UIAccessibilityTraits(rawValue: 1 << 1)
    public static let image = UIAccessibilityTraits(rawValue: 1 << 2)
    public static let selected = UIAccessibilityTraits(rawValue: 1 << 3)
    public static let playsSound = UIAccessibilityTraits(rawValue: 1 << 4)
    public static let keyboardKey = UIAccessibilityTraits(rawValue: 1 << 5)
    public static let staticText = UIAccessibilityTraits(rawValue: 1 << 6)
    public static let summaryElement = UIAccessibilityTraits(rawValue: 1 << 7)
    public static let notEnabled = UIAccessibilityTraits(rawValue: 1 << 8)
    public static let updatesFrequently = UIAccessibilityTraits(rawValue: 1 << 9)
    public static let searchField = UIAccessibilityTraits(rawValue: 1 << 10)
    public static let startsMediaSession = UIAccessibilityTraits(rawValue: 1 << 11)
    public static let adjustable = UIAccessibilityTraits(rawValue: 1 << 12)
    public static let allowsDirectInteraction = UIAccessibilityTraits(rawValue: 1 << 13)
    public static let causesPageTurn = UIAccessibilityTraits(rawValue: 1 << 14)
    public static let header = UIAccessibilityTraits(rawValue: 1 << 16)
    public static let tabBar = UIAccessibilityTraits(rawValue: 1 << 17)
    public static let toggleButton = UIAccessibilityTraits(rawValue: 1 << 20)
}
