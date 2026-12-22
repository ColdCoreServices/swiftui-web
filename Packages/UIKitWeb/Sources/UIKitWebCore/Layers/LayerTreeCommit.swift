// Retained-layer commits for a viewer that composites the layer tree itself (simflow's scene
// stream; the shape is `LayerCommit` in its `@tapflowio/protocol/scene`). Each layer is sent with
// its model compositing properties and its own drawing, again only when one of them changed, and
// each animation group whole, so an animation crosses once and the viewer runs it with this
// module's formulas. The split mirrors `CALayer.paint` (LayerPainting.swift): what paint derives
// from properties (background, border, clip, shadow, groups) is properties here, and what it
// records from the layer's subclass or view is content, recorded at the layer's sub-pixel phase so
// the viewer's edges round to the same device pixels.

import WebFoundation

@preconcurrency @MainActor
final class LayerTreeCommitter {
    private static var lastID = 0

    static func nextID() -> Int {
        lastID += 1
        return lastID
    }

    private struct SentLayer {
        var props: String
        var content: EncodedDisplayList?
        var contents: EncodedDisplayList?
    }

    private struct SentGroup {
        var shape: String
        var elapsed: Double
        var at: Double
        var running: Bool
    }

    /// The layer id of what the scene paints over its windows (the focus ring, a drag preview); `nextID` starts at 1.
    static let overlayID = 0

    private var layers: [Int: SentLayer] = [:]
    private var groups: [Int: SentGroup] = [:]
    private var size: CGSize?
    private var scale: CGFloat?
    private var anchor: (at: Double, wall: Double)?

    /// One commit's walk: the updates in tree order, the layers and groups it saw.
    @MainActor private struct Walk {
        var updates: [String] = []
        var seen = Set<Int>()
        var groupOrder: [UIViewAnimationGroup] = []
        var groupIDs = Set<Int>()

        mutating func note(_ group: UIViewAnimationGroup) {
            if groupIDs.insert(group.sceneID).inserted { groupOrder.append(group) }
        }
    }

    /// `treeChanged` is false when only the animation clock moved since the last commit: the model, and so every
    /// layer the viewer holds, is as sent, and only the groups are looked at. `overlays` is painted only for a walk.
    func commit(windows: [UIWindow], overlays: () -> DisplayList, running: [UIViewAnimationGroup], size: CGSize, scale: CGFloat,
                style: UIUserInterfaceStyle, at: Double, wall: Double, reset requested: Bool, treeChanged: Bool) -> String? {
        // The viewer sizes its canvas only from a reset.
        let reset = requested || size != self.size || scale != self.scale
        if reset {
            layers.removeAll()
            groups.removeAll()
            self.size = size
            self.scale = scale
        }
        let runningIDs = Set(running.map(\.sceneID))
        // A group sent as running that left the running set finished, was dropped or paused, with no model change to
        // say so: only a walk meets it on its layers, paused, or misses it, ended.
        let stopped = groups.contains { $0.value.running && !runningIDs.contains($0.key) }
        let walksTree = reset || treeChanged || stopped
        var walk = Walk()
        if walksTree {
            for (index, window) in windows.enumerated() {
                visit(window.layer, parent: nil, maskOf: nil, index: index, origin: .zero, style: style, scale: scale, walk: &walk)
            }
            let painted = overlays()
            if !painted.commands.isEmpty { visitOverlays(painted, index: windows.count, size: size, walk: &walk) }
        } else {
            walk.seen = Set(layers.keys)
        }
        let removed = reset ? [] : layers.keys.filter { !walk.seen.contains($0) }.sorted()
        for id in removed { layers[id] = nil }

        for group in running { walk.note(group) }
        var groupUpdates: [String] = []
        for group in walk.groupOrder {
            let id = group.sceneID
            let isRunning = runningIDs.contains(id)
            let shape = groupShape(group, running: isRunning)
            if let prior = groups[id], prior.shape == shape {
                // A group the clock moved needs nothing; one whose clock jumped (a scrub, a
                // reverse, a restart) is sent again.
                let predicted = prior.running ? prior.elapsed + (at - prior.at) : prior.elapsed
                if abs(group.elapsed - predicted) < 1e-6 { continue }
            }
            groups[id] = SentGroup(shape: shape, elapsed: group.elapsed, at: at, running: isRunning)
            groupUpdates.append(String(shape.dropLast()) + ",\"elapsed\":" + SceneJSON.number(group.elapsed) + "}")
        }
        // A walk meets every group still on a layer, so a sent group it missed has ended.
        let ended = reset || !walksTree ? [] : groups.keys.filter { !walk.groupIDs.contains($0) }.sorted()
        for id in ended { groups[id] = nil }

        let changed = reset || !walk.updates.isEmpty || !removed.isEmpty || !groupUpdates.isEmpty || !ended.isEmpty
        // A capped step moves the clock less than the wall: while something runs, the viewer extrapolating from the
        // last commit would run ahead, so a commit with no changes re-anchors it.
        let drifted = anchor.map { abs((at - $0.at) - (wall - $0.wall) / 1000) > 0.001 } ?? false
        guard changed || (!running.isEmpty && drifted) else { return nil }
        anchor = (at, wall)
        var json = "{\"v\":2,\"at\":\(SceneJSON.number(at)),\"wall\":\(SceneJSON.number(wall)),\"reset\":\(reset)"
        if reset { json += ",\"size\":\(SceneJSON.size(size)),\"scale\":\(SceneJSON.number(scale))" }
        if !walk.updates.isEmpty { json += ",\"layers\":[" + walk.updates.joined(separator: ",") + "]" }
        if !removed.isEmpty { json += ",\"remove\":[" + removed.map(String.init).joined(separator: ",") + "]" }
        if !groupUpdates.isEmpty { json += ",\"groups\":[" + groupUpdates.joined(separator: ",") + "]" }
        if !ended.isEmpty { json += ",\"ended\":[" + ended.map(String.init).joined(separator: ",") + "]" }
        return json + "}"
    }

