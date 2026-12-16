//
//  DownloadsManager.swift
//  testReader
//
//  Created by shrutesh sharma on 22/11/26.
//
//  Caches EPUBs downloaded from the online catalog and evicts them so they never
//  fill the device. Files live in Caches (so iOS can also reclaim them under pressure);
//  per-book reading state is keyed by the book's identifier, so re-downloading a book
//  restores its position and annotations.
//
//  Each download also gets a library entry (title, author, source, date) in an index
//  stored beside the files, so the library can list and delete downloads by name. The
//  index lives in the same folder on purpose: if iOS purges the folder, files and entries
//  disappear together.
//

import Foundation

// A downloaded book's library entry.
struct DownloadRecord: Codable {
    let key: String
    let fileName: String
    let title: String
    let author: String?
    let source: String        // e.g. "Project Gutenberg", "Open Library"
    let downloadedAt: Date
}

enum DownloadsManager {
    static let folderName = "CatalogDownloads"
    private static let indexFileName = "library-index.json"
    // Guards the index file, which is written from download callbacks and read by the library.
    private static let indexLock = NSLock()
    // Books untouched for longer than this are removed on the next sweep.
    static let maxAge: TimeInterval = 14 * 24 * 60 * 60   // 14 days
    // Hard cap on total cached downloads; the oldest-used are dropped first.
    static let maxTotalBytes: UInt64 = 300 * 1024 * 1024  // ~300 MB

    static var directory: URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        let dir = caches.appendingPathComponent(folderName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    // key is a catalog book's filename-safe identity, e.g. "1661" (Gutenberg) or "ol-OL45804W".
    static func localURL(forKey key: String) -> URL {
        directory.appendingPathComponent("catalog-\(key).epub")
    }

    static func isDownloaded(key: String) -> Bool {
        FileManager.default.fileExists(atPath: localURL(forKey: key).path)
    }

    static func isManaged(_ url: URL) -> Bool {
        url.standardizedFileURL.deletingLastPathComponent().standardizedFileURL == directory.standardizedFileURL
    }

    static func downloadedEPUBs() -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return files.filter { $0.pathExtension.lowercased() == "epub" }
    }

    // Touch so recently-opened books survive the next eviction (modification date = last used).
    static func markUsed(_ url: URL) {
        guard isManaged(url) else { return }
        try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: url.path)
    }

    // MARK: - Library entries

    // Adds (or replaces) the library entry for a just-downloaded book.
    static func addRecord(for book: CatalogBook, file: URL) {
        let record = DownloadRecord(key: book.key, fileName: file.lastPathComponent, title: book.title,
                                    author: book.author, source: book.source.libraryName, downloadedAt: Date())
        updateIndex { $0[record.fileName] = record }
    }

    // Library entries keyed by file name. Files downloaded before entries existed have none;
    // the library falls back to the EPUB's own metadata for those.
    static func records() -> [String: DownloadRecord] {
        indexLock.lock(); defer { indexLock.unlock() }
        return readIndex()
    }

    // Deletes a downloaded book: its file and its library entry. Reading position and
    // annotations are kept, so re-downloading the book later picks up where the reader left off.
    @discardableResult
    static func delete(_ url: URL) -> Bool {
        guard isManaged(url) else { return false }
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) {
            do { try fm.removeItem(at: url) } catch {
                print("Downloads: couldn't delete \(url.lastPathComponent): \(error.localizedDescription)")
                return false
            }
        }
        updateIndex { $0[url.lastPathComponent] = nil }
        return true
    }

    private static var indexURL: URL { directory.appendingPathComponent(indexFileName) }

    // Callers must hold indexLock.
    private static func readIndex() -> [String: DownloadRecord] {
        guard let data = try? Data(contentsOf: indexURL) else { return [:] }
        return (try? JSONDecoder().decode([String: DownloadRecord].self, from: data)) ?? [:]
    }

    // Applies a change and drops entries whose file no longer exists, then saves.
    private static func updateIndex(_ change: (inout [String: DownloadRecord]) -> Void) {
        indexLock.lock(); defer { indexLock.unlock() }
        var index = readIndex()
        change(&index)
        let fm = FileManager.default
        index = index.filter { fm.fileExists(atPath: directory.appendingPathComponent($0.key).path) }
        do {
            try JSONEncoder().encode(index).write(to: indexURL, options: .atomic)
        } catch {
            print("Downloads: couldn't save library index: \(error.localizedDescription)")
        }
    }

    // MARK: - Eviction

    // Removes books older than maxAge, then trims to maxTotalBytes (oldest-used first).
    static func evict() {
        defer { updateIndex { _ in } }   // drop entries for any files removed below
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey]
        func modDate(_ u: URL) -> Date { (try? u.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast }
        func size(_ u: URL) -> UInt64 { UInt64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0) }

        var files = ((try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.pathExtension.lowercased() == "epub" }

        let now = Date()
        for url in files where now.timeIntervalSince(modDate(url)) > maxAge {
            try? fm.removeItem(at: url)
        }

        files = files.filter { fm.fileExists(atPath: $0.path) }
        var total = files.reduce(UInt64(0)) { $0 + size($1) }
        guard total > maxTotalBytes else { return }
        for url in files.sorted(by: { modDate($0) < modDate($1) }) {
            if total <= maxTotalBytes { break }
            let s = size(url)
            try? fm.removeItem(at: url)
            total = total > s ? total - s : 0
        }
    }
}
