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

    let id = UUID()
    var kind: Kind
    /// The palette's name; for a color, the color's name.
    var name: String
    var swatches: [Swatch]

    static let host = "palettes.halilbagosi.com"
    /// Same cap as PaletteDraft.maximumColors; anything past it is dropped.
    static let maximumSwatches = 20
    /// Names are cut to this when written and when read, so links stay short
    /// and a crafted link can't flood the UI.
    static let maximumNameLength = 80
    /// v2 role byte n (1...) is standardRoles[n - 1]. Frozen: append only.
    static let standardRoles = ["Primary", "Secondary", "Accent", "Background", "Surface",
                                "Text", "Error", "Success", "Warning", "Border"]

    static func == (lhs: SharedLink, rhs: SharedLink) -> Bool {
        lhs.kind == rhs.kind && lhs.name == rhs.name && lhs.swatches == rhs.swatches
    }

    // MARK: - Building

    static func palette(name: String, swatches: [Swatch]) -> SharedLink {
        SharedLink(kind: .palette, name: name, swatches: Array(swatches.prefix(maximumSwatches)))
    }

    static func color(name: String, hex: String) -> SharedLink {
        SharedLink(kind: .color, name: name, swatches: [Swatch(hex: hex, name: name, role: nil)])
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

        let swatches = payload.c.prefix(Self.maximumSwatches).compactMap { raw -> Swatch? in
            guard let hex = Self.normalizedHex(raw.h) else { return nil }
            let name = Self.cleaned(raw.n) ?? hex
            return Swatch(hex: hex, name: name, role: Self.cleaned(raw.r))
        }
        guard !swatches.isEmpty else { return nil }

        switch kind {
        case .palette:
            self.init(kind: .palette, name: Self.cleaned(payload.n) ?? "Shared Palette", swatches: swatches)
        case .color:
            let swatch = swatches[0]
            self.init(kind: .color, name: swatch.name, swatches: [Swatch(hex: swatch.hex, name: swatch.name, role: nil)])
        }
    }

    private init(kind: Kind, name: String, swatches: [Swatch]) {
        self.kind = kind
        self.name = name
        self.swatches = swatches
    }

    // MARK: - Payload

    /// What either version decodes to, before validation.
    private struct Payload: Codable {
        struct RawSwatch: Codable {
            var h: String
            var n: String?
            var r: String?
        }
        var v: Int
        var n: String?
        var c: [RawSwatch]
    }

    /// The v2 bytes for this link.
    private var packed: Data {
        var out = Data([2])
        if kind == .palette { Self.append(name: name, to: &out) }
        // A hex that doesn't parse is left out, as reading would drop it anyway.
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
        return out
    }

    private static func append(name: String, to out: inout Data) {
        let bytes = Data(String(name.prefix(maximumNameLength)).utf8)
        var length = bytes.count
        repeat {
            let low = UInt8(length & 0x7F)
            length >>= 7
            out.append(length > 0 ? low | 0x80 : low)
        } while length > 0
        out.append(bytes)
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func decode(_ fragment: String, kind: Kind) -> Payload? {
        // 20 swatches with long names stay well under this.
        guard fragment.count <= 16_000 else { return nil }
        var base64 = fragment
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), let first = data.first else { return nil }
        switch first {
        case 2:
            return unpack(data, kind: kind)
        case UInt8(ascii: "{"):
            guard let payload = try? JSONDecoder().decode(Payload.self, from: data), payload.v == 1 else { return nil }
            return payload
        default:
            return nil
        }
    }

    /// Reads v2 bytes; nil if they're cut short or malformed.
    private static func unpack(_ data: Data, kind: Kind) -> Payload? {
        let bytes = [UInt8](data)
        var at = 1

        func byte() -> UInt8? {
            guard at < bytes.count else { return nil }
            defer { at += 1 }
            return bytes[at]
        }
        func text() -> String?? {
            var length = 0, shift = 0
            while true {
                guard let b = byte(), shift < 28 else { return nil }
                length |= Int(b & 0x7F) << shift
                shift += 7
                if b & 0x80 == 0 { break }
            }
            guard length <= bytes.count - at else { return nil }
            defer { at += length }
            return length == 0 ? .some(nil) : String(decoding: bytes[at..<at + length], as: UTF8.self)
        }

        var paletteName: String?
        if kind == .palette {
            guard let name = text() else { return nil }
            paletteName = name
        }
        var swatches: [Payload.RawSwatch] = []
        while at < bytes.count {
            guard let r = byte(), let g = byte(), let b = byte(),
                  let name = text(), let roleByte = byte() else { return nil }
            var role: String?
            switch roleByte {
            case 0: role = nil
            case 0xFF:
                guard let custom = text() else { return nil }
                role = custom
            case 1...UInt8(standardRoles.count): role = standardRoles[Int(roleByte) - 1]
            default: return nil
            }
            swatches.append(.init(h: String(format: "%02X%02X%02X", r, g, b), n: name, r: role))
        }
        return Payload(v: 2, n: paletteName, c: swatches)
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
