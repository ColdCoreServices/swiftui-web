// Storyboard scenes from the app's manifest: scripts/assets.py keeps each .storyboard as its XML
// tree (`AssetCatalog.storyboards`), and this builds a scene's controller and views from it as
// UIKit's nib loading does. Built: view controllers (a custom class through `init(coder:)`),
// views and buttons with their frames, colours, autoresizing masks and button states, the
// constraints between them and to the safe area, margins and top and bottom layout guides,
// button actions, and `awakeFromNib`. Any other view element becomes an empty view of its frame,
// reported once per build through `UIStoryboard.reportSkipped`.
import WebFoundation

struct StoryboardScene {
    let storyboard: UIStoryboard
    let element: InterfaceNode
}

/// The coder a storyboard controller or custom view is made with. It holds only the integers a
/// class needs while it is made (a button's `UIButtonType`, Apple's archive key); the builder
/// applies the element's other settings after the object is made.
final class StoryboardCoder: NSCoder {
    private let integers: [String: Int]
    init(integers: [String: Int] = [:]) {
        self.integers = integers
        super.init()
    }
    override var allowsKeyedCoding: Bool { true }
    override func containsValue(forKey key: String) -> Bool { integers[key] != nil }
    override func decodeObject(forKey key: String) -> Any? { nil }
    override func decodeBool(forKey key: String) -> Bool { false }
    override func decodeInteger(forKey key: String) -> Int { integers[key] ?? 0 }
    override func decodeDouble(forKey key: String) -> Double { 0 }
}

@preconcurrency @MainActor
final class StoryboardBuilder {
    private let storyboard: UIStoryboard
    private var objects: [String: AnyObject] = [:]
    private var pendingConstraints: [(holder: UIView, element: InterfaceNode)] = []
    private var pendingActions: [(control: UIControl, element: InterfaceNode)] = []
    private var madeViews: [UIView] = []
    private var reported: Set<String> = []

    init(storyboard: UIStoryboard) {
        self.storyboard = storyboard
    }

    static func controllerElements(in document: InterfaceNode) -> [InterfaceNode] {
        var found: [InterfaceNode] = []
        for scenes in document.children where scenes.tag == "scenes" {
            for scene in scenes.children where scene.tag == "scene" {
                for objects in scene.children where objects.tag == "objects" {
                    found += objects.children.filter { $0.attributes["sceneMemberID"] == "viewController" }
                }
            }
        }
        return found
    }

    static func initialController(in document: InterfaceNode) -> InterfaceNode? {
        guard let id = document.attributes["initialViewController"] else { return nil }
        return controllerElements(in: document).first { $0.attributes["id"] == id }
    }

    static func controller(identifier: String, in document: InterfaceNode) -> InterfaceNode? {
        controllerElements(in: document).first { $0.attributes["storyboardIdentifier"] == identifier }
    }

    func controller(of element: InterfaceNode, creator: ((NSCoder) -> UIViewController?)?) -> UIViewController? {
        let coder = StoryboardCoder()
        var made = creator?(coder)
        if made == nil, let className = element.attributes["customClass"] {
            if let type = Self.classNamed(className, module: element.attributes["customModule"]) as? UIViewController.Type {
                made = type.init(coder: coder)
            } else {
                report("Unknown class \(className) in Interface Builder file.")
            }
        }
        if made == nil {
            if element.tag != "viewController" {
                report("UIStoryboard: \(element.tag) is not built yet; a plain view controller stands in")
            }
            made = UIViewController(nibName: nil, bundle: nil)
        }
        made?.storyboardScene = StoryboardScene(storyboard: storyboard, element: element)
        made?.sendAwakeFromNib()
        return made
    }

    func view(of element: InterfaceNode, for controller: UIViewController) -> UIView? {
        guard let viewElement = element.children.first(where: { $0.attributes["key"] == "view" }) else { return nil }
        if let id = element.attributes["id"] { objects[id] = controller }
        let view = makeView(viewElement)
        addControllerLayoutGuides(of: element, to: view)
        connectConstraints()
        connectActions()
        for connections in element.children where connections.tag == "connections" { reportUnmade(connections.children) }
        // Each view hears awakeFromNib once the scene's views, constraints and actions are in place.
        for made in madeViews { made.sendAwakeFromNib() }
        madeViews = []
        return view
    }

