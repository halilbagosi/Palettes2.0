//
//  SharedLink.swift
//  Palettes
//
//  The link Share sends for a palette or a color:
//  https://palettes.halilbagosi.com/p/#<data> (palette) or /c/#<data> (color).
//  <data> is base64url bytes holding the colors themselves, so no server
//  stores anything, and the fragment never even reaches the web server.
//
//  With Palettes installed, iOS opens the link in the app (Associated
//  Domains: applinks:palettes.halilbagosi.com), which shows it for Save or
//  Discard. Without it, the web page at that path sends the person to the
//  App Store. The page decodes the same bytes (see the palettes-app repo).
//
//  Version 2, what Share writes (packed bytes, about half the length of v1):
//    0x02, [palette name], then per color: R G B, name, role
//  A name is a LEB128 length then UTF-8 (length 0 = none); the palette name
//  is absent for a color. The role is one byte: 0 none, 1–10 one of
//  `standardRoles` (that order is frozen: links depend on it), 0xFF a custom
//  name follows.
//
//  Several colors at once (select mode's Share Link) are a /c/ link in the
//  same v2 bytes with more than one color. A build that predates this opens
//  just the first color, rather than nothing.
//
//  Version 3, several palettes at once (select mode's Share Link), on /p/:
//    0x03, then per palette: name, LEB128 color count, that many colors
//  (each color as in v2). A build that predates it ignores the link.
//
//  Version 1 (Build 3 and earlier; still read): JSON with short keys,
//    {"v":1,"n":"Kyoto Dusk","c":[{"h":"F2A65A","n":"Lantern Glow","r":"Accent"}]}
//  Its bytes always start with "{", which v2's 0x02 never collides with.
//

import Foundation

