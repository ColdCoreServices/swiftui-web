// The runtime's view of an asset catalog: what `scripts/assets.py` extracts from `*.xcassets`
// (decision 0011). Hosts fill it (the canvas host from `window.__swiftuiwebAssets`, the headless
// renderer from the manifest JSON); nodes select variants through it.

/// One file of an image set.
public struct ImageVariant: Hashable, Sendable {
    /// Path relative to the manifest's base (the copied catalog layout).
    public var file: String
    public var scale: CGFloat
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// `universal`, `mac`, `iphone`, …
    public var idiom: String
    /// `any`, `light` or `dark`.
    public var appearance: String
    /// A vector file (an SVG) the painters scale sharply: `pixelWidth`/`pixelHeight` are its
    /// points at scale 1.
    public var isVector: Bool

    public init(file: String, scale: CGFloat, pixelWidth: Int, pixelHeight: Int, idiom: String = "universal", appearance: String = "any", isVector: Bool = false) {
        self.file = file
        self.scale = scale
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.idiom = idiom
        self.appearance = appearance
        self.isVector = isVector
    }

    public var pointSize: CGSize { CGSize(width: CGFloat(pixelWidth) / scale, height: CGFloat(pixelHeight) / scale) }
}

/// An image set: its variants, whether the catalog marks it as a template, and its slicing.
public struct CatalogImage: Hashable, Sendable {
    public var name: String
    public var isTemplate: Bool
    public var variants: [ImageVariant]
    /// The catalog's slicing (`resizing`): the rigid caps in points, and whether the centre
    /// tiles; a resizable image draws nine-part with them unless the view gives its own.
    public var capInsets: EdgeInsets?
    public var tilesCenter: Bool

    public init(name: String, isTemplate: Bool = false, variants: [ImageVariant], capInsets: EdgeInsets? = nil, tilesCenter: Bool = false) {
        self.name = name
        self.isTemplate = isTemplate
        self.variants = variants
        self.capInsets = capInsets
        self.tilesCenter = tilesCenter
    }

    /// The variants for a platform and colour scheme: the platform's idiom before `universal`,
    /// the scheme's appearance before `any`.
    public func candidates(scheme: ColorScheme, idiom platformIdiom: String) -> [ImageVariant] {
        let native = variants.filter { $0.idiom == platformIdiom }
        let byIdiom = native.isEmpty ? variants.filter { $0.idiom == "universal" } : native
        let wanted = scheme == .dark ? "dark" : "light"
        let matching = byIdiom.filter { $0.appearance == wanted }
        return matching.isEmpty ? byIdiom.filter { $0.appearance == "any" } : matching
    }

    /// The variant to draw at `scale`: the exact scale, else the largest available.
    public func variant(scale: CGFloat, scheme: ColorScheme, idiom: String) -> ImageVariant? {
        let candidates = candidates(scheme: scheme, idiom: idiom)
        return candidates.first { $0.scale == scale } ?? candidates.max { $0.scale < $1.scale }
    }

    /// The size the image lays out at: pixels ÷ scale of the largest-scale variant.
    public func pointSize(scheme: ColorScheme, idiom: String) -> CGSize? {
        candidates(scheme: scheme, idiom: idiom).max { $0.scale < $1.scale }?.pointSize
    }
}

/// One entry of a colour set.
public struct ColorVariant: Hashable, Sendable {
    public var idiom: String
    public var appearance: String
    public var colorSpace: String
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(idiom: String = "universal", appearance: String = "any", colorSpace: String = "srgb",
                red: Double, green: Double, blue: Double, alpha: Double = 1) {
        self.idiom = idiom
        self.appearance = appearance
        self.colorSpace = colorSpace
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public var rgba: RGBA { RGBA(red: red, green: green, blue: blue, alpha: alpha) }
}

/// A font file the app bundles (`Font.custom`): its names, where its file sits under the asset
/// base, and the vertical metrics `scripts/assets.py` read from its tables, in font units.
public struct FontResource: Hashable, Sendable {
    public var postScriptName: String
    public var family: String
    public var file: String
    public var unitsPerEm: Double
    public var ascender: Double
    public var descender: Double
    public var lineGap: Double
    public var capHeight: Double
    public var xHeight: Double
    public var underlinePosition: Double
    public var underlineThickness: Double