    private func makeView(_ element: InterfaceNode) -> UIView {
        let (view, standsIn) = instantiate(element)
        madeViews.append(view)
        if let id = element.attributes["id"] { objects[id] = view }
        apply(element, to: view)
        for child in element.children {
            switch child.tag {
            case "subviews":
                for subview in child.children { view.addSubview(makeView(subview)) }
            case "constraints":
                pendingConstraints += child.children.map { (view, $0) }
            case "connections":
                if let control = view as? UIControl {
                    pendingActions += child.children.filter { $0.tag == "action" }.map { (control, $0) }
                    reportUnmade(child.children.filter { $0.tag != "action" })
                } else {
                    reportUnmade(child.children)
                }
            case "viewLayoutGuide":
                guard let id = child.attributes["id"] else { break }
                switch child.attributes["key"] {
                case "safeArea": objects[id] = view.safeAreaLayoutGuide
                case "margins": objects[id] = view.layoutMarginsGuide
                default: report("UIStoryboard: layout guide \(child.attributes["key"] ?? "") is not built yet; its constraints are left out")
                }
            case "rect", "color", "autoresizingMask", "state":
                break
            default:
                // A stand-in's own children were never going to apply; its element is reported already.
                if !standsIn { report("UIStoryboard: \(child.tag) is not applied yet") }
            }
        }
        return view
    }

    private func reportUnmade(_ connections: [InterfaceNode]) {
        for connection in connections {
            switch connection.tag {
            case "outlet", "outletCollection": report("UIStoryboard: outlets are not connected yet")
            case "segue": report("UIStoryboard: segues are not built yet")
            default: report("UIStoryboard: \(connection.tag) connections are not made yet")
            }
        }
    }

    /// The controller's top and bottom layout guides (Xcode 8 and earlier): the top one spans the
    /// root view's top to its safe area's top, the bottom one its safe area's bottom to its bottom.
    private func addControllerLayoutGuides(of element: InterfaceNode, to root: UIView) {
        for guides in element.children where guides.tag == "layoutGuides" {
            for child in guides.children where child.tag == "viewControllerLayoutGuide" {
                guard let id = child.attributes["id"], let type = child.attributes["type"], type == "top" || type == "bottom" else { continue }
                let guide = UILayoutGuide()
                root.addLayoutGuide(guide)
                let safeArea = root.safeAreaLayoutGuide
                NSLayoutConstraint.activate([
                    guide.leadingAnchor.constraint(equalTo: root.leadingAnchor),
                    guide.trailingAnchor.constraint(equalTo: root.trailingAnchor),
                    type == "top" ? guide.topAnchor.constraint(equalTo: root.topAnchor) : guide.topAnchor.constraint(equalTo: safeArea.bottomAnchor),
                    type == "top" ? guide.bottomAnchor.constraint(equalTo: safeArea.topAnchor) : guide.bottomAnchor.constraint(equalTo: root.bottomAnchor),
                ])
                objects[id] = guide
            }
        }
    }

    private func instantiate(_ element: InterfaceNode) -> (UIView, standsIn: Bool) {
        let frame = Self.rect(element, key: "frame") ?? .zero
        let buttonType = Self.buttonTypes[element.attributes["buttonType"] ?? "custom"] ?? .custom
        if let className = element.attributes["customClass"] {
            if let type = Self.classNamed(className, module: element.attributes["customModule"]) as? UIView.Type {
                let coder = StoryboardCoder(integers: element.tag == "button" ? ["UIButtonType": buttonType.rawValue] : [:])
                if let view = type.init(coder: coder) {
                    view.frame = frame
                    return (view, false)
                }
                report("UIStoryboard: \(className) made no view with init(coder:); a plain \(element.tag) stands in")
            } else {
                report("Unknown class \(className) in Interface Builder file.")
            }
        }
        switch element.tag {
        case "view":
            return (UIView(frame: frame), false)
        case "button":
            let button = UIButton(type: buttonType)
            button.frame = frame
            return (button, false)
        default:
            report("UIStoryboard: \(element.tag) is not built yet; an empty view stands in")
            return (UIView(frame: frame), true)
        }
    }