nonisolated struct SharedLink: Equatable, Sendable, Identifiable {
    enum Kind: String, Sendable {
        case palette = "p"
        case color = "c"
    }

    struct Swatch: Equatable, Sendable {
        /// "#RRGGBB", uppercase.
        var hex: String
        var name: String
        var role: String?
    }

    /// One palette of a multi-palette link.
    struct Entry: Equatable, Sendable {
        var name: String
        var swatches: [Swatch]
    }

    let id = UUID()
    var kind: Kind
    /// The palette's name; for a color, the color's name.
    var name: String
    /// The palette's colors, or the color(s) of a color link. For a
    /// multi-palette link, the first palette's.
    var swatches: [Swatch]
    /// Every palette of a multi-palette link (two or more); empty otherwise.
    var palettes: [Entry] = []

    static let host = "palettes.halilbagosi.com"
    /// Same cap as PaletteDraft.maximumColors; anything past it is dropped.
    static let maximumSwatches = 20
    /// The most colors one multi-color link carries.
    static let maximumColors = 200
    /// The most palettes one multi-palette link carries.
    static let maximumPalettes = 100
    /// Links longer than this aren't read (or offered by Share Link).
    static let maximumFragmentLength = 48_000
    /// Names are cut to this when written and when read, so links stay short
    /// and a crafted link can't flood the UI.
    static let maximumNameLength = 80
    /// v2 role byte n (1...) is standardRoles[n - 1]. Frozen: append only.
    static let standardRoles = ["Primary", "Secondary", "Accent", "Background", "Surface",
                                "Text", "Error", "Success", "Warning", "Border"]

    static func == (lhs: SharedLink, rhs: SharedLink) -> Bool {
        lhs.kind == rhs.kind && lhs.name == rhs.name && lhs.swatches == rhs.swatches
            && lhs.palettes == rhs.palettes
    }

    /// True for a link holding several palettes or several colors.
    var isCollection: Bool {
        palettes.count > 1 || (kind == .color && swatches.count > 1)
    }

    /// The palettes the link holds: every one of a multi-palette link, the
    /// one of a palette link, none for a color link.
    var allPalettes: [Entry] {
        guard kind == .palette else { return [] }
        return palettes.isEmpty ? [Entry(name: name, swatches: swatches)] : palettes
    }

    // MARK: - Building

    static func palette(name: String, swatches: [Swatch]) -> SharedLink {
        SharedLink(kind: .palette, name: name, swatches: Array(swatches.prefix(maximumSwatches)))
    }

    static func color(name: String, hex: String) -> SharedLink {
        SharedLink(kind: .color, name: name, swatches: [Swatch(hex: hex, name: name, role: nil)])
    }

    /// Several palettes in one link; a single palette makes a plain palette
    /// link. Each palette keeps at most `maximumSwatches` colors.
    static func palettes(_ entries: [Entry]) -> SharedLink {
        let kept = entries.prefix(maximumPalettes).map {
            Entry(name: $0.name, swatches: Array($0.swatches.prefix(maximumSwatches)))
        }
        guard kept.count > 1 else {
            return palette(name: kept.first?.name ?? "", swatches: kept.first?.swatches ?? [])
        }
        return SharedLink(kind: .palette, name: kept[0].name, swatches: kept[0].swatches, palettes: kept)
    }

    /// Several colors in one link (names only; colors carry no tag); a
    /// single color makes a plain color link.
    static func colors(_ colors: [(name: String, hex: String)]) -> SharedLink {
        let swatches = colors.prefix(maximumColors).map { Swatch(hex: $0.hex, name: $0.name, role: nil) }
        guard swatches.count > 1, let first = swatches.first else {
            return color(name: colors.first?.name ?? "", hex: colors.first?.hex ?? "")
        }
        return SharedLink(kind: .color, name: first.name, swatches: swatches)
    }

    /// False when the link is too long to be read back, so Share Link
    /// should ask for a smaller selection instead.
    var fitsInALink: Bool {
        (url.fragment(percentEncoded: false)?.count ?? 0) <= Self.maximumFragmentLength
    }

    var url: URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = Self.host
        components.path = "/\(kind.rawValue)/"
        components.fragment = Self.base64URL(packed)
        return components.url!
    }

    // MARK: - Reading

    /// Reads a share link: the https link above, or the same path and
    /// fragment on the app's own scheme (palettes://p/#…), which opens the
    /// app without the web round trip (used by tests and the simulator).
    init?(url: URL) {
        let kindToken: String
        switch url.scheme?.lowercased() {
        case "https":
            guard url.host(percentEncoded: false)?.lowercased() == Self.host,
                  let first = url.pathComponents.first(where: { $0 != "/" }) else { return nil }
            kindToken = first
        case "palettes":
            guard let host = url.host(percentEncoded: false) else { return nil }
            kindToken = host
        default:
            return nil
        }
        guard let kind = Kind(rawValue: kindToken.lowercased()),
              let fragment = url.fragment(percentEncoded: false), !fragment.isEmpty,
              let payload = Self.decode(fragment, kind: kind)
        else { return nil }

        func swatches(_ raw: [Payload.RawSwatch], cap: Int) -> [Swatch] {
            raw.prefix(cap).compactMap { raw -> Swatch? in
                guard let hex = Self.normalizedHex(raw.h) else { return nil }
                let name = Self.cleaned(raw.n) ?? hex
                return Swatch(hex: hex, name: name, role: Self.cleaned(raw.r))
            }
        }

        switch kind {
        case .palette:
            if let raw = payload.p {
                let entries = raw.prefix(Self.maximumPalettes).compactMap { palette -> Entry? in
                    let kept = swatches(palette.c, cap: Self.maximumSwatches)
                    guard !kept.isEmpty else { return nil }
                    return Entry(name: Self.cleaned(palette.n) ?? "Shared Palette", swatches: kept)
                }
                guard let first = entries.first else { return nil }
                self.init(kind: .palette, name: first.name, swatches: first.swatches,
                          palettes: entries.count > 1 ? entries : [])
            } else {
                let kept = swatches(payload.c, cap: Self.maximumSwatches)
                guard !kept.isEmpty else { return nil }
                self.init(kind: .palette, name: Self.cleaned(payload.n) ?? "Shared Palette", swatches: kept)
            }
        case .color:
            let kept = swatches(payload.c, cap: Self.maximumColors).map {
                Swatch(hex: $0.hex, name: $0.name, role: nil)
            }
            guard let first = kept.first else { return nil }
            self.init(kind: .color, name: first.name, swatches: kept)
        }
    }

    private init(kind: Kind, name: String, swatches: [Swatch], palettes: [Entry] = []) {
        self.kind = kind
        self.name = name
        self.swatches = swatches
        self.palettes = palettes
    }

    // MARK: - Payload

    /// What either version decodes to, before validation.
    private struct Payload: Codable {
        struct RawSwatch: Codable {
            var h: String
            var n: String?
            var r: String?
        }
        struct RawPalette: Codable {
            var n: String?
            var c: [RawSwatch]
        }
        var v: Int
        var n: String?
        var c: [RawSwatch]
        /// v3 only: every palette.
        var p: [RawPalette]? = nil
    }

    /// The bytes for this link: v3 for several palettes, else v2.
    private var packed: Data {
        if palettes.count > 1 {
            var out = Data([3])
            for palette in palettes {
                Self.append(name: palette.name, to: &out)
                let valid = palette.swatches.filter { HexRGB.components($0.hex) != nil }
                Self.append(length: valid.count, to: &out)
                Self.append(swatches: valid, to: &out)
            }
            return out
        }
        var out = Data([2])
        if kind == .palette { Self.append(name: name, to: &out) }
        Self.append(swatches: swatches, to: &out)
        return out
    }

    /// Each color as R G B, name, role. A hex that doesn't parse is left
    /// out, as reading would drop it anyway.
    private static func append(swatches: [Swatch], to out: inout Data) {
        for swatch in swatches {
            guard let rgb = HexRGB.components(swatch.hex) else { continue }
            out.append(contentsOf: [rgb.r, rgb.g, rgb.b].map { UInt8(clamping: $0) })
            Self.append(name: swatch.name, to: &out)
            if let role = swatch.role, !role.isEmpty {
                if let index = Self.standardRoles.firstIndex(of: role) {
                    out.append(UInt8(index + 1))
                } else {
                    out.append(0xFF)
                    Self.append(name: role, to: &out)
                }
            } else {
                out.append(0)
            }
        }
    }

    private static func append(name: String, to out: inout Data) {
        let bytes = Data(String(name.prefix(maximumNameLength)).utf8)
        append(length: bytes.count, to: &out)
        out.append(bytes)
    }

    /// LEB128.
    private static func append(length: Int, to out: inout Data) {
        var length = length
        repeat {
            let low = UInt8(length & 0x7F)
            length >>= 7
            out.append(length > 0 ? low | 0x80 : low)
        } while length > 0
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func decode(_ fragment: String, kind: Kind) -> Payload? {
        guard fragment.count <= maximumFragmentLength else { return nil }
        var base64 = fragment
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), let first = data.first else { return nil }
        switch first {
        case 2:
            return unpack(data, kind: kind)
        case 3:
            return kind == .palette ? unpackPalettes(data) : nil
        case UInt8(ascii: "{"):
            guard let payload = try? JSONDecoder().decode(Payload.self, from: data), payload.v == 1 else { return nil }
            return payload
        default:
            return nil
        }
    }

    /// Reads v2 bytes; nil if they're cut short or malformed.
    private static func unpack(_ data: Data, kind: Kind) -> Payload? {
        var reader = ByteReader(bytes: [UInt8](data), at: 1)
        var paletteName: String?
        if kind == .palette {
            guard let name = reader.text() else { return nil }
            paletteName = name
        }
        var swatches: [Payload.RawSwatch] = []
        while !reader.isAtEnd {
            guard let swatch = reader.swatch() else { return nil }
            swatches.append(swatch)
        }
        return Payload(v: 2, n: paletteName, c: swatches)
    }

    /// Reads v3 bytes (several palettes); nil if cut short or malformed.
    private static func unpackPalettes(_ data: Data) -> Payload? {
        var reader = ByteReader(bytes: [UInt8](data), at: 1)
        var palettes: [Payload.RawPalette] = []
        while !reader.isAtEnd {
            guard let name = reader.text(), let count = reader.length(),
                  count <= reader.remaining else { return nil }
            var swatches: [Payload.RawSwatch] = []
            for _ in 0..<count {
                guard let swatch = reader.swatch() else { return nil }
                swatches.append(swatch)
            }
            palettes.append(.init(n: name, c: swatches))
        }
        guard !palettes.isEmpty else { return nil }
        return Payload(v: 3, n: palettes[0].n, c: palettes[0].c, p: palettes)
    }

    /// Walks packed link bytes.
    private struct ByteReader {
        let bytes: [UInt8]
        var at: Int

        var isAtEnd: Bool { at >= bytes.count }
        var remaining: Int { bytes.count - at }

        mutating func byte() -> UInt8? {
            guard at < bytes.count else { return nil }
            defer { at += 1 }
            return bytes[at]
        }

        /// A LEB128 number.
        mutating func length() -> Int? {
            var length = 0, shift = 0
            while true {
                guard let b = byte(), shift < 28 else { return nil }
                length |= Int(b & 0x7F) << shift
                shift += 7
                if b & 0x80 == 0 { break }
            }
            return length
        }

        /// A name: nil when malformed, .some(nil) when empty.
        mutating func text() -> String?? {
            guard let length = length(), length <= bytes.count - at else { return nil }
            defer { at += length }
            return length == 0 ? .some(nil) : String(decoding: bytes[at..<at + length], as: UTF8.self)
        }

        /// One color: R G B, name, role.
        mutating func swatch() -> Payload.RawSwatch? {
            guard let r = byte(), let g = byte(), let b = byte(),
                  let name = text(), let roleByte = byte() else { return nil }
            var role: String?
            switch roleByte {
            case 0: role = nil
            case 0xFF:
                guard let custom = text() else { return nil }
                role = custom
            case 1...UInt8(SharedLink.standardRoles.count): role = SharedLink.standardRoles[Int(roleByte) - 1]
            default: return nil
            }
            return .init(h: String(format: "%02X%02X%02X", r, g, b), n: name, r: role)
        }
    }

    /// "#RRGGBB" for 6 hex digits (with or without "#"), else nil.
    private static func normalizedHex(_ raw: String) -> String? {
        var digits = raw.trimmingCharacters(in: .whitespaces)
        if digits.hasPrefix("#") { digits.removeFirst() }
        guard digits.count == 6, HexRGB.components(digits) != nil else { return nil }
        return "#" + digits.uppercased()
    }

    /// Trimmed, control characters removed, capped; nil when empty.
    private static func cleaned(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let scalars = raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        let text = String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        return String(text.prefix(maximumNameLength))
    }
}
