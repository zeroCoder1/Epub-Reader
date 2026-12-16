//
//  Catalog.swift
//  testReader
//
//  Created by shrutesh sharma on 16/12/26.
//
//  Shared model for the online "Discover" catalogs (Project Gutenberg, Open Library):
//  the book and page types, errors, and the EPUB download that saves into the
//  space-managed DownloadsManager cache.
//

import Foundation

enum CatalogSource: Int, CaseIterable {
    case gutenberg
    case openLibrary

    var title: String {
        switch self {
        case .gutenberg: return "Gutenberg"
        case .openLibrary: return "Open Library"
        }
    }

    // Full name, as shown on downloaded books in the library.
    var libraryName: String {
        switch self {
        case .gutenberg: return "Project Gutenberg"
        case .openLibrary: return "Open Library"
        }
    }

    var searchPlaceholder: String {
        switch self {
        case .gutenberg: return "Search Project Gutenberg"
        case .openLibrary: return "Search Open Library"
        }
    }

    func fetch(search: String?, page: Int, completion: @escaping (Result<CatalogPage, Error>) -> Void) {
        switch self {
        case .gutenberg: GutenbergCatalog.fetch(search: search, page: page, completion: completion)
        case .openLibrary: OpenLibraryCatalog.fetch(search: search, page: page, completion: completion)
        }
    }

    func download(_ book: CatalogBook, completion: @escaping (Result<URL, Error>) -> Void) {
        switch self {
        case .gutenberg: GutenbergCatalog.download(book, completion: completion)
        case .openLibrary: OpenLibraryCatalog.download(book, completion: completion)
        }
    }
}

struct CatalogBook {
    let source: CatalogSource
    // Stable, filename-safe identity; also names the downloaded file (see DownloadsManager).
    let key: String
    let title: String
    let author: String?
    let detail: String
    let coverURL: URL?
    // Gutenberg: the EPUB itself. Open Library: nil — resolved from archiveIDs on download.
    let epubURL: URL?
    let archiveIDs: [String]
}

struct CatalogPage {
    let books: [CatalogBook]
    let hasMore: Bool
}

enum CatalogError: LocalizedError {
    case noEPUB
    case badResponse
    case notAnEPUB
    case serverUnavailable

    var errorDescription: String? {
        switch self {
        case .noEPUB: return "This book has no free EPUB edition available to download."
        case .badResponse: return "Couldn’t reach the catalog. Check your connection and try again."
        case .notAnEPUB: return "The server didn’t return a valid EPUB. It may be busy — please try again."
        case .serverUnavailable: return "The library is temporarily unavailable. Please try again later."
        }
    }

    static func forStatus(_ status: Int) -> CatalogError {
        status == 404 ? .noEPUB : (status >= 500 ? .serverUnavailable : .badResponse)
    }
}

enum CatalogNetwork {
    static let userAgent = "testReader-EPUB/1.0"

    static func request(_ url: URL, timeout: TimeInterval) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        return request
    }

    // GETs a URL, failing on transport errors and non-2xx responses.
    static func getData(_ url: URL, timeout: TimeInterval = 20, completion: @escaping (Result<Data, Error>) -> Void) {
        URLSession.shared.dataTask(with: request(url, timeout: timeout)) { data, response, error in
            if let error = error {
                print("Catalog request error \(url): \(error.localizedDescription)")
                completion(.failure(error)); return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard let data = data, (200..<300).contains(status) else {
                print("Catalog request bad status \(status) \(url)")
                completion(.failure(CatalogError.forStatus(status))); return
            }
            completion(.success(data))
        }.resume()
    }

    // Downloads an EPUB into the managed cache under the book's key and returns the local file.
    // Archive servers occasionally stall mid-transfer; the timeout is an idle timeout (no data
    // received), so a stalled transfer fails fast and is retried — usually on a healthier server.
    static func downloadEPUB(from url: URL, for book: CatalogBook, retriesLeft: Int = 1,
                             completion: @escaping (Result<URL, Error>) -> Void) {
        let dest = DownloadsManager.localURL(forKey: book.key)
        URLSession.shared.downloadTask(with: request(url, timeout: 30)) { temp, response, error in
            let finalURL = response?.url?.absoluteString ?? url.absoluteString
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            if let error = error {
                print("Catalog download error [\(book.key)] \(finalURL): \(error.localizedDescription)")
                let code = (error as? URLError)?.code
                if retriesLeft > 0, code == .timedOut || code == .networkConnectionLost {
                    print("Catalog download retrying [\(book.key)]")
                    downloadEPUB(from: url, for: book, retriesLeft: retriesLeft - 1, completion: completion)
                    return
                }
                completion(.failure(error)); return
            }
            guard let temp = temp, (200..<300).contains(status) else {
                print("Catalog download bad status \(status) [\(book.key)] \(finalURL)")
                completion(.failure(CatalogError.forStatus(status))); return
            }
            // A real EPUB is a ZIP archive — verify the "PK" magic so we never save an HTML
            // error page as a .epub.
            guard isZip(temp) else {
                print("Catalog download not an EPUB [\(book.key)] \(finalURL)")
                completion(.failure(CatalogError.notAnEPUB)); return
            }
            do {
                let fm = FileManager.default
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                try fm.moveItem(at: temp, to: dest)
                DownloadsManager.markUsed(dest)
                DownloadsManager.addRecord(for: book, file: dest)
                print("Catalog download OK [\(book.key)] -> \(dest.lastPathComponent)")
                completion(.success(dest))
            } catch {
                print("Catalog download save error [\(book.key)]: \(error.localizedDescription)")
                completion(.failure(error))
            }
        }.resume()
    }

    private static func isZip(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: 2)) ?? Data()
        return head.starts(with: [0x50, 0x4B])   // "PK"
    }
}