    /// `origin` is the absolute position of the superlayer's bounds origin, as `paint`'s context.
    private func visit(_ layer: CALayer, parent: Int?, maskOf: Int?, index: Int, origin: CGPoint, style: UIUserInterfaceStyle,
                       scale: CGFloat, walk: inout Walk) {
        // What `paint` skips, the viewer is not sent; a layer fading out is still on screen. A layer with no finite
        // place paints nowhere on the page. A mask is sent whatever its own visibility: a hidden one hides what it
        // masks, and the viewer draws it as such.
        guard layer.hasFiniteGeometry else { return }
        if maskOf == nil {
            guard !layer.isHidden, layer.opacity > 0 || !layer.animatingGroups.isEmpty else { return }
        }
        let id = layer.sceneID
        walk.seen.insert(id)
        for group in layer.animatingGroups { walk.note(group) }
        layer.displayIfNeeded()
        let effective = layer.view?.effectiveStyle(style) ?? style
        let (context, scrolledContext) = layer.paintContexts(in: PaintContext(origin: origin, scale: scale), position: layer.position, bounds: layer.bounds)
        let rect = context.absoluteRect(CGRect(origin: .zero, size: layer.bounds.size))
        let scrolled = scrolledContext.origin
        // The part of a device pixel left over below the scrolled origin, in [0, 1/scale): content recorded there
        // keeps non-negative coordinates, so rounding it and then shifting by whole pixels lands where the page rounds.
        let phase = CGPoint(x: Self.subpixel(scrolled.x, scale: scale), y: Self.subpixel(scrolled.y, scale: scale))

        var content = DisplayList()
        var contents = DisplayList()
        layer.recordDrawing(content: &content, contents: &contents, in: PaintContext(origin: phase, scale: scale),
                            contentsRect: CGRect(origin: .zero, size: rect.size), style: effective)

        let props = properties(layer, id: id, parent: parent, maskOf: maskOf, index: index, phase: phase, scale: scale)
        let encodedContent = content.commands.isEmpty ? nil : DisplayListEncoder.encode(content, font: DisplayListEncoder.cssFont)
        let encodedContents = contents.commands.isEmpty ? nil : DisplayListEncoder.encode(contents, font: DisplayListEncoder.cssFont)
        let prior = layers[id]
        let contentChanged = prior == nil || prior?.content != encodedContent
        let contentsChanged = prior == nil || prior?.contents != encodedContents
        if prior?.props != props || contentChanged || contentsChanged {
            var update = String(props.dropLast())
            if contentChanged { update += ",\"content\":" + (encodedContent.map { SceneJSON.content($0, list: content) } ?? "null") }
            if contentsChanged { update += ",\"contents\":" + (encodedContents.map { SceneJSON.content($0, list: contents) } ?? "null") }
            walk.updates.append(update + "}")
        }
        layers[id] = SentLayer(props: props, content: encodedContent, contents: encodedContents)

        for (position, sublayer) in layer.sublayersInPaintOrder.enumerated() {
            visit(sublayer, parent: id, maskOf: nil, index: position, origin: scrolled, style: effective, scale: scale, walk: &walk)
        }
        if let mask = layer.mask {
            visit(mask, parent: nil, maskOf: id, index: 0, origin: scrolled, style: effective, scale: scale, walk: &walk)
        }
    }

