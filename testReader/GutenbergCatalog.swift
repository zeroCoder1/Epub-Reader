//
//  GutenbergCatalog.swift
//  testReader
//
//  Created by shrutesh sharma on 22/11/26.
//
//  Browse and download free public-domain books from Project Gutenberg via Gutendex
//  (https://gutendex.com) — a key-less JSON API that exposes EPUB and cover URLs.
//

import Foundation

struct CatalogBook {
    let id: Int
    let title: String
    let author: String?
    let language: String?
    let epubURL: URL?
    let coverURL: URL?
    let downloadCount: Int
}

enum GutenbergCatalog {
    enum CatalogError: LocalizedError {
        case noEPUB
        case badResponse
        case notAnEPUB
        case serverUnavailable
        var errorDescription: String? {
            switch self {
            case .noEPUB: return "This book has no EPUB edition."
            case .badResponse: return "Couldn’t reach the catalog. Check your connection and try again."
            case .notAnEPUB: return "The server didn’t return a valid EPUB. It may be busy — please try again."
            case .serverUnavailable: return "Project Gutenberg is temporarily unavailable (maintenance). Please try again later."
            }
        }
    }

    // One page (~32 books) of the catalog, optionally filtered by a search term. Only books
    // that actually have an EPUB edition are returned.
    static func fetch(search: String?, page: Int, completion: @escaping (Result<[CatalogBook], Error>) -> Void) {
        guard var comps = URLComponents(string: "https://gutendex.com/books/") else {
            completion(.failure(CatalogError.badResponse)); return
        }
        var items = [URLQueryItem(name: "page", value: String(max(1, page)))]
        if let search = search?.trimmingCharacters(in: .whitespacesAndNewlines), !search.isEmpty {
            items.append(URLQueryItem(name: "search", value: search))
        }
        comps.queryItems = items
        guard let url = comps.url else { completion(.failure(CatalogError.badResponse)); return }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("testReader-EPUB/1.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, _, error in
            if let error = error { completion(.failure(error)); return }
            guard let data = data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [[String: Any]] else {
                completion(.failure(CatalogError.badResponse)); return
            }
            completion(.success(results.compactMap { parseBook($0) }))
        }.resume()
    }

    private static func parseBook(_ dict: [String: Any]) -> CatalogBook? {
        guard let id = dict["id"] as? Int, let title = dict["title"] as? String else { return nil }
        let formats = dict["formats"] as? [String: String] ?? [:]

        // Only surface books we can actually open.
        var epub: String? = nil
        for (mime, link) in formats where mime.hasPrefix("application/epub+zip") { epub = link; break }
        guard let epubLink = epub, let epubURL = URL(string: upgradeToHTTPS(epubLink)) else { return nil }

        let authors = dict["authors"] as? [[String: Any]] ?? []
        let author = (authors.first?["name"] as? String).map(formatAuthor)
        let language = (dict["languages"] as? [String])?.first
        let count = dict["download_count"] as? Int ?? 0
        var cover: String? = nil
        for (mime, link) in formats where mime.hasPrefix("image/") { cover = link; break }

        return CatalogBook(
            id: id, title: title, author: author, language: language,
            epubURL: epubURL,
            coverURL: cover.flatMap { URL(string: upgradeToHTTPS($0)) },
            downloadCount: count
        )
    }

    // Gutenberg stores names as "Austen, Jane"; show them as "Jane Austen".
    private static func formatAuthor(_ name: String) -> String {
        let parts = name.components(separatedBy: ", ")
        return parts.count == 2 ? parts[1] + " " + parts[0] : name
    }

    private static func upgradeToHTTPS(_ s: String) -> String {
        s.hasPrefix("http://") ? "https://" + s.dropFirst("http://".count) : s
    }

    // Downloads the book's EPUB into the managed cache and returns the local file URL.
    static func download(_ book: CatalogBook, completion: @escaping (Result<URL, Error>) -> Void) {
        guard let url = book.epubURL else { completion(.failure(CatalogError.noEPUB)); return }
        let dest = DownloadsManager.localURL(forBookID: book.id)
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue("testReader-EPUB/1.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.downloadTask(with: request) { temp, response, error in
            let finalURL = response?.url?.absoluteString ?? url.absoluteString
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            if let error = error {
                print("Catalog download error [\(book.id)] \(finalURL): \(error.localizedDescription)")
                completion(.failure(error)); return
            }
            guard let temp = temp, (200..<300).contains(status) else {
                print("Catalog download bad status \(status) [\(book.id)] \(finalURL)")
                completion(.failure(status >= 500 ? CatalogError.serverUnavailable : CatalogError.badResponse)); return
            }
            // A real EPUB is a ZIP archive — verify the "PK" magic so we never save an HTML
            // "please choose a mirror" page as a .epub.
            guard isZip(temp) else {
                print("Catalog download not an EPUB [\(book.id)] \(finalURL)")
                completion(.failure(CatalogError.notAnEPUB)); return
            }
            do {
                let fm = FileManager.default
                if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
                try fm.moveItem(at: temp, to: dest)
                DownloadsManager.markUsed(dest)
                print("Catalog download OK [\(book.id)] -> \(dest.lastPathComponent)")
                completion(.success(dest))
            } catch {
                print("Catalog download save error [\(book.id)]: \(error.localizedDescription)")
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
