//
//  ExportFiles.swift
//  Palettes
//
//  Scratch space for files handed to the share sheet. Everything lives in one
//  app-owned temp subfolder so it can be swept after sharing and on launch
//  without touching anything else in tmp/.
//

import Foundation

enum ExportFiles {
    static var directory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("Exports", isDirectory: true)
    }

    /// Writes `data` to `<directory>/<baseName>.<ext>`. `baseName` is reduced
    /// to letters, numbers, `-` and `_`, so a palette name can never escape
    /// `directory`; the result is capped at 80 characters; an empty result falls back to "palette".
    static func write(_ data: Data, baseName: String, ext: String) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory
            .appendingPathComponent(safeName(baseName))
            .appendingPathExtension(ext)
        try data.write(to: url, options: .atomic)
        return url
    }

    /// Writes several files into one new folder inside `directory`, so a
    /// batch never overwrites another export. Names are made safe as in
    /// `write`, and repeats get a suffix ("sunset", "sunset-2"). Returns the
    /// folder (remove it to clean up) and the files in the order given.
    static func writeBatch(_ files: [(data: Data, baseName: String)], ext: String) throws -> (folder: URL, files: [URL]) {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var used: [String: Int] = [:]
        var urls: [URL] = []
        for file in files {
            let base = safeName(file.baseName)
            let key = base.lowercased()
            let count = (used[key] ?? 0) + 1
            used[key] = count
            let url = folder
                .appendingPathComponent(count == 1 ? base : "\(base)-\(count)")
                .appendingPathExtension(ext)
            try file.data.write(to: url, options: .atomic)
            urls.append(url)
        }
        return (folder, urls)
    }

    /// `baseName` reduced to letters, numbers, `-` and `_`, capped at 80
    /// characters, or "palette" when nothing is left.
    static func safeName(_ baseName: String) -> String {
        let safe = String(String(baseName.filter { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }).prefix(80))
        return safe.isEmpty ? "palette" : safe
    }

    /// A palette name as a file name: lowercased, words joined by single
    /// hyphens ("Sage & Clay" is sage-clay).
    static func slug(_ name: String) -> String {
        let words = name.lowercased()
            .split { $0.isWhitespace || $0 == "-" }
            .map { String($0.filter { $0.isLetter || $0.isNumber || $0 == "_" }) }
            .filter { !$0.isEmpty }
        return safeName(words.joined(separator: "-"))
    }

    static func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    static func removeAll() {
        try? FileManager.default.removeItem(at: directory)
    }
}