    public init(postScriptName: String, family: String, file: String, unitsPerEm: Double, ascender: Double, descender: Double, lineGap: Double,
                capHeight: Double = 0, xHeight: Double = 0, underlinePosition: Double = 0, underlineThickness: Double = 0) {
        self.postScriptName = postScriptName
        self.family = family
        self.file = file
        self.unitsPerEm = unitsPerEm
        self.ascender = ascender
        self.descender = descender
        self.lineGap = lineGap
        self.capHeight = capHeight
        self.xHeight = xHeight
        self.underlinePosition = underlinePosition
        self.underlineThickness = underlineThickness
    }
}

/// One file of a data set (`NSDataAsset`): its bytes as base64, as the manifest carries them, so
/// they can be read at once; the idiom picks among a set's files as for images.
public struct DataVariant: Hashable, Sendable {
    public var idiom: String
    public var base64: String
    /// The file's uniform type identifier, when the set names one (`public.json`).
    public var typeIdentifier: String?

    public init(idiom: String = "universal", base64: String, typeIdentifier: String? = nil) {
        self.idiom = idiom
        self.base64 = base64
        self.typeIdentifier = typeIdentifier
    }
}

/// One element of an Interface Builder document (a `.storyboard` or `.xib`) as the build reads
/// it: the tag, its attributes, its child elements and its text (a `<mutableString>`'s
/// content, nil when the element holds only whitespace), with nothing dropped.
public struct InterfaceNode: Hashable, Sendable {
    public var tag: String
    public var attributes: [String: String]
    public var children: [InterfaceNode]
    public var text: String?

    public init(tag: String, attributes: [String: String] = [:], children: [InterfaceNode] = [], text: String? = nil) {
        self.tag = tag
        self.attributes = attributes
        self.children = children
        self.text = text
    }
}

/// Every image and colour set of an app's catalogs, keyed by name (`Folder/name` for
/// namespaced folders), and the font files it bundles, keyed by PostScript name.
public struct AssetCatalog: Sendable, Equatable {
    public var images: [String: CatalogImage]
    public var colors: [String: [ColorVariant]]
    public var fonts: [String: FontResource]
    /// The data sets (`NSDataAsset`), keyed by name like images.
    public var data: [String: [DataVariant]]
    /// The languages the app's string catalogs and `.lproj` folders hold (`Bundle.localizations`),
    /// and the catalogs' source language (`Bundle.developmentLocalization`).
    public var localizations: [String]
    public var sourceLanguage: String?
    /// The app's storyboards and nibs, keyed by file name without its extension.
    public var storyboards: [String: InterfaceNode]
    public var nibs: [String: InterfaceNode]
    /// The string values of the app's `Info.plist`, without the ones Xcode fills in at build time.
    public var infoPlist: [String: String]

    public init(images: [String: CatalogImage] = [:], colors: [String: [ColorVariant]] = [:], fonts: [String: FontResource] = [:],
                localizations: [String] = [], sourceLanguage: String? = nil, data: [String: [DataVariant]] = [:],
                storyboards: [String: InterfaceNode] = [:], nibs: [String: InterfaceNode] = [:], infoPlist: [String: String] = [:]) {
        self.images = images
        self.data = data
        self.colors = colors
        self.fonts = fonts
        self.localizations = localizations
        self.sourceLanguage = sourceLanguage
        self.storyboards = storyboards
        self.nibs = nibs
        self.infoPlist = infoPlist
    }

    /// The font named by `Font.custom` (its PostScript name, full name or family).
    public func font(named name: String) -> FontResource? {
        fonts[name] ?? fonts.values.first { $0.family == name }
    }

    public static let empty = AssetCatalog()

    public func image(named name: String) -> CatalogImage? { images[name] }

    /// The data set's file for an idiom as Xcode's Contents.json names it (`iphone`, `ipad`):
    /// the idiom's own, else the universal one, else the first.
    public func data(named name: String, idiom: String = "iphone") -> DataVariant? {
        guard let variants = data[name] else { return nil }
        return variants.first { $0.idiom == idiom } ?? variants.first { $0.idiom == "universal" } ?? variants.first
    }

    /// The colour set's value for a colour scheme, with the same idiom and appearance rules as
    /// images; `nil` when the name is unknown.
    public func color(named name: String, scheme: ColorScheme, idiom: String = "mac") -> RGBA? {
        guard let variants = colors[name] else { return nil }
        let native = variants.filter { $0.idiom == idiom }
        let byIdiom = native.isEmpty ? variants.filter { $0.idiom == "universal" } : native
        let wanted = scheme == .dark ? "dark" : "light"
        let chosen = byIdiom.first { $0.appearance == wanted } ?? byIdiom.first { $0.appearance == "any" } ?? byIdiom.first
        return chosen?.rgba
    }
}

/// The possible color schemes, corresponding to the light and dark appearances.
public enum ColorScheme: Hashable, CaseIterable, Sendable {
    case light
    case dark
}
