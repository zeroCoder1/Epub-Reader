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

import Foundation

enum DownloadsManager {
    static let folderName = "CatalogDownloads"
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

    // Removes books older than maxAge, then trims to maxTotalBytes (oldest-used first).
    static func evict() {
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