    private func visitOverlays(_ overlays: DisplayList, index: Int, size: CGSize, walk: inout Walk) {
        typealias J = SceneJSON
        let id = Self.overlayID
        walk.seen.insert(id)
        var props = "{\"id\":\(id),\"parent\":null,\"index\":\(index),\"position\":\(J.point(CGPoint(x: size.width / 2, y: size.height / 2)))"
        props += ",\"bounds\":\(J.rect(CGRect(origin: .zero, size: size))),\"anchor\":{\"x\":0.5,\"y\":0.5},\"transform\":[1,0,0,1,0,0]"
        props += ",\"opacity\":1,\"hidden\":false,\"masksToBounds\":false,\"cornerRadius\":0,\"corners\":15,\"cornerCurve\":\"circular\""
        props += ",\"background\":null,\"border\":{\"width\":0,\"color\":null},\"shadow\":null,\"phase\":{\"x\":0,\"y\":0}}"
        let encoded = DisplayListEncoder.encode(overlays, font: DisplayListEncoder.cssFont)
        let prior = layers[id]
        if prior?.props != props || prior?.content != encoded {
            walk.updates.append(String(props.dropLast()) + ",\"content\":" + SceneJSON.content(encoded, list: overlays) + ",\"contents\":null}")
        }
        layers[id] = SentLayer(props: props, content: encoded, contents: nil)
    }

    static func subpixel(_ value: CGFloat, scale: CGFloat) -> CGFloat {
        let pixels = value * scale
        return (pixels - pixels.rounded(.down)) / scale
    }

    private func properties(_ layer: CALayer, id: Int, parent: Int?, maskOf: Int?, index: Int, phase: CGPoint, scale: CGFloat) -> String {
        typealias J = SceneJSON
        let t = layer.transform.affine
        var json = "{\"id\":\(id),\"parent\":\(parent.map(String.init) ?? "null")"
        if let maskOf { json += ",\"maskOf\":\(maskOf)" }
        json += ",\"index\":\(index),\"position\":\(J.point(layer.position)),\"bounds\":\(J.rect(layer.bounds))"
        json += ",\"anchor\":\(J.point(layer.anchorPoint)),\"transform\":[\([t.a, t.b, t.c, t.d, t.tx, t.ty].map { J.number($0) }.joined(separator: ","))]"
        json += ",\"opacity\":\(J.number(Double(layer.opacity))),\"hidden\":\(layer.isHidden),\"masksToBounds\":\(layer.masksToBounds)"
        json += ",\"cornerRadius\":\(J.number(layer.cornerRadius)),\"corners\":\(layer.maskedCorners.rawValue)"
        json += ",\"cornerCurve\":\(J.string(layer.cornerCurve == .continuous ? "continuous" : "circular"))"
        json += ",\"background\":\(J.color(layer.backgroundColor.flatMap { RGBA(cgColor: $0) }))"
        json += ",\"border\":{\"width\":\(J.number(layer.borderWidth)),\"color\":\(J.color(layer.borderColor.flatMap { RGBA(cgColor: $0) }))}"
        if let color = layer.shadowColor.flatMap({ RGBA(cgColor: $0) }) {
            json += ",\"shadow\":{\"color\":\(J.color(color)),\"opacity\":\(J.number(Double(layer.shadowOpacity))),\"radius\":\(J.number(layer.shadowRadius))"
            json += ",\"offset\":\(J.size(layer.shadowOffset))"
            if let path = layer.shadowPath { json += ",\"path\":\(J.path(path))" }
            json += "}"
        } else {
            json += ",\"shadow\":null"
        }
        if let arrow = layer.popoverArrow {
            json += ",\"popover\":{\"arrow\":\(J.rect(arrow)),\"pointsDown\":\(layer.popoverArrowPointsDown),\"cardHeight\":\(J.number(layer.popoverCardHeight))}"
        }
        if let view = layer.view, view.drawingRecorded(scale: scale).usesBlending { json += ",\"isolated\":true" }
        let ranked = layer.rankedGroupIDs
        // Don't send one group's ranking: every order of one group draws the same, and sending it sends each animated layer again when its group ends.
        if ranked.count > 1 { json += ",\"rankedGroups\":[" + ranked.map(String.init).joined(separator: ",") + "]" }
        return json + ",\"phase\":\(J.point(phase))}"
    }

