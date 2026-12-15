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

enum GutenbergCatalog {
    static let pageSize = 25   // fixed by Gutenberg's OPDS feed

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

        CatalogNetwork.getData(url) { result in
            completion(result.flatMap { data in
                let parser = OPDSFeedParser()
                guard parser.parse(data) else {
                    print("Catalog fetch unparseable feed \(url)")
                    return .failure(CatalogError.badResponse)
                }
                return .success(CatalogPage(books: parser.books, hasMore: parser.hasNextPage))
            })
        }
    }

    static func download(_ book: CatalogBook, completion: @escaping (Result<URL, Error>) -> Void) {
        guard let url = book.epubURL else { completion(.failure(CatalogError.noEPUB)); return }
        CatalogNetwork.downloadEPUB(from: url, for: book, completion: completion)
    }

    // Gutenberg books are keyed by their ebook number alone ("1661" -> catalog-1661.epub),
    // which keeps books downloaded by earlier versions of the app recognised.
    fileprivate static func makeBook(id: Int, title: String, author: String?) -> CatalogBook {
        CatalogBook(
            source: .gutenberg,
            key: String(id),
            title: title,
            author: author,
            detail: "Project Gutenberg  ·  #\(id)",
            coverURL: URL(string: "https://www.gutenberg.org/cache/epub/\(id)/pg\(id).cover.medium.jpg"),
            epubURL: URL(string: "https://www.gutenberg.org/ebooks/\(id).epub3.images"),
            archiveIDs: []
        )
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
            if let id = entryID.flatMap(Self.bookNumber), let title = entryTitle, !title.isEmpty {
                let author = entryContent.flatMap { $0.isEmpty ? nil : $0 }
                books.append(GutenbergCatalog.makeBook(id: id, title: title, author: author))
            }
        default: break
        }
        text = ""
    }

    // "https://www.gutenberg.org/ebooks/1661.opds" -> 1661
    private static func bookNumber(_ id: String) -> Int? {
        guard let range = id.range(of: "/ebooks/"), id.hasSuffix(".opds") else { return nil }
        return Int(id[range.upperBound...].dropLast(".opds".count))
    }
}
