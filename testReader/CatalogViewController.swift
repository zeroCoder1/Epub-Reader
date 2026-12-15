//
//  CatalogViewController.swift
//  testReader
//
//  Created by shrutesh sharma on 22/11/26.
//
//  "Discover": browse and search free public-domain books from Project Gutenberg or
//  Open Library, download them into the library, and open them in the reader.
//

import UIKit

final class CatalogViewController: UIViewController, UISearchBarDelegate, UITableViewDataSource, UITableViewDelegate {
    private let searchBar = UISearchBar()
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let statusLabel = UILabel()
    private let sourcePicker = UISegmentedControl(items: CatalogSource.allCases.map(\.title))

    private var source: CatalogSource = .gutenberg
    private var books: [CatalogBook] = []
    private var page = 1
    private var isLoading = false
    private var reachedEnd = false
    private var currentSearch: String?
    private var loadGeneration = 0   // bumped on every reset so stale responses are ignored
    private var searchDebounce: DispatchWorkItem?
    private var downloadingKeys: Set<String> = []
    private static let coverCache = NSCache<NSURL, UIImage>()

    // Opens a local EPUB file in the reader; provided by the library.
    private let onOpen: (URL) -> Void

    init(onOpen: @escaping (URL) -> Void) {
        self.onOpen = onOpen
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Discover"
        view.backgroundColor = .systemBackground
        navigationItem.largeTitleDisplayMode = .never
        setup()
        loadNextPage(reset: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        // Returning from the reader (which hides the bar) should restore it here too.
        navigationController?.setNavigationBarHidden(false, animated: animated)
        tableView.reloadData()   // refresh download states
    }

    private func setup() {
        sourcePicker.selectedSegmentIndex = source.rawValue
        sourcePicker.addTarget(self, action: #selector(sourceChanged), for: .valueChanged)
        navigationItem.titleView = sourcePicker

        searchBar.placeholder = source.searchPlaceholder
        searchBar.delegate = self
        searchBar.searchBarStyle = .minimal
        searchBar.autocapitalizationType = .none
        searchBar.autocorrectionType = .no
        searchBar.returnKeyType = .search
        searchBar.translatesAutoresizingMaskIntoConstraints = false

        statusLabel.font = .systemFont(ofSize: 15)
        statusLabel.textColor = .secondaryLabel
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 0
        statusLabel.translatesAutoresizingMaskIntoConstraints = false

        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 112
        tableView.separatorInset = UIEdgeInsets(top: 0, left: 84, bottom: 0, right: 0)
        tableView.keyboardDismissMode = .onDrag
        tableView.register(CatalogBookCell.self, forCellReuseIdentifier: "CatalogBookCell")
        tableView.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(searchBar)
        view.addSubview(tableView)
        view.addSubview(statusLabel)
        NSLayoutConstraint.activate([
            searchBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            searchBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            searchBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),

            tableView.topAnchor.constraint(equalTo: searchBar.bottomAnchor, constant: 4),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            statusLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            statusLabel.topAnchor.constraint(equalTo: tableView.topAnchor, constant: 60),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 32),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -32)
        ])
    }

    // MARK: - Loading

    private func loadNextPage(reset: Bool) {
        if reset {
            loadGeneration += 1          // supersede any in-flight request for the old query
            page = 1
            reachedEnd = false
            isLoading = false
            books = []
            tableView.reloadData()
        }
        guard !isLoading, !reachedEnd else { return }
        isLoading = true
        let generation = loadGeneration
        if books.isEmpty { statusLabel.text = "Loading…"; statusLabel.isHidden = false }

        source.fetch(search: currentSearch, page: page) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self, generation == self.loadGeneration else { return }
                self.isLoading = false
                switch result {
                case .success(let result):
                    if !result.hasMore || result.books.isEmpty { self.reachedEnd = true }
                    // Popularity ranking can shift between pages; never show a book twice.
                    var known = Set(self.books.map(\.key))
                    self.books.append(contentsOf: result.books.filter { known.insert($0.key).inserted })
                    self.page += 1
                    self.statusLabel.text = self.books.isEmpty ? "No books found." : nil
                    self.statusLabel.isHidden = !self.books.isEmpty
                    self.tableView.reloadData()
                case .failure(let error):
                    if self.books.isEmpty {
                        self.statusLabel.text = error.localizedDescription
                        self.statusLabel.isHidden = false
                    }
                }
            }
        }
    }

    // MARK: - Source & search

    @objc private func sourceChanged() {
        guard let picked = CatalogSource(rawValue: sourcePicker.selectedSegmentIndex), picked != source else { return }
        source = picked
        searchBar.placeholder = picked.searchPlaceholder
        searchDebounce?.cancel()
        loadNextPage(reset: true)   // keeps the current search term, now run against the new source
    }

    func searchBar(_ searchBar: UISearchBar, textDidChange searchText: String) {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        searchDebounce?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.currentSearch = q.isEmpty ? nil : q
            self?.loadNextPage(reset: true)
        }
        searchDebounce = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    func searchBarSearchButtonClicked(_ searchBar: UISearchBar) { searchBar.resignFirstResponder() }

    // MARK: - Table

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { books.count }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "CatalogBookCell", for: indexPath) as! CatalogBookCell
        let book = books[indexPath.row]
        let state: CatalogBookCell.State = downloadingKeys.contains(book.key) ? .downloading
            : (DownloadsManager.isDownloaded(key: book.key) ? .downloaded : .remote)
        cell.configure(title: book.title, author: book.author, subtitle: book.detail, state: state)
        loadCover(book.coverURL, forRow: indexPath.row, into: cell)
        if indexPath.row >= books.count - 5 { loadNextPage(reset: false) }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        let book = books[indexPath.row]
        let local = DownloadsManager.localURL(forKey: book.key)

        if DownloadsManager.isDownloaded(key: book.key) {
            DownloadsManager.markUsed(local)
            onOpen(local)
            return
        }
        guard !downloadingKeys.contains(book.key) else { return }
        print("Catalog: downloading [\(book.key)] \(book.title) from \(book.source.title)")
        downloadingKeys.insert(book.key)
        reloadRow(forKey: book.key)

        book.source.download(book) { [weak self] result in
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.downloadingKeys.remove(book.key)
                self.reloadRow(forKey: book.key)
                switch result {
                case .success(let url): self.onOpen(url)
                case .failure(let error): self.showError(error.localizedDescription)
                }
            }
        }
    }

    // Looked up by key: the list may have changed (new search or source) while downloading.
    private func reloadRow(forKey key: String) {
        guard let row = books.firstIndex(where: { $0.key == key }) else { return }
        tableView.reloadRows(at: [IndexPath(row: row, section: 0)], with: .none)
    }

    // MARK: - Covers

    private func loadCover(_ url: URL?, forRow row: Int, into cell: CatalogBookCell) {
        cell.setCover(nil)
        guard let url = url else { return }
        if let cached = CatalogViewController.coverCache.object(forKey: url as NSURL) {
            cell.setCover(cached); return
        }
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            guard let data = data, let image = UIImage(data: data) else { return }
            CatalogViewController.coverCache.setObject(image, forKey: url as NSURL)
            DispatchQueue.main.async {
                guard let self = self, row < self.books.count, self.books[row].coverURL == url else { return }
                if let visible = self.tableView.cellForRow(at: IndexPath(row: row, section: 0)) as? CatalogBookCell {
                    visible.setCover(image)
                }
            }
        }.resume()
    }

    private func showError(_ message: String) {
        let alert = UIAlertController(title: "Download failed", message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}

// MARK: - Cell

final class CatalogBookCell: UITableViewCell {
    enum State { case remote, downloading, downloaded }

    private let coverView = UIImageView()
    private let placeholderIcon = UIImageView()
    private let titleLabel = UILabel()
    private let authorLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let stateIcon = UIImageView()
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        selectionStyle = .default

        coverView.contentMode = .scaleAspectFill
        coverView.clipsToBounds = true
        coverView.layer.cornerRadius = 5
        coverView.backgroundColor = .secondarySystemBackground
        coverView.layer.borderWidth = 0.5
        coverView.layer.borderColor = UIColor.separator.cgColor
        coverView.translatesAutoresizingMaskIntoConstraints = false

        placeholderIcon.image = UIImage(systemName: "book.closed")
        placeholderIcon.tintColor = .tertiaryLabel
        placeholderIcon.contentMode = .scaleAspectFit
        placeholderIcon.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 17, weight: .semibold)
        titleLabel.textColor = .label
        titleLabel.numberOfLines = 2

        authorLabel.font = .systemFont(ofSize: 14)
        authorLabel.textColor = .secondaryLabel
        authorLabel.numberOfLines = 1

        subtitleLabel.font = .systemFont(ofSize: 12, weight: .medium)
        subtitleLabel.textColor = .tertiaryLabel
        subtitleLabel.numberOfLines = 1

        let textStack = UIStackView(arrangedSubviews: [titleLabel, authorLabel, subtitleLabel])
        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = 3
        textStack.setCustomSpacing(7, after: authorLabel)
        textStack.translatesAutoresizingMaskIntoConstraints = false

        stateIcon.contentMode = .scaleAspectFit
        stateIcon.setContentHuggingPriority(.required, for: .horizontal)
        stateIcon.translatesAutoresizingMaskIntoConstraints = false
        spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(coverView)
        coverView.addSubview(placeholderIcon)
        contentView.addSubview(textStack)
        contentView.addSubview(stateIcon)
        contentView.addSubview(spinner)

        NSLayoutConstraint.activate([
            coverView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16),
            coverView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            coverView.widthAnchor.constraint(equalToConstant: 56),
            coverView.heightAnchor.constraint(equalToConstant: 84),

            placeholderIcon.centerXAnchor.constraint(equalTo: coverView.centerXAnchor),
            placeholderIcon.centerYAnchor.constraint(equalTo: coverView.centerYAnchor),
            placeholderIcon.widthAnchor.constraint(equalToConstant: 26),
            placeholderIcon.heightAnchor.constraint(equalToConstant: 26),

            stateIcon.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
            stateIcon.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            stateIcon.widthAnchor.constraint(equalToConstant: 24),
            stateIcon.heightAnchor.constraint(equalToConstant: 24),
            spinner.centerXAnchor.constraint(equalTo: stateIcon.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: stateIcon.centerYAnchor),

            textStack.leadingAnchor.constraint(equalTo: coverView.trailingAnchor, constant: 14),
            textStack.trailingAnchor.constraint(equalTo: stateIcon.leadingAnchor, constant: -12),
            textStack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
        super.traitCollectionDidChange(previous)
        coverView.layer.borderColor = UIColor.separator.cgColor
    }

    func configure(title: String, author: String?, subtitle: String, state: State) {
        titleLabel.text = title
        authorLabel.text = author
        authorLabel.isHidden = (author == nil)
        subtitleLabel.text = subtitle
        switch state {
        case .remote:
            spinner.stopAnimating()
            stateIcon.isHidden = false
            stateIcon.image = UIImage(systemName: "arrow.down.circle")
            stateIcon.tintColor = .systemBlue
        case .downloading:
            stateIcon.isHidden = true
            spinner.startAnimating()
        case .downloaded:
            spinner.stopAnimating()
            stateIcon.isHidden = false
            stateIcon.image = UIImage(systemName: "checkmark.circle.fill")
            stateIcon.tintColor = .systemGreen
        }
    }

    func setCover(_ image: UIImage?) {
        coverView.image = image
        placeholderIcon.isHidden = (image != nil)
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        setCover(nil)
        spinner.stopAnimating()
    }
}