    /// The group as sent, less its clock: entries, timing and whether the scene advances it.
    private func groupShape(_ group: UIViewAnimationGroup, running: Bool) -> String {
        typealias J = SceneJSON
        let entries = group.entries.compactMap { entry -> String? in
            guard let layer = entry.layer else { return nil }
            var json = "{\"layer\":\(layer.sceneID),\"property\":\(J.string(J.property(entry.property)))"
            json += ",\"from\":\(J.value(entry.from)),\"to\":\(J.value(entry.to)),\"start\":\(J.number(entry.start)),\"end\":\(J.number(entry.end))"
            if let curve = entry.curve { json += ",\"curve\":\(J.curve(curve))" }
            if let keyframes = entry.keyframes {
                json += ",\"keyframes\":[" + keyframes.map { "[\(J.number($0.0)),\(J.value($0.1))]" }.joined(separator: ",") + "]"
            }
            if entry.discrete { json += ",\"discrete\":true" }
            if entry.additive { json += ",\"additive\":true" }
            return json + "}"
        }
        var json = "{\"id\":\(group.sceneID),\"entries\":[\(entries.joined(separator: ","))]"
        json += ",\"duration\":\(J.number(group.duration)),\"delay\":\(J.number(group.delay)),\"curve\":\(J.curve(group.curve))"
        json += ",\"repeatCount\":\(group.repeatCount.isFinite ? J.number(group.repeatCount) : "null"),\"autoreverses\":\(group.autoreverses)"
        json += ",\"retainsFinalValue\":\(group.retainsFinalValue),\"scrubsLinearly\":\(group.scrubsLinearly)"
        return json + ",\"isReversed\":\(group.isReversed),\"running\":\(running)}"
    }
}

private extension CALayer {
    // Keep each id at its last place, not its first: `presented` walks `animatingGroups` from its end, so a group that records again outranks the groups after its first record.
    var rankedGroupIDs: [Int] {
        var seen = Set<Int>()
        return Array(animatingGroups.reversed().filter { seen.insert($0.sceneID).inserted }.map(\.sceneID).reversed())
    }

    var hasFiniteGeometry: Bool {
        let t = transform.affine
        return [position.x, position.y, bounds.minX, bounds.minY, bounds.width, bounds.height, anchorPoint.x, anchorPoint.y,
                t.a, t.b, t.c, t.d, t.tx, t.ty].allSatisfy(\.isFinite)
    }
}

/// JSON text for layer commits, written by hand: the commit runs every frame something changes.
enum SceneJSON {
    static func number(_ value: Double) -> String {
        guard value.isFinite else { return "0" }
        if value == value.rounded(), abs(value) < 1e15 { return String(Int(value)) }
        return "\(value)"
    }

    static func number(_ value: CGFloat) -> String { number(Double(value)) }