    private func apply(_ element: InterfaceNode, to view: UIView) {
        let attributes = element.attributes
        if attributes["translatesAutoresizingMaskIntoConstraints"] == "NO" { view.translatesAutoresizingMaskIntoConstraints = false }
        if attributes["hidden"] == "YES" { view.isHidden = true }
        if attributes["userInteractionEnabled"] == "NO" { view.isUserInteractionEnabled = false }
        if attributes["clipsSubviews"] == "YES" { view.clipsToBounds = true }
        if let alpha = Self.number(attributes["alpha"]) { view.alpha = alpha }
        if let tag = attributes["tag"].flatMap({ Int($0) }) { view.tag = tag }
        for child in element.children {
            switch (child.tag, child.attributes["key"]) {
            case ("color", "backgroundColor"?):
                view.backgroundColor = color(child)
            case ("color", "tintColor"?):
                if let tint = color(child) { view.tintColor = tint }
            case ("autoresizingMask", _):
                view.autoresizingMask = Self.autoresizingMask(child)
            case ("state", let key?):
                if let button = view as? UIButton, let state = Self.states[key] { apply(child, to: button, for: state) }
            default:
                break
            }
        }
    }

    private func apply(_ element: InterfaceNode, to button: UIButton, for state: UIControl.State) {
        if let title = element.attributes["title"] { button.setTitle(title, for: state) }
        // `catalog="system"` names an SF Symbol, which the asset catalog does not hold.
        let image: (String) -> UIImage? = element.attributes["catalog"] == "system" ? { UIImage(systemName: $0) } : { UIImage(named: $0) }
        if let name = element.attributes["image"] { button.setImage(image(name), for: state) }
        if let name = element.attributes["backgroundImage"] { button.setBackgroundImage(image(name), for: state) }
        for child in element.children where child.tag == "color" && child.attributes["key"] == "titleColor" {
            button.setTitleColor(color(child), for: state)
        }
    }

    private func connectConstraints() {
        for (holder, element) in pendingConstraints {
            let attributes = element.attributes
            // Interface Builder's "Remove at build time": iOS never has the constraint at run time.
            guard attributes["placeholder"] != "YES" else { continue }
            guard let firstAttribute = Self.layoutAttributes[attributes["firstAttribute"] ?? ""] else { continue }
            let first: AnyObject? = attributes["firstItem"].map { objects[$0] } ?? holder
            let second: AnyObject? = attributes["secondItem"].flatMap { objects[$0] }
            guard let first, attributes["secondItem"] == nil || second != nil else {
                report("UIStoryboard: constraint \(attributes["id"] ?? "") names an object that is not built; it is left out")
                continue
            }
            let constraint = NSLayoutConstraint(
                item: first, attribute: firstAttribute, relatedBy: Self.relations[attributes["relation"] ?? ""] ?? .equal,
                toItem: second, attribute: Self.layoutAttributes[attributes["secondAttribute"] ?? ""] ?? .notAnAttribute,
                multiplier: Self.multiplier(attributes["multiplier"]), constant: Self.number(attributes["constant"]) ?? 0)
            if let priority = Self.number(attributes["priority"]) { constraint.priority = UILayoutPriority(Float(priority)) }
            constraint.identifier = attributes["identifier"]
            holder.addConstraint(constraint)
        }
        pendingConstraints = []
    }

    private func connectActions() {
        #if canImport(ObjectiveC)
        for (control, element) in pendingActions {
            guard let selector = element.attributes["selector"], let events = Self.events[element.attributes["eventType"] ?? ""] else { continue }
            control.addTarget(element.attributes["destination"].flatMap { objects[$0] }, action: Selector(selector), for: events)
        }
        #else
        if !pendingActions.isEmpty { report("UIStoryboard: actions need the Objective-C runtime; they are not connected") }
        #endif
        pendingActions = []
    }

    private func report(_ line: String) {
        if reported.insert(line).inserted { UIStoryboard.reportSkipped(line) }
    }

    /// The class a storyboard names: in its module, else in the app's module (a target-provided
    /// module may be named differently when the app is built here), else by its bare name.
    static func classNamed(_ name: String, module: String?) -> AnyClass? {
        var candidates: [String] = []
        if let module { candidates.append(module + "." + name) }
        if let delegate = UIApplication.shared.delegate, let appModule = String(reflecting: type(of: delegate)).split(separator: ".").first,
           String(appModule) != module {
            candidates.append(appModule + "." + name)
        }
        candidates.append(name)
        for candidate in candidates {
            if let found = _typeByName(candidate) as? AnyClass { return found }
        }
        return NSClassFromString(name)
    }

    private func color(_ element: InterfaceNode) -> UIColor? {
        let attributes = element.attributes
        let alpha = Self.number(attributes["alpha"]) ?? 1
        if let white = Self.number(attributes["white"]) { return UIColor(white: white, alpha: alpha) }
        if let red = Self.number(attributes["red"]), let green = Self.number(attributes["green"]), let blue = Self.number(attributes["blue"]) {
            return UIColor(red: red, green: green, blue: blue, alpha: alpha)
        }
        if let name = attributes["systemColor"] ?? attributes["cocoaTouchSystemColor"] {
            if let system = Self.systemColors[name] { return system }
            if let resource = systemColorResource(name).flatMap(color) { return resource }
            report("UIStoryboard: colour \(name) is not known; it is left out")
            return nil
        }
        if let name = attributes["name"] { return UIColor(named: name) }
        return nil
    }

    private func systemColorResource(_ name: String) -> InterfaceNode? {
        guard let document = storyboard.document else { return nil }
        return document.children.filter { $0.tag == "resources" }.flatMap(\.children)
            .first { $0.tag == "systemColor" && $0.attributes["name"] == name }?.children.first { $0.tag == "color" }
    }

    private static func number(_ text: String?) -> CGFloat? {
        text.flatMap { Double($0) }.map { CGFloat($0) }
    }

    /// `2:1` or `0.5`.
    private static func multiplier(_ text: String?) -> CGFloat {
        guard let text else { return 1 }
        let parts = text.split(separator: ":").compactMap { Double($0) }
        if parts.count == 2, parts[1] != 0 { return CGFloat(parts[0] / parts[1]) }
        return number(text) ?? 1
    }

    private static func rect(_ element: InterfaceNode, key: String) -> CGRect? {
        guard let rect = element.children.first(where: { $0.tag == "rect" && $0.attributes["key"] == key }) else { return nil }
        return CGRect(x: number(rect.attributes["x"]) ?? 0, y: number(rect.attributes["y"]) ?? 0,
                      width: number(rect.attributes["width"]) ?? 0, height: number(rect.attributes["height"]) ?? 0)
    }

    private static func autoresizingMask(_ element: InterfaceNode) -> UIView.AutoresizingMask {
        var mask: UIView.AutoresizingMask = []
        for (attribute, flag) in autoresizingFlags where element.attributes[attribute] == "YES" { mask.insert(flag) }
        return mask
    }

    private static let autoresizingFlags: [(String, UIView.AutoresizingMask)] = [
        ("flexibleMinX", .flexibleLeftMargin), ("widthSizable", .flexibleWidth), ("flexibleMaxX", .flexibleRightMargin),
        ("flexibleMinY", .flexibleTopMargin), ("heightSizable", .flexibleHeight), ("flexibleMaxY", .flexibleBottomMargin),
    ]

    private static let buttonTypes: [String: UIButton.ButtonType] = [
        "custom": .custom, "system": .system, "roundedRect": .system, "detailDisclosure": .detailDisclosure,
        "infoLight": .infoLight, "infoDark": .infoDark, "contactAdd": .contactAdd, "close": .close,
    ]

