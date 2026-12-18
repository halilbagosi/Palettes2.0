//
//  ExportPreferences.swift
//  Palettes
//
//  What exports remember between uses: the format last chosen in the
//  Export sheet, and whether tags are included.
//

import Foundation

enum ExportPreferences {
    /// `PaletteExportFormat.rawValue` of the format last picked.
    static let formatKey = "exportLastFormat"
    /// Whether exports include each color's tag. On by default.
    static let includeTagsKey = "exportIncludesTags"

    static var includeTags: Bool {
        UserDefaults.standard.object(forKey: includeTagsKey) as? Bool ?? true
    }
}