    static func string(_ value: String) -> String {
        var out = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case "\r": out += "\\r"
            case "\t": out += "\\t"
            default:
                if scalar.value < 0x20 {
                    let hex = String(scalar.value, radix: 16)
                    out += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
                } else {
                    out.unicodeScalars.append(scalar)
                }
            }
        }
        return out + "\""
    }

    static func point(_ p: CGPoint) -> String { "{\"x\":\(number(p.x)),\"y\":\(number(p.y))}" }
    static func size(_ s: CGSize) -> String { "{\"width\":\(number(s.width)),\"height\":\(number(s.height))}" }
    static func rect(_ r: CGRect) -> String {
        "{\"x\":\(number(r.minX)),\"y\":\(number(r.minY)),\"width\":\(number(r.width)),\"height\":\(number(r.height))}"
    }
    static func color(_ c: RGBA?) -> String {
        guard let c else { return "null" }
        return "[\(number(c.red)),\(number(c.green)),\(number(c.blue)),\(number(c.alpha))]"
    }

    /// The encoder's path layout: the element count, then each element's tag and coordinates.
    static func path(_ path: Path) -> String {
        var values: [Double] = [Double(path.elements.count)]
        for element in path.elements {
            switch element {
            case .move(let to): values += [DisplayPathOp.move.rawValue, Double(to.x), Double(to.y)]
            case .line(let to): values += [DisplayPathOp.line.rawValue, Double(to.x), Double(to.y)]
            case .quadCurve(let to, let c): values += [DisplayPathOp.quad.rawValue, Double(to.x), Double(to.y), Double(c.x), Double(c.y)]
            case .curve(let to, let c1, let c2):
                values += [DisplayPathOp.curve.rawValue, Double(to.x), Double(to.y), Double(c1.x), Double(c1.y), Double(c2.x), Double(c2.y)]
            case .closeSubpath: values.append(DisplayPathOp.close.rawValue)
            }
        }
        return "[" + values.map { number($0) }.joined(separator: ",") + "]"
    }

    static func property(_ property: AnimatableProperty) -> String {
        switch property {
        case .position: "position"
        case .bounds: "bounds"
        case .opacity: "opacity"
        case .backgroundColor: "backgroundColor"
        case .transform: "transform"
        case .cornerRadius: "cornerRadius"
        case .borderWidth: "borderWidth"
        case .shadowOpacity: "shadowOpacity"
        case .borderColor: "borderColor"
        }
    }

    static func value(_ value: AnimatableValue) -> String {
        switch value {
        case .scalar(let v): number(v)
        case .point(let p): point(p)
        case .rect(let r): rect(r)
        case .color(let c): color(c)
        case .transform(let t): "[" + [t.a, t.b, t.c, t.d, t.tx, t.ty].map { number($0) }.joined(separator: ",") + "]"
        }
    }

    static func curve(_ curve: AnimationCurve) -> String {
        switch curve {
        case .linear: "{\"kind\":\"linear\"}"
        case .easeIn: "{\"kind\":\"easeIn\"}"
        case .easeOut: "{\"kind\":\"easeOut\"}"
        case .easeInOut: "{\"kind\":\"easeInOut\"}"
        case .cubic(let x1, let y1, let x2, let y2):
            "{\"kind\":\"cubic\",\"x1\":\(number(x1)),\"y1\":\(number(y1)),\"x2\":\(number(x2)),\"y2\":\(number(y2))}"
        case .spring(let damping, let velocity): "{\"kind\":\"spring\",\"damping\":\(number(damping)),\"velocity\":\(number(velocity))}"
        }
    }

    /// An encoded list, with the indices of the strings that name image files (the viewer's
    /// agent swaps each for the file's content hash).
    static func content(_ encoded: EncodedDisplayList, list: DisplayList) -> String {
        var files = Set<String>()
        for command in list.commands {
            if case .drawImage(let draw) = command { files.insert(draw.file) }
            if case .drawMesh(let mesh, _) = command { files.formUnion(mesh.files) }
        }
        let fileIndices = encoded.strings.indices.filter { files.contains(encoded.strings[$0]) }
        let bitmaps = encoded.bitmaps.map {
            "{\"width\":\($0.width),\"height\":\($0.height),\"pixels\":\(string(Data($0.pixels).base64EncodedString()))}"
        }
        return "{\"ops\":[\(encoded.ops.map { number($0) }.joined(separator: ","))]"
            + ",\"strings\":[\(encoded.strings.map { string($0) }.joined(separator: ","))]"
            + ",\"files\":[\(fileIndices.map(String.init).joined(separator: ","))]"
            + ",\"bitmaps\":[\(bitmaps.joined(separator: ","))]}"
    }
}