    private static let states: [String: UIControl.State] = [
        "normal": .normal, "highlighted": .highlighted, "selected": .selected, "disabled": .disabled,
    ]

    private static let events: [String: UIControl.Event] = [
        "touchDown": .touchDown, "touchDownRepeat": .touchDownRepeat, "touchDragInside": .touchDragInside,
        "touchDragOutside": .touchDragOutside, "touchDragEnter": .touchDragEnter, "touchDragExit": .touchDragExit,
        "touchUpInside": .touchUpInside, "touchUpOutside": .touchUpOutside, "touchCancel": .touchCancel,
        "valueChanged": .valueChanged, "primaryActionTriggered": .primaryActionTriggered, "editingDidBegin": .editingDidBegin,
        "editingChanged": .editingChanged, "editingDidEnd": .editingDidEnd, "editingDidEndOnExit": .editingDidEndOnExit,
    ]

    private static let relations: [String: NSLayoutConstraint.Relation] = [
        "lessThanOrEqual": .lessThanOrEqual, "greaterThanOrEqual": .greaterThanOrEqual,
    ]

    private static let layoutAttributes: [String: NSLayoutConstraint.Attribute] = [
        "left": .left, "right": .right, "top": .top, "bottom": .bottom, "leading": .leading, "trailing": .trailing,
        "width": .width, "height": .height, "centerX": .centerX, "centerY": .centerY,
        "baseline": .lastBaseline, "lastBaseline": .lastBaseline, "firstBaseline": .firstBaseline,
        "leftMargin": .leftMargin, "rightMargin": .rightMargin, "topMargin": .topMargin, "bottomMargin": .bottomMargin,
        "leadingMargin": .leadingMargin, "trailingMargin": .trailingMargin,
        "centerXWithinMargins": .centerXWithinMargins, "centerYWithinMargins": .centerYWithinMargins,
    ]

    private static let systemColors: [String: UIColor] = [
        "systemRedColor": .systemRed, "systemOrangeColor": .systemOrange, "systemYellowColor": .systemYellow,
        "systemGreenColor": .systemGreen, "systemMintColor": .systemMint, "systemTealColor": .systemTeal,
        "systemCyanColor": .systemCyan, "systemBlueColor": .systemBlue, "systemIndigoColor": .systemIndigo,
        "systemPurpleColor": .systemPurple, "systemPinkColor": .systemPink, "systemBrownColor": .systemBrown,
        "systemGrayColor": .systemGray, "systemGray2Color": .systemGray2, "systemGray3Color": .systemGray3,
        "systemGray4Color": .systemGray4, "systemGray5Color": .systemGray5, "systemGray6Color": .systemGray6,
        "labelColor": .label, "secondaryLabelColor": .secondaryLabel, "tertiaryLabelColor": .tertiaryLabel,
        "quaternaryLabelColor": .quaternaryLabel, "placeholderTextColor": .placeholderText, "linkColor": .link,
        "separatorColor": .separator, "opaqueSeparatorColor": .opaqueSeparator,
        "systemBackgroundColor": .systemBackground, "secondarySystemBackgroundColor": .secondarySystemBackground,
        "tertiarySystemBackgroundColor": .tertiarySystemBackground, "systemGroupedBackgroundColor": .systemGroupedBackground,
        "secondarySystemGroupedBackgroundColor": .secondarySystemGroupedBackground,
        "tertiarySystemGroupedBackgroundColor": .tertiarySystemGroupedBackground,
        "systemFillColor": .systemFill, "secondarySystemFillColor": .secondarySystemFill,
        "tertiarySystemFillColor": .tertiarySystemFill, "quaternarySystemFillColor": .quaternarySystemFill,
        "tintColor": .tintColor,
        // The cocoaTouchSystemColor names of storyboards written before Xcode 11.
        "darkTextColor": UIColor(white: 0, alpha: 1), "lightTextColor": UIColor(white: 1, alpha: 0.6),
        "groupTableViewBackgroundColor": .systemGroupedBackground,
    ]
}
