import AppKit
import CoreData
import XCTest

final class TextBlockReleaseMigrationTests: XCTestCase {
    private let fixtureShortSHA = "e09391e"
    private let shippedReleaseFixtureName = "Release-v1.0-build.1-preview.1.sqlite"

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

    private func shippedReleaseFixtureURL() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures/\(shippedReleaseFixtureName)")
    }

    private func copyFixtureToTemporaryStore(_ fixture: URL) throws -> URL {
        let workingCopy = try temporaryDirectory().appendingPathComponent(fixture.lastPathComponent)
        try FileManager.default.copyItem(at: fixture, to: workingCopy)
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: fixture.path + suffix)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                try FileManager.default.copyItem(
                    at: sidecar,
                    to: URL(fileURLWithPath: workingCopy.path + suffix)
                )
            }
        }
        return workingCopy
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
        description.setOption(["journal_mode": "DELETE"] as NSDictionary, forKey: NSSQLitePragmasOption)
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

        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: storeURL.path + suffix)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                let checkpoint = try TestSupport.makePreRichTextSQLiteContainer(at: storeURL)
                try checkpoint.viewContext.save()
                try close(checkpoint)
                break
            }
        }
        for suffix in ["-wal", "-shm"] {
            XCTAssertFalse(
                FileManager.default.fileExists(atPath: storeURL.path + suffix),
                "Fixture must not ship WAL sidecars"
            )
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: storeURL.path))
    }

    func testPreT1FixtureMetadataMatchesPreRichTextModelNotLiveModel() throws {
        let fixture = bundledFixtureURL()
        let metadata = try NSPersistentStoreCoordinator.metadataForPersistentStore(
            ofType: NSSQLiteStoreType,
            at: fixture,
            options: [NSReadOnlyPersistentStoreOption: true]
        )
        let preRichText = TestSupport.makePreRichTextBlockModel()
        let live = CoreDataStack.makeModel()
        XCTAssertTrue(
            preRichText.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata),
            "Fixture must match pre-T1 model"
        )
        XCTAssertFalse(
            live.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata),
            "Fixture must not already include richTextData schema"
        )
    }

    func testOpensStoreFromShippedReleaseTagWithoutDataLoss() throws {
        let fixture = shippedReleaseFixtureURL()
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.path), "Missing fixture at \(fixture.path)")

        let workingCopy = try copyFixtureToTemporaryStore(fixture)
        let container = try TestSupport.makeSQLiteContainer(at: workingCopy)

        let notebook = try XCTUnwrap(container.viewContext.fetch(NSFetchRequest<Notebook>(entityName: "Notebook")).first)
        XCTAssertEqual(notebook.id.uuidString, "B0A1C2D3-E4F5-6789-ABCD-EF1234567001")
        XCTAssertEqual(notebook.name, "Caderno Release Preview")
        XCTAssertEqual(notebook.colorHex, "#445566")

        let noteFetch = NSFetchRequest<Note>(entityName: "Note")
        noteFetch.predicate = NSPredicate(format: "id == %@", UUID(uuidString: "C1B2A3D4-E5F6-7890-BCDE-F12345670002")! as CVarArg)
        let note = try XCTUnwrap(container.viewContext.fetch(noteFetch).first)
        XCTAssertEqual(note.title, "Nota do release preview")
        XCTAssertEqual(note.content, "Conteúdo preservado do tag")
        XCTAssertEqual(note.gridStyle, "grid")
        XCTAssertEqual(note.gridColorHex, "#AABBCC")
        XCTAssertEqual(note.gridSpacing, 20, accuracy: 0.001)
        XCTAssertEqual(note.emoji, "📝")
        XCTAssertEqual(note.pageCount, 1)
        XCTAssertNotNil(note.pdfData)
        XCTAssertEqual(note.textBlocksArray.count, 0)

        let stroke = try XCTUnwrap(note.strokesArray.first)
        XCTAssertEqual(stroke.id.uuidString, "D2C3B4A5-F6E7-8901-CDEF-123456700003")
        XCTAssertEqual(stroke.points, "10,10;50,60;90,30")
        XCTAssertEqual(stroke.color, "#112233")
        XCTAssertEqual(stroke.width, 4.5, accuracy: 0.001)
        XCTAssertEqual(stroke.pageIndex, 0)

        let shape = try XCTUnwrap(note.shapesArray.first)
        XCTAssertEqual(shape.id.uuidString, "E3D4C5B6-A7F8-9012-DEF0-234567800004")
        XCTAssertEqual(shape.kind, "rectangle")
        XCTAssertEqual(shape.points, "100,100;200,180")
        XCTAssertEqual(shape.strokeColor, "#334455")
        XCTAssertEqual(shape.strokeWidth, 2, accuracy: 0.001)
        XCTAssertEqual(shape.pageIndex, 0)

        try close(container)
    }

    func testOpensStoreFromCurrentReleaseTextBlockSchemaWithoutDataLoss() throws {
        let fixture = bundledFixtureURL()
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixture.path), "Missing fixture at \(fixture.path)")

        let workingCopy = try copyFixtureToTemporaryStore(fixture)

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