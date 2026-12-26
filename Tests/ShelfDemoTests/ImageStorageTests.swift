import AppKit
import XCTest
@testable import ShelfDemo

@MainActor
final class ImageStorageTests: XCTestCase {
    private var dir: URL!
    private var storeURL: URL { dir.appendingPathComponent("store.json") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ImageStorageTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: dir)
    }

    private func makeManager() -> ShelfManager {
        ShelfManager(store: ShelfStore(storeURL: storeURL))
    }

    private func makePNG(_ color: NSColor = .red) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: 4, height: 4).fill()
        NSGraphicsContext.restoreGraphicsState()
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }

    private func makeImage(_ color: NSColor = .red) throws -> NSImage {
        try XCTUnwrap(NSImage(data: makePNG(color)))
    }

    /// An image another app left in the temp folder.
    private func makeTempImage(_ name: String = "photo.png") throws -> URL {
        let url = dir.appendingPathComponent(name)
        try makePNG().write(to: url)
        return url
    }

    private func assertStored(
        _ url: URL?, in manager: ShelfManager, line: UInt = #line
    ) throws {
        let url = try XCTUnwrap(url, line: line)
        XCTAssertTrue(manager.images.owns(url), "\(url.path) is not permanent", line: line)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), line: line)
    }

    func test_default_storage_is_not_in_the_temp_folder() {
        let images = ShelfStore().images
        XCTAssertTrue(images.directory.path.contains("/Application Support/ShelfDemo/"))
        XCTAssertFalse(images.isTemporary(images.directory.appendingPathComponent("a.png")))
    }

    func test_pasted_image_is_stored_permanently() throws {
        let manager = makeManager()
        let id = manager.shelves[0].id
        let pasteboard = NSPasteboard(name: .init("ImageStorageTests-\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        pasteboard.clearContents()
        pasteboard.setData(try makePNG(), forType: .png)

        XCTAssertEqual(manager.addFromClipboard(to: id, pasteboard: pasteboard), 1)
        try assertStored(manager.items(of: id).first?.fileURL, in: manager)
    }

    func test_dragged_image_is_stored_permanently_and_only_once_per_shelf() throws {
        let manager = makeManager()
        let id = manager.shelves[0].id
        XCTAssertTrue(manager.addDroppedImages([try makeImage()], to: id))
        XCTAssertTrue(manager.addDroppedImages([try makeImage()], to: id))

        XCTAssertEqual(manager.items(of: id).count, 1)
        try assertStored(manager.items(of: id).first?.fileURL, in: manager)
    }

    func test_dropped_temp_image_file_survives_the_temp_folder_being_emptied() throws {
        let manager = makeManager()
        let id = manager.shelves[0].id
        let temp = try makeTempImage()
        manager.addDroppedFile(url: temp, to: id)
        manager.addDroppedFile(url: temp, to: id)
        try FileManager.default.removeItem(at: temp)

        XCTAssertEqual(manager.pruneMissingFiles(), 0)
        XCTAssertEqual(manager.items(of: id).map(\.displayName), ["photo.png"])
        try assertStored(manager.items(of: id).first?.fileURL, in: manager)
    }

    func test_other_dropped_files_stay_where_they_are() throws {
        let manager = makeManager()
        let id = manager.shelves[0].id
        let text = dir.appendingPathComponent("notes.txt")
        try Data("x".utf8).write(to: text)
        manager.addDroppedFile(url: text, to: id)
        // Not in the temp folder, so the user's own file.
        let system = URL(fileURLWithPath: "/System/Library/CoreServices/DefaultDesktop.heic")
        XCTAssertEqual(manager.images.adopt(system), system)

        XCTAssertEqual(manager.items(of: id).first?.fileURL, text)
    }

    func test_images_already_on_a_shelf_are_moved_out_of_temp_on_launch() throws {
        let old = makeManager()
        let id = old.shelves[0].id
        let temp = try makeTempImage()
        let itemID = try XCTUnwrap(old.addFile(url: temp, to: id)).id
        old.saveNow()

        _ = makeManager()
        try FileManager.default.removeItem(at: temp)
        // A third launch proves that the new location was saved.
        let manager = makeManager()

        XCTAssertEqual(manager.items(of: id).map(\.id), [itemID])
        try assertStored(manager.items(of: id).first?.fileURL, in: manager)
    }

    func test_launch_deletes_images_no_shelf_uses_and_keeps_the_rest() throws {
        let old = makeManager()
        let id = old.shelves[0].id
        old.addDroppedImages([try makeImage(.red), try makeImage(.blue)], to: id)
        let kept = try XCTUnwrap(old.items(of: id)[0].fileURL)
        let removed = old.items(of: id)[1]
        let temp = try makeTempImage()
        old.addDroppedFile(url: temp, to: id)
        let adopted = try XCTUnwrap(old.items(of: id)[2].fileURL)
        old.removeItem(id: removed.id, from: id)
        // Still there until the next launch, so removing never loses it at once.
        XCTAssertTrue(FileManager.default.fileExists(atPath: removed.fileURL!.path))
        old.saveNow()

        _ = makeManager()

        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: adopted.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: removed.fileURL!.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: temp.path))
    }

    func test_launch_deletes_nothing_when_the_saved_shelves_cannot_be_read() throws {
        let old = makeManager()
        let id = old.shelves[0].id
        old.addDroppedImages([try makeImage()], to: id)
        let url = try XCTUnwrap(old.items(of: id)[0].fileURL)

        try Data("damaged".utf8).write(to: storeURL)
        _ = makeManager()
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        try FileManager.default.removeItem(at: storeURL)
        _ = makeManager()
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
    }

    func test_expired_shelf_deletes_its_image_unless_another_shelf_uses_it() throws {
        let store = ShelfStore(storeURL: storeURL)
        let shared = try store.images.save(makePNG(.red), name: "shared.png")
        let own = try store.images.save(makePNG(.blue), name: "own.png")
        let longAgo = Date(timeIntervalSinceNow: -10 * 86_400)
        let expired = Shelf(
            items: [shared, own].map {
                ShelfItem(type: .image, fileURL: $0, createdAt: longAgo)
            },
            createdAt: longAgo
        )
        let pinned = Shelf(
            items: [ShelfItem(type: .image, fileURL: shared, createdAt: longAgo)],
            createdAt: longAgo, pinned: true
        )
        store.save(shelves: [expired, pinned], currentShelfID: nil)
        let manager = ShelfManager(store: store)

        XCTAssertEqual(manager.pruneShelves(olderThanDays: 1), [expired.id])

        XCTAssertFalse(FileManager.default.fileExists(atPath: own.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: shared.path))
        XCTAssertEqual(manager.pruneMissingFiles(), 0)
    }
}
