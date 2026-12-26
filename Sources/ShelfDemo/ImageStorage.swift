import AppKit
import CryptoKit
import Foundation
import UniformTypeIdentifiers

/// Permanent home for images that exist only on a shelf: pasted, dragged out
/// of a web page, or handed over by another app through the temp folder, which
/// macOS empties.
struct ImageStorage {
    let directory: URL

    /// Stores PNG data under `name`. An existing file with that name is kept.
    func save(_ png: Data, name: String) throws -> URL {
        try createDirectory(directory)
        let url = directory.appendingPathComponent(name)
        if !FileManager.default.fileExists(atPath: url.path) {
            try png.write(to: url, options: .atomic)
        }
        return url
    }

    /// An empty folder for files another app is about to write, so equal names
    /// from separate drops can't collide.
    func makeFolder() throws -> URL {
        let folder = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try createDirectory(folder)
        return folder
    }

    /// Copies an image out of the temp folder and returns the copy's URL. Any
    /// other file is the user's own and is returned as it is. The folder is
    /// named after the content, so the same image always gets the same URL and
    /// the shelf's duplicate check still works.
    func adopt(_ url: URL) -> URL {
        guard isTemporary(url),
              let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey]),
              values.isDirectory != true,
              values.contentType?.conforms(to: .image) == true
        else { return url }
        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            let folder = directory.appendingPathComponent(Self.hash(data), isDirectory: true)
            let copy = folder.appendingPathComponent(url.lastPathComponent)
            if !FileManager.default.fileExists(atPath: copy.path) {
                try createDirectory(folder)
                try data.write(to: copy, options: .atomic)
            }
            return copy
        } catch {
            NSLog("Shelf: failed to store dropped image: \(error)")
            return url
        }
    }

    func owns(_ url: URL) -> Bool {
        Self.path(url).hasPrefix(Self.path(directory) + "/")
    }

    func isTemporary(_ url: URL) -> Bool {
        !owns(url) && Self.path(url)
            .hasPrefix(Self.path(FileManager.default.temporaryDirectory) + "/")
    }

    /// Deletes stored images that none of `urls` points to.
    func removeAll(except urls: [URL]) {
        let fm = FileManager.default
        let used = urls.map(Self.path)
        let entries = (try? fm.contentsOfDirectory(
            at: directory, includingPropertiesForKeys: nil
        )) ?? []
        for entry in entries {
            let path = Self.path(entry)
            if used.contains(where: { $0 == path || $0.hasPrefix(path + "/") }) { continue }
            try? fm.removeItem(at: entry)
        }
    }

    static func png(from image: NSImage) -> Data? {
        image.tiffRepresentation
            .flatMap(NSBitmapImageRep.init(data:))?
            .representation(using: .png, properties: [:])
    }

    static func hash(_ data: Data) -> String {
        String(SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined().prefix(16))
    }

    static func path(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private func createDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
}
