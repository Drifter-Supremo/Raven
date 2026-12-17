import Foundation
import GRDB

public actor HistoryStore {
    private let database: DatabaseQueue
    private let assets: ImageAssets
    private let temporaryDirectory: URL?
    private let storageLimit: Int
    public static let maximumItems = 1_000
    public static let maximumPayloadBytes = 10 * 1024 * 1024
    public static let maximumStorageBytes = 2 * 1024 * 1024 * 1024
    public static let retention: TimeInterval = 30 * 24 * 60 * 60
    public static let imageRetention: TimeInterval = 7 * 24 * 60 * 60

    public static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appendingPathComponent("Smart Clipboard", isDirectory: true)
    }

    public init(directory: URL? = nil, storageLimit: Int = HistoryStore.maximumStorageBytes) throws {
        self.storageLimit = max(0, storageLimit)
        let root = directory ?? FileManager.default.temporaryDirectory.appendingPathComponent("SmartClipboard-" + UUID().uuidString)
        temporaryDirectory = directory == nil ? root : nil
        assets = try ImageAssets(directory: root.appendingPathComponent("images", isDirectory: true))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        var configuration = Configuration()
        configuration.prepareDatabase { db in try db.execute(sql: "PRAGMA secure_delete = ON") }
        if directory != nil {
            let file = root.appendingPathComponent("history.sqlite")
            database = try DatabaseQueue(path: file.path, configuration: configuration)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } else {
            database = try DatabaseQueue(configuration: configuration)
        }
        var migrator = DatabaseMigrator()
        migrator.registerMigration("textHistoryV1") { db in
            try db.execute(sql: """
                CREATE TABLE clips (
                    id TEXT PRIMARY KEY NOT NULL, text TEXT NOT NULL,
                    sourceBundleID TEXT NOT NULL, sourceName TEXT NOT NULL,
                    copiedAt DOUBLE NOT NULL, kind TEXT NOT NULL, byteCount INTEGER NOT NULL
                );
                CREATE INDEX clips_by_date ON clips(copiedAt DESC);
                """)
        }
        migrator.registerMigration("imageHistoryV2") { db in
            try db.execute(sql: """
                ALTER TABLE clips ADD COLUMN imageType TEXT;
                ALTER TABLE clips ADD COLUMN imageWidth INTEGER;
                ALTER TABLE clips ADD COLUMN imageHeight INTEGER;
                """)
        }
        migrator.registerMigration("pinnedClipsV3") { db in
            try db.execute(sql: "ALTER TABLE clips ADD COLUMN isPinned BOOLEAN NOT NULL DEFAULT 0")
        }
        try migrator.migrate(database)
        let files = assets
        let limit = self.storageLimit
        let retained = try database.write { db in
            try Self.removeMissingImages(db, assets: files)
            try Self.prune(db, now: .now, storageLimit: limit)
            return Set(try String.fetchAll(db, sql: "SELECT id FROM clips WHERE kind = 'Image'"))
        }
        try files.removeUnreferenced(keeping: retained)
    }

    deinit {
        if let temporaryDirectory { try? FileManager.default.removeItem(at: temporaryDirectory) }
    }

    @discardableResult
    public func capture(_ candidate: CaptureCandidate, now: Date = .now) throws -> Bool {
        guard CapturePolicy.allows(candidate) else { return false }
        var storedImage: StoredImage?
        if case .image(let image) = candidate.content {
            guard let saved = try assets.save(image, id: ClipboardEntry.identifier(for: candidate.content)) else { return false }
            storedImage = saved
        }
        let entry = ClipboardEntry(candidate: candidate, image: storedImage)
        let limit = storageLimit
        try database.write { db in
            try db.execute(sql: """
                INSERT INTO clips (id,text,sourceBundleID,sourceName,copiedAt,kind,byteCount,imageType,imageWidth,imageHeight)
                VALUES (?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
                sourceBundleID=excluded.sourceBundleID, sourceName=excluded.sourceName, copiedAt=excluded.copiedAt,
                byteCount=excluded.byteCount,imageType=excluded.imageType,imageWidth=excluded.imageWidth,imageHeight=excluded.imageHeight
                """, arguments: [entry.id, entry.text, entry.sourceBundleID, entry.sourceName,
                                  entry.copiedAt.timeIntervalSince1970, entry.kind,
                                  entry.image?.byteCount ?? entry.text.utf8.count,
                                  entry.image?.type, entry.image?.width, entry.image?.height])
            try Self.prune(db, now: now, storageLimit: limit)
        }
        try cleanFiles()
        return true
    }

    public func entries(now: Date = .now) throws -> [ClipboardEntry] {
        let files = assets
        let limit = storageLimit
        let result = try database.write { db in
            try Self.removeMissingImages(db, assets: files)
            try Self.prune(db, now: now, storageLimit: limit)
            return try Row.fetchAll(db, sql: "SELECT * FROM clips ORDER BY isPinned DESC, copiedAt DESC, rowid DESC").map { row in
                ClipboardEntry(id: row["id"], text: row["text"], sourceBundleID: row["sourceBundleID"],
                               sourceName: row["sourceName"], copiedAt: Date(timeIntervalSince1970: row["copiedAt"]),
                               kind: row["kind"], image: Self.image(row, assets: files), isPinned: row["isPinned"])
            }
        }
        try cleanFiles()
        return result
    }

    public func content(for id: String, now: Date = .now) throws -> ClipboardContent {
        guard let entry = try entries(now: now).first(where: { $0.id == id }) else { throw ImageAssetError.unavailable }
        if let image = entry.image { return try assets.read(image, id: id) }
        return .text(entry.text)
    }

    public func setPinned(_ pinned: Bool, for id: String, now: Date = .now) throws {
        let limit = storageLimit
        try database.write { db in
            // Update only an existing clip. Recapture keeps this column unchanged.
            try db.execute(sql: "UPDATE clips SET isPinned = ? WHERE id = ?", arguments: [pinned, id])
            try Self.prune(db, now: now, storageLimit: limit)
        }
        try cleanFiles()
    }

    public func clear() throws {
        try database.write { db in try db.execute(sql: "DELETE FROM clips") }
        try cleanFiles()
        // Reclaim deleted pages. This is not a promise of forensic disk erasure.
        try database.vacuum()
    }

    private func cleanFiles() throws {
        let retained = try database.read { db in Set(try String.fetchAll(db, sql: "SELECT id FROM clips WHERE kind = 'Image'")) }
        try assets.removeUnreferenced(keeping: retained)
    }

    private static func image(_ row: Row, assets: ImageAssets) -> StoredImage? {
        guard let type: String = row["imageType"], let width: Int = row["imageWidth"], let height: Int = row["imageHeight"] else { return nil }
        return try? assets.reference(id: row["id"], type: type, width: width, height: height, byteCount: row["byteCount"])
    }

    private static func removeMissingImages(_ db: Database, assets: ImageAssets) throws {
        for row in try Row.fetchAll(db, sql: "SELECT * FROM clips WHERE kind = 'Image'") {
            if let image = image(row, assets: assets), assets.isAvailable(image) { continue }
            try db.execute(sql: "DELETE FROM clips WHERE id = ?", arguments: [row["id"] as String])
        }
    }

    private static func prune(_ db: Database, now: Date, storageLimit: Int) throws {
        try db.execute(sql: "DELETE FROM clips WHERE isPinned = 0 AND (copiedAt < ? OR (kind = 'Image' AND copiedAt < ?))",
                       arguments: [now.timeIntervalSince1970 - retention, now.timeIntervalSince1970 - imageRetention])
        // Preserve the existing text budget independently of the larger image budget.
        try db.execute(sql: """
            DELETE FROM clips WHERE isPinned = 0 AND id IN (
                SELECT id FROM (
                    SELECT id, SUM(byteCount) OVER (ORDER BY isPinned DESC, copiedAt DESC, rowid DESC ROWS UNBOUNDED PRECEDING) AS runningBytes
                    FROM clips WHERE kind != 'Image'
                ) WHERE runningBytes > ?
            )
            """, arguments: [maximumPayloadBytes])
        try db.execute(sql: """
            DELETE FROM clips WHERE isPinned = 0 AND id IN (
                SELECT id FROM (
                    SELECT id, ROW_NUMBER() OVER (ORDER BY isPinned DESC, copiedAt DESC, rowid DESC) AS itemNumber,
                    SUM(byteCount) OVER (ORDER BY isPinned DESC, copiedAt DESC, rowid DESC ROWS UNBOUNDED PRECEDING) AS runningBytes
                    FROM clips
                ) WHERE itemNumber > ? OR runningBytes > ?
            )
            """, arguments: [maximumItems, storageLimit])
    }
}
