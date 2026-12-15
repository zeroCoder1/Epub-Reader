//
//  OpenLibraryCatalog.swift
//  testReader
//
//  Created by shrutesh sharma on 16/12/26.
//
//  Browse and download public-domain books from Open Library
//  (https://openlibrary.org/dev/docs/api/search). Open Library catalogues works; the
//  readable copies are Internet Archive items, so a book's EPUB is resolved on download
//  by picking a freely downloadable copy among the work's Internet Archive identifiers.
//

import Foundation

enum OpenLibraryCatalog {
    static let pageSize = 25
    // How many Internet Archive copies to inspect before giving up on a book.
    private static let maxCopiesToTry = 8

    // One page of public-domain books: popular fiction by default, or matches for a search.
    static func fetch(search: String?, page: Int, completion: @escaping (Result<CatalogPage, Error>) -> Void) {
        guard var comps = URLComponents(string: "https://openlibrary.org/search.json") else {
            completion(.failure(CatalogError.badResponse)); return
        }
        // The public-domain filter only works inside the query itself; as a separate
        // parameter Open Library ignores it and returns in-copyright books.
        let term = search.map(sanitized) ?? ""
        var items = [
            URLQueryItem(name: "q", value: (term.isEmpty ? "subject:fiction" : term) + " ebook_access:public"),
            URLQueryItem(name: "fields", value: "key,title,author_name,cover_i,ia,first_publish_year"),
            URLQueryItem(name: "limit", value: String(pageSize)),
            URLQueryItem(name: "page", value: String(max(1, page)))
        ]
        if term.isEmpty { items.append(URLQueryItem(name: "sort", value: "readinglog")) }
        comps.queryItems = items
        guard let url = comps.url else { completion(.failure(CatalogError.badResponse)); return }

        CatalogNetwork.getData(url, timeout: 30) { result in
            completion(result.flatMap { data in
                guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let docs = json["docs"] as? [[String: Any]] else {
                    print("Catalog fetch unparseable response \(url)")
                    return .failure(CatalogError.badResponse)
                }
                let total = json["numFound"] as? Int ?? 0
                return .success(CatalogPage(books: docs.compactMap(parseBook),
                                            hasMore: max(1, page) * pageSize < total))
            })
        }
    }

    // Free text only: strip Solr query syntax so user input can't break the search.
    private static func sanitized(_ s: String) -> String {
        let syntax = CharacterSet(charactersIn: ":\"()[]{}^~*?\\/+-!&|")
        return s.components(separatedBy: syntax).joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
    }

    private static func parseBook(_ doc: [String: Any]) -> CatalogBook? {
        guard let workKey = (doc["key"] as? String)?.components(separatedBy: "/").last, !workKey.isEmpty,
              let title = doc["title"] as? String else { return nil }
        // LibriVox items are audiobooks; a work with only those has nothing to read.
        let archiveIDs = ((doc["ia"] as? [String]) ?? []).filter { !$0.hasSuffix("_librivox") }
        guard !archiveIDs.isEmpty else { return nil }

        let authors = (doc["author_name"] as? [String]) ?? []
        let author = authors.isEmpty ? nil : authors.prefix(2).joined(separator: ", ")
        var detail = "Open Library"
        if let year = doc["first_publish_year"] as? Int { detail += "  ·  \(year)" }
        let cover = (doc["cover_i"] as? Int).flatMap { URL(string: "https://covers.openlibrary.org/b/id/\($0)-M.jpg") }

        return CatalogBook(source: .openLibrary, key: "ol-\(workKey)", title: title, author: author,
                           detail: detail, coverURL: cover, epubURL: nil, archiveIDs: archiveIDs)
    }

    // MARK: - Download

    static func download(_ book: CatalogBook, completion: @escaping (Result<URL, Error>) -> Void) {
        // Archive.org mirrors of Project Gutenberg ("...gut") are clean text; the rest are
        // OCR'd scans, so try the mirrors first.
        let mirrors = book.archiveIDs.filter { $0.hasSuffix("gut") }
        let scans = book.archiveIDs.filter { !$0.hasSuffix("gut") }
        let candidates = Array((mirrors + scans).prefix(maxCopiesToTry))
        resolveEPUB(candidates[...]) { url in
            guard let url = url else {
                print("Catalog: no downloadable EPUB among \(candidates) [\(book.key)]")
                completion(.failure(CatalogError.noEPUB)); return
            }
            CatalogNetwork.downloadEPUB(from: url, for: book, completion: completion)
        }
    }

    // Walks the candidates in order and returns the first freely downloadable EPUB in the
    // reader's language. A work groups its translations, so copies in other languages are
    // kept only as a fallback for books that exist solely in translation.
    private static func resolveEPUB(_ candidates: ArraySlice<String>, fallback: URL? = nil,
                                    completion: @escaping (URL?) -> Void) {
        guard let id = candidates.first else { completion(fallback); return }
        guard let encodedID = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let metadataURL = URL(string: "https://archive.org/metadata/\(encodedID)") else {
            resolveEPUB(candidates.dropFirst(), fallback: fallback, completion: completion); return
        }
        CatalogNetwork.getData(metadataURL) { result in
            guard case .success(let data) = result, let copy = usableCopy(in: data, id: id) else {
                resolveEPUB(candidates.dropFirst(), fallback: fallback, completion: completion); return
            }
            if copy.inReaderLanguage {
                completion(copy.url)
            } else {
                resolveEPUB(candidates.dropFirst(), fallback: fallback ?? copy.url, completion: completion)
            }
        }
    }

    // A usable copy is a text item that isn't lending-restricted (those return 401) and has a
    // plain EPUB (not the DRM-protected "_lcp" variant).
    private static func usableCopy(in metadataJSON: Data, id: String) -> (url: URL, inReaderLanguage: Bool)? {
        guard let json = try? JSONSerialization.jsonObject(with: metadataJSON) as? [String: Any],
              let metadata = json["metadata"] as? [String: Any],
              metadata["mediatype"] as? String == "texts" else { return nil }
        let restricted = metadata["access-restricted-item"]
        if (restricted as? String)?.lowercased() == "true" || (restricted as? Bool) == true { return nil }

        let names = ((json["files"] as? [[String: Any]]) ?? []).compactMap { $0["name"] as? String }
        let epubs = names.filter { $0.lowercased().hasSuffix(".epub") && !$0.lowercased().hasSuffix("_lcp.epub") }
        guard let name = epubs.first(where: { $0 == "\(id).epub" }) ?? epubs.first,
              let encodedID = id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let encodedName = name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://archive.org/download/\(encodedID)/\(encodedName)") else { return nil }
        return (url, isReaderLanguage(metadata["language"]))
    }

    // Archive.org records language loosely ("en", "eng", "English", sometimes a list).
    // Copies with no language recorded are given the benefit of the doubt.
    private static func isReaderLanguage(_ value: Any?) -> Bool {
        let codes = ((value as? [String]) ?? (value as? String).map { [$0] } ?? [])
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !codes.isEmpty else { return true }
        let reader = Locale.preferredLanguages.first.map { Locale(identifier: $0).language.languageCode?.identifier ?? "en" } ?? "en"
        let names = [reader, Locale(identifier: "en").localizedString(forLanguageCode: reader)?.lowercased()].compactMap { $0 }
        return codes.contains { code in
            let c = code.lowercased()
            return names.contains { c.hasPrefix($0) } || Locale(identifier: c).language.languageCode?.identifier == reader
        }
    }
}
