//
//  GutenbergCatalog.swift
//  testReader
//
//  Created by shrutesh sharma on 22/11/26.
//
//  Browse and download free public-domain books from Project Gutenberg using its official
//  OPDS catalog (https://www.gutenberg.org/ebooks/search.opds/), an Atom XML feed that
//  needs no API key. Each book's EPUB and cover live at stable gutenberg.org paths.
//

import Foundation

struct CatalogBook {
    let id: Int
    let title: String
    let author: String?
    let epubURL: URL?
    let coverURL: URL?
}

struct CatalogPage {
    let books: [CatalogBook]
    let hasMore: Bool
}

enum GutenbergCatalog {
    static let pageSize = 25   // fixed by Gutenberg's OPDS feed
    private static let userAgent = "testReader-EPUB/1.0"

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

    // One page of the catalog: the most downloaded books, or matches for a search term.
    static func fetch(search: String?, page: Int, completion: @escaping (Result<CatalogPage, Error>) -> Void) {
        guard var comps = URLComponents(string: "https://www.gutenberg.org/ebooks/search.opds/") else {
            completion(.failure(CatalogError.badResponse)); return
        }
        var items: [URLQueryItem] = []
        if let search = search?.trimmingCharacters(in: .whitespacesAndNewlines), !search.isEmpty {
            items.append(URLQueryItem(name: "query", value: search))
        } else {
            items.append(URLQueryItem(name: "sort_order", value: "downloads"))
        }
        let startIndex = (max(1, page) - 1) * pageSize + 1
        if startIndex > 1 { items.append(URLQueryItem(name: "start_index", value: String(startIndex))) }
        comps.queryItems = items
        guard let url = comps.url else { completion(.failure(CatalogError.badResponse)); return }

        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { data, response, error in
            if let error = error {
                print("Catalog fetch error \(url): \(error.localizedDescription)")
                completion(.failure(error)); return
            }
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            guard let data = data, (200..<300).contains(status) else {
                print("Catalog fetch bad status \(status) \(url)")
                completion(.failure(status >= 500 ? CatalogError.serverUnavailable : CatalogError.badResponse)); return
            }
            let parser = OPDSFeedParser()
            guard parser.parse(data) else {
                print("Catalog fetch unparseable feed \(url)")
                completion(.failure(CatalogError.badResponse)); return
            }
            completion(.success(CatalogPage(books: parser.books, hasMore: parser.hasNextPage)))
        }.resume()
    }

    // Stable gutenberg.org locations for a book's files, derived from its ebook number.
    fileprivate static func epubURL(forID id: Int) -> URL? {
        URL(string: "https://www.gutenberg.org/ebooks/\(id).epub3.images")
    }

    fileprivate static func coverURL(forID id: Int) -> URL? {
        URL(string: "https://www.gutenberg.org/cache/epub/\(id)/pg\(id).cover.medium.jpg")
    }

    // Downloads the book's EPUB into the managed cache and returns the local file URL.
    static func download(_ book: CatalogBook, completion: @escaping (Result<URL, Error>) -> Void) {
        guard let url = book.epubURL else { completion(.failure(CatalogError.noEPUB)); return }
        let dest = DownloadsManager.localURL(forBookID: book.id)
        var request = URLRequest(url: url)
        request.timeoutInterval = 60
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        URLSession.shared.downloadTask(with: request) { temp, response, error in
            let finalURL = response?.url?.absoluteString ?? url.absoluteString
            let status = (response as? HTTPURLResponse)?.statusCode ?? -1
            if let error = error {
                print("Catalog download error [\(book.id)] \(finalURL): \(error.localizedDescription)")
                completion(.failure(error)); return
            }
            guard let temp = temp, (200..<300).contains(status) else {
                print("Catalog download bad status \(status) [\(book.id)] \(finalURL)")
                let failure: CatalogError = status == 404 ? .noEPUB : (status >= 500 ? .serverUnavailable : .badResponse)
                completion(.failure(failure)); return
            }
            // A real EPUB is a ZIP archive — verify the "PK" magic so we never save an HTML
            // error page as a .epub.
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

// MARK: - OPDS parsing

// Reads Gutenberg's OPDS Atom feed. Book entries have an <id> of the form
// ".../ebooks/<number>.opds", a <title>, and the author in <content>; navigation entries
// (e.g. "Authors", "Subjects" at the top of search results) are skipped.
private final class OPDSFeedParser: NSObject, XMLParserDelegate {
    private(set) var books: [CatalogBook] = []
    private(set) var hasNextPage = false

    private var inEntry = false
    private var text = ""
    private var entryID: String?
    private var entryTitle: String?
    private var entryContent: String?

    func parse(_ data: Data) -> Bool {
        let parser = XMLParser(data: data)
        parser.delegate = self
        return parser.parse()
    }

    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String] = [:]) {
        text = ""
        switch element {
        case "entry":
            inEntry = true
            entryID = nil; entryTitle = nil; entryContent = nil
        case "link" where !inEntry && attributes["rel"] == "next":
            hasNextPage = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inEntry { text += string }
    }

    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        guard inEntry else { return }
        let value = text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }.joined(separator: " ")
        switch element {
        case "id": entryID = value
        case "title": entryTitle = value
        case "content": entryContent = value
        case "entry":
            inEntry = false
            if let book = makeBook() { books.append(book) }
        default: break
        }
        text = ""
    }

    private func makeBook() -> CatalogBook? {
        guard let id = entryID.flatMap(Self.bookNumber), let title = entryTitle, !title.isEmpty else { return nil }
        let author = entryContent.flatMap { $0.isEmpty ? nil : $0 }
        return CatalogBook(id: id, title: title, author: author,
                           epubURL: GutenbergCatalog.epubURL(forID: id),
                           coverURL: GutenbergCatalog.coverURL(forID: id))
    }

    // "https://www.gutenberg.org/ebooks/1661.opds" -> 1661
    private static func bookNumber(_ id: String) -> Int? {
        guard let range = id.range(of: "/ebooks/"), id.hasSuffix(".opds") else { return nil }
        return Int(id[range.upperBound...].dropLast(".opds".count))
    }
}
