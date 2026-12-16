import AppKit
import CoreData
import XCTest

final class TextBlockReleaseMigrationTests: XCTestCase {
    private let fixtureShortSHA = "e09391e"

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func close(_ container: NSPersistentContainer) throws {
        container.viewContext.reset()
        let coordinator = container.persistentStoreCoordinator
        for store in coordinator.persistentStores {
            try coordinator.remove(store)
        }
    }

    private func bundledFixtureURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/TextBlockRelease-\(fixtureShortSHA).sqlite")
    }

  /// Creates the pre-T1 store committed under EasyNotesTests/Fixtures. Run manually with
  /// `GENERATE_TEXTBLOCK_FIXTURE=1` when the fixture must be regenerated.
    func testGenerateTextBlockReleaseFixtureIfRequested() throws {
        let flag = ProcessInfo.processInfo.environment["GENERATE_TEXTBLOCK_FIXTURE"]
        try XCTSkipUnless(flag == "1", "Set GENERATE_TEXTBLOCK_FIXTURE=1 to regenerate fixture")

        let model = TestSupport.makePreRichTextBlockModel()
        let fixtureDir = bundledFixtureURL().deletingLastPathComponent()
        try FileManager.default.createDirectory(at: fixtureDir, withIntermediateDirectories: true)
        let storeURL = bundledFixtureURL()
        try? FileManager.default.removeItem(at: storeURL)
        for suffix in ["-wal", "-shm"] {
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: storeURL.path + suffix))
        }

        let container = NSPersistentContainer(name: "TextBlockReleaseFixture", managedObjectModel: model)
        let description = NSPersistentStoreDescription(url: storeURL)
        description.type = NSSQLiteStoreType
        container.persistentStoreDescriptions = [description]
        var loadError: Error?
        container.loadPersistentStores { _, error in loadError = error }
        if let loadError { throw loadError }

        let context = container.viewContext
        let note = Note(context: context)
        let noteID = UUID()
        let timestamp = Date(timeIntervalSince1970: 1_730_000_000)
        note.id = noteID
        note.title = "Fixture Note"
        note.content = ""
        note.createdAt = timestamp
        note.updatedAt = timestamp
        note.pageCount = 1
        note.gridStyle = "lines"

        let block = TextBlock(context: context)
        block.id = UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-EF1234567890")!
        block.text = "Texto conhecido do fixture"
        block.x = 88
        block.y = 510
        block.width = 220
        block.height = 72
        block.fontSize = 19
        block.colorHex = "#2B7A8C"
        block.pageIndex = 0
        block.createdAt = timestamp
        block.updatedAt = timestamp
        block.note = note
        try context.save()
        try close(container)

        var walURL = URL(fileURLWithPath: storeURL.path + "-wal")
        if FileManager.default.fileExists(atPath: walURL.path) {
            let checkpointContainer = try TestSupport.makeSQLiteContainer(at: storeURL)
            try checkpointContainer.viewContext.save()
            try close(checkpointContainer)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: storeURL.path))
    }

    func testOpensStoreFromCurrentReleaseTextBlockSchemaWithoutDataLoss() throws {
        let fixture = bundledFixtureURL()
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.path), "Missing fixture at \(fixture.path)")

        let workingCopy = try temporaryDirectory().appendingPathComponent("ReleaseCopy.sqlite")
        try FileManager.default.copyItem(at: fixture, to: workingCopy)
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: fixture.path + suffix)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                try FileManager.default.copyItem(at: sidecar, to: URL(fileURLWithPath: workingCopy.path + suffix))
            }
        }

        let container = try TestSupport.makeSQLiteContainer(at: workingCopy)
        let note = try XCTUnwrap(container.viewContext.fetch(NSFetchRequest<Note>(entityName: "Note")).first)
        let block = try XCTUnwrap(note.textBlocksArray.first)

        XCTAssertEqual(block.text, "Texto conhecido do fixture")
        XCTAssertEqual(block.fontSize, 19, accuracy: 0.001)
        XCTAssertEqual(block.colorHex, "#2B7A8C")
        XCTAssertEqual(block.frame, CGRect(x: 88, y: 510, width: 220, height: 72))
        XCTAssertEqual(block.pageIndex, 0)
        XCTAssertNil(block.richTextData)

        try close(container)
    }

    func testRichTextDataPersistsAcrossSaveAndReopen() throws {
        let storeURL = try temporaryDirectory().appendingPathComponent("RichTextData.sqlite")
        let container = try TestSupport.makeSQLiteContainer(at: storeURL)
        let context = container.viewContext

        let note = Note(context: context)
        note.id = UUID()
        note.title = "Rich"
        note.content = ""
        note.createdAt = Date()
        note.updatedAt = Date()
        note.pageCount = 1
        note.gridStyle = "none"

        let block = TextBlock(context: context)
        block.id = UUID()
        block.text = "Plain fallback"
        block.x = 10
        block.y = 20
        block.width = 200
        block.height = 60
        block.fontSize = 15
        block.colorHex = "#000000"
        block.pageIndex = 0
        block.createdAt = Date()
        block.updatedAt = Date()
        block.note = note

        let payload = try XCTUnwrap("Bold".data(using: .utf8))
        block.richTextData = payload
        try context.save()
        try close(container)

        let reopened = try TestSupport.makeSQLiteContainer(at: storeURL)
        let persisted = try XCTUnwrap(reopened.viewContext.fetch(NSFetchRequest<TextBlock>(entityName: "TextBlock")).first)
        XCTAssertEqual(persisted.richTextData, payload)
        try close(reopened)
    }
}