import WebGraphics
#if !os(WASI)
#if os(WASI)
import WebFoundation   // never full Foundation on wasm: it links ICU (decisions 0006, 0017)
#else
import Foundation
#endif

/// Loads the manifest `scripts/assets.py --json` writes into an `AssetCatalog` (native tests and
/// the headless renderer; the canvas host reads the same document from `window.__swiftuiwebAssets`).
extension AssetCatalog {
    private struct Document: Decodable {
        struct Variant: Decodable {
            let file: String
            let scale: Double
            let width: Double
            let height: Double
            let idiom: String?
            let appearance: String?
            let vector: Bool?
        }
        struct Insets: Decodable {
            let top: Double
            let leading: Double
            let bottom: Double
            let trailing: Double
        }
        struct ImageSet: Decodable {
            let template: Bool?
            let variants: [Variant]
            let capInsets: Insets?
            let tilesCenter: Bool?
        }
        struct ColorEntry: Decodable {
            let idiom: String?
            let appearance: String?
            let colorSpace: String?
            let red: Double
            let green: Double
            let blue: Double
            let alpha: Double
        }
        struct ColorSet: Decodable {
            let variants: [ColorEntry]
        }
        struct FontEntry: Decodable {
            let file: String
            let family: String
            let postScriptName: String
            let unitsPerEm: Double
            let ascender: Double
            let descender: Double
            let lineGap: Double
            let capHeight: Double?
            let xHeight: Double?
            let underlinePosition: Double?
            let underlineThickness: Double?
        }
        struct DataEntry: Decodable {
            let idiom: String?
            let base64: String
            let typeIdentifier: String?
        }
        struct DataSet: Decodable {
            let variants: [DataEntry]
        }
        struct Node: Decodable {
            let tag: String
            let attrs: [String: String]
            let children: [Node]
            let text: String?
            var interfaceNode: InterfaceNode { InterfaceNode(tag: tag, attributes: attrs, children: children.map(\.interfaceNode), text: text) }
        }
        let images: [String: ImageSet]
        let colors: [String: ColorSet]
        let fonts: [String: FontEntry]?
        let data: [String: DataSet]?
        let storyboards: [String: Node]?
        let nibs: [String: Node]?
        let infoPlist: [String: String]?
    }

    public init(manifestData data: Data) throws {
        let document = try JSONDecoder().decode(Document.self, from: data)
        var images: [String: CatalogImage] = [:]
        for (name, set) in document.images {
            images[name] = CatalogImage(name: name, isTemplate: set.template ?? false, variants: set.variants.map {
                ImageVariant(file: $0.file, scale: CGFloat($0.scale), pixelWidth: Int($0.width.rounded()), pixelHeight: Int($0.height.rounded()),
                             idiom: $0.idiom ?? "universal", appearance: $0.appearance ?? "any", isVector: $0.vector ?? false)
            }, capInsets: set.capInsets.map { EdgeInsets(top: $0.top, leading: $0.leading, bottom: $0.bottom, trailing: $0.trailing) },
            tilesCenter: set.tilesCenter ?? false)
        }
        var colors: [String: [ColorVariant]] = [:]
        for (name, set) in document.colors {
            colors[name] = set.variants.map {
                ColorVariant(idiom: $0.idiom ?? "universal", appearance: $0.appearance ?? "any", colorSpace: $0.colorSpace ?? "srgb",
                             red: $0.red, green: $0.green, blue: $0.blue, alpha: $0.alpha)
            }
        }
        var fonts: [String: FontResource] = [:]
        for (name, entry) in document.fonts ?? [:] {
            fonts[name] = FontResource(postScriptName: entry.postScriptName, family: entry.family, file: entry.file, unitsPerEm: entry.unitsPerEm,
                                       ascender: entry.ascender, descender: entry.descender, lineGap: entry.lineGap,
                                       capHeight: entry.capHeight ?? 0, xHeight: entry.xHeight ?? 0,
                                       underlinePosition: entry.underlinePosition ?? 0, underlineThickness: entry.underlineThickness ?? 0)
        }
        var data: [String: [DataVariant]] = [:]
        for (name, set) in document.data ?? [:] {
            data[name] = set.variants.map { DataVariant(idiom: $0.idiom ?? "universal", base64: $0.base64, typeIdentifier: $0.typeIdentifier) }
        }
        self.init(images: images, colors: colors, fonts: fonts, data: data,
                  storyboards: (document.storyboards ?? [:]).mapValues(\.interfaceNode),
                  nibs: (document.nibs ?? [:]).mapValues(\.interfaceNode), infoPlist: document.infoPlist ?? [:])
    }

    public init(contentsOf url: URL) throws {
        try self.init(manifestData: Data(contentsOf: url))
    }
}
#endif
