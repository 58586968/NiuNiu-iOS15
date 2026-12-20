import SwiftUI
import UIKit
import Combine

@MainActor
struct ProfileHistoryView: View {
    @EnvironmentObject private var library: LibraryStore
    @State private var selectedID: String?

    var body: some View {
        ZStack {
            ProfileLibraryListRepresentable(kind: .history, library: library) { id in
                selectedID = id
            }
            NavigationLink(isActive: Binding(
                get: { selectedID != nil },
                set: { if !$0 { selectedID = nil } }
            )) {
                if let id = selectedID {
                    DetailView(videoID: id)
                } else {
                    EmptyView()
                }
            } label: {
                EmptyView()
            }
        }
        .navigationTitle("播放历史")
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarHidden(false)
    }
}

@MainActor
struct SavedLibraryView: View {
    enum Kind { case favorites, history }
    let kind: Kind
    @EnvironmentObject private var library: LibraryStore
    @State private var selectedID: String?

    var body: some View {
        ZStack {
            ProfileLibraryListRepresentable(kind: kind == .favorites ? .favorites : .history, library: library) { id in
                selectedID = id
            }
            NavigationLink(isActive: Binding(
                get: { selectedID != nil },
                set: { if !$0 { selectedID = nil } }
            )) {
                if let id = selectedID {
                    DetailView(videoID: id)
                } else {
                    EmptyView()
                }
            } label: {
                EmptyView()
            }
        }
    }
}

@MainActor
private struct ProfileLibraryListRepresentable: UIViewControllerRepresentable {
    let kind: ProfileLibraryListController.Kind
    let library: LibraryStore
    let onSelect: (String) -> Void

    func makeUIViewController(context: Context) -> ProfileLibraryListController {
        ProfileLibraryListController(kind: kind, library: library, onSelect: onSelect)
    }

    func updateUIViewController(_ controller: ProfileLibraryListController, context: Context) {
        controller.onSelect = onSelect
        controller.reload()
    }
}

@MainActor
final class ProfileLibraryListController: UIViewController, UITableViewDataSource, UITableViewDelegate {
    enum Kind { case history, favorites }

    var onSelect: (String) -> Void
    private let kind: Kind
    private let library: LibraryStore
    private let tableView = UITableView(frame: .zero, style: .plain)
    private let actionBar = UIStackView()
    private let cloudButton = UIButton(type: .system)
    private let clearButton = UIButton(type: .system)
    private let emptyContainer = UIView()
    private var items: [SavedVideo] = []
    private var cancellables = Set<AnyCancellable>()

    init(kind: Kind, library: LibraryStore, onSelect: @escaping (String) -> Void) {
        self.kind = kind
        self.library = library
        self.onSelect = onSelect
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = UIColor(BrowseTheme.background)

        tableView.backgroundColor = .clear
        tableView.separatorStyle = .none
        tableView.rowHeight = UITableView.automaticDimension
        tableView.estimatedRowHeight = 92
        tableView.dataSource = self
        tableView.delegate = self
        tableView.register(ProfileLibraryCell.self, forCellReuseIdentifier: ProfileLibraryCell.reuseIdentifier)
        tableView.translatesAutoresizingMaskIntoConstraints = false

        actionBar.axis = .horizontal
        actionBar.spacing = 10
        actionBar.alignment = .center
        actionBar.isLayoutMarginsRelativeArrangement = true
        actionBar.layoutMargins = UIEdgeInsets(top: 0, left: 15, bottom: 0, right: 15)
        actionBar.translatesAutoresizingMaskIntoConstraints = false
        cloudButton.setTitle("云历史", for: .normal)
        cloudButton.titleLabel?.font = .systemFont(ofSize: 14)
        cloudButton.addTarget(self, action: #selector(cloudTapped), for: .touchUpInside)
        clearButton.setTitle("清空", for: .normal)
        clearButton.titleLabel?.font = .systemFont(ofSize: 14)
        clearButton.addTarget(self, action: #selector(clearTapped), for: .touchUpInside)
        let spacer = UIView()
        actionBar.addArrangedSubview(spacer)
        actionBar.addArrangedSubview(cloudButton)
        actionBar.addArrangedSubview(clearButton)

        let film = UIImageView(image: UIImage(systemName: "film"))
        film.tintColor = .secondaryLabel
        film.contentMode = .scaleAspectFit
        film.translatesAutoresizingMaskIntoConstraints = false
        let emptyTitle = UILabel()
        emptyTitle.text = kind == .history ? "还没有观看记录" : "还没有收藏"
        emptyTitle.font = UIFont.systemFont(ofSize: 17, weight: .semibold)
        emptyTitle.textAlignment = .center
        let emptyDetail = UILabel()
        emptyDetail.text = kind == .history ? "播放影片后可在这里继续观看" : "在影片详情页点击收藏即可保存在这里"
        emptyDetail.font = UIFont.systemFont(ofSize: 13)
        emptyDetail.textColor = .secondaryLabel
        emptyDetail.textAlignment = .center
        let emptyStack = UIStackView(arrangedSubviews: [film, emptyTitle, emptyDetail])
        emptyStack.axis = .vertical
        emptyStack.spacing = 10
        emptyStack.alignment = .center
        emptyStack.translatesAutoresizingMaskIntoConstraints = false
        emptyContainer.addSubview(emptyStack)
        NSLayoutConstraint.activate([
            film.widthAnchor.constraint(equalToConstant: 38),
            film.heightAnchor.constraint(equalToConstant: 38),
            emptyStack.centerXAnchor.constraint(equalTo: emptyContainer.centerXAnchor),
            emptyStack.centerYAnchor.constraint(equalTo: emptyContainer.centerYAnchor, constant: -50),
            emptyStack.leadingAnchor.constraint(greaterThanOrEqualTo: emptyContainer.leadingAnchor, constant: 24),
            emptyStack.trailingAnchor.constraint(lessThanOrEqualTo: emptyContainer.trailingAnchor, constant: -24)
        ])
        tableView.backgroundView = emptyContainer

        view.addSubview(actionBar)
        view.addSubview(tableView)
        NSLayoutConstraint.activate([
            actionBar.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            actionBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            actionBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            actionBar.heightAnchor.constraint(equalToConstant: kind == .history ? 40 : 0),
            tableView.topAnchor.constraint(equalTo: actionBar.bottomAnchor),
            tableView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tableView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tableView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        actionBar.isHidden = kind != .history

        subscribe()
        reload()
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(false, animated: false)
        reload()
    }

    private func subscribe() {
        let publisher = kind == .history ? library.$history : library.$favorites
        publisher
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.reload() }
            .store(in: &cancellables)
    }

    func reload() {
        guard isViewLoaded else { return }
        items = kind == .history ? library.history : library.favorites
        tableView.reloadData()
        tableView.backgroundView?.isHidden = !items.isEmpty
        clearButton.isHidden = items.isEmpty
        cloudButton.isHidden = kind != .history
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        items.count
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: ProfileLibraryCell.reuseIdentifier, for: indexPath) as! ProfileLibraryCell
        guard items.indices.contains(indexPath.row) else { return cell }
        let video = items[indexPath.row]
        cell.configure(video: video, kind: kind) { [weak self] in
            guard let self = self else { return }
            if self.kind == .history { self.library.removeHistory(video.id) }
            else { self.library.toggleFavorite(video) }
        }
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        tableView.deselectRow(at: indexPath, animated: true)
        guard items.indices.contains(indexPath.row) else { return }
        onSelect(items[indexPath.row].id)
    }

    @objc private func cloudTapped() {
        let host = UIHostingController(rootView: CloudHistorySheet().environmentObject(library))
        let nav = UINavigationController(rootViewController: host)
        nav.modalPresentationStyle = .pageSheet
        present(nav, animated: true)
    }

    @objc private func clearTapped() {
        let alert = UIAlertController(title: "清空所有观看历史？", message: nil, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "取消", style: .cancel))
        alert.addAction(UIAlertAction(title: "清空", style: .destructive) { [weak self] _ in
            self?.library.clearHistory()
        })
        present(alert, animated: true)
    }
}

@MainActor
private struct CloudHistorySheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        AccountLibraryView()
            .navigationBarHidden(false)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
    }
}

@MainActor
final class ProfileLibraryCell: UITableViewCell {
    static let reuseIdentifier = "ProfileLibraryCell"

    private let posterView = UIImageView()
    private let titleLabel = UILabel()
    private let episodeLabel = UILabel()
    private let progressLabel = UILabel()
    private let dateLabel = UILabel()
    private let deleteButton = UIButton(type: .system)
    private let infoStack = UIStackView()
    private var loadTask: Task<Void, Never>?
    private var posterURL = ""
    private var onDelete: (() -> Void)?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = .secondarySystemGroupedBackground
        selectionStyle = .default
        accessoryType = .disclosureIndicator

        posterView.contentMode = .scaleAspectFill
        posterView.clipsToBounds = true
        posterView.layer.cornerRadius = 6
        posterView.backgroundColor = .secondarySystemBackground
        posterView.translatesAutoresizingMaskIntoConstraints = false

        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.numberOfLines = 2
        titleLabel.textColor = .label
        episodeLabel.font = .systemFont(ofSize: 12)
        episodeLabel.textColor = .secondaryLabel
        progressLabel.font = .systemFont(ofSize: 12)
        progressLabel.textColor = .secondaryLabel
        dateLabel.font = .systemFont(ofSize: 11)
        dateLabel.textColor = .secondaryLabel

        infoStack.axis = .vertical
        infoStack.spacing = 4
        infoStack.alignment = .leading
        infoStack.translatesAutoresizingMaskIntoConstraints = false
        infoStack.addArrangedSubview(titleLabel)
        infoStack.addArrangedSubview(episodeLabel)
        infoStack.addArrangedSubview(progressLabel)
        infoStack.addArrangedSubview(dateLabel)

        deleteButton.setImage(UIImage(systemName: "trash"), for: .normal)
        deleteButton.tintColor = .secondaryLabel
        deleteButton.addTarget(self, action: #selector(deleteTapped), for: .touchUpInside)
        deleteButton.translatesAutoresizingMaskIntoConstraints = false

        contentView.addSubview(posterView)
        contentView.addSubview(infoStack)
        contentView.addSubview(deleteButton)
        NSLayoutConstraint.activate([
            posterView.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 15),
            posterView.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            posterView.widthAnchor.constraint(equalToConstant: 54),
            posterView.heightAnchor.constraint(equalToConstant: 72),
            posterView.topAnchor.constraint(greaterThanOrEqualTo: contentView.topAnchor, constant: 9),
            posterView.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -9),
            infoStack.leadingAnchor.constraint(equalTo: posterView.trailingAnchor, constant: 12),
            infoStack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 9),
            infoStack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -9),
            infoStack.trailingAnchor.constraint(equalTo: deleteButton.leadingAnchor, constant: -8),
            deleteButton.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -4),
            deleteButton.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            deleteButton.widthAnchor.constraint(equalToConstant: 40),
            deleteButton.heightAnchor.constraint(equalToConstant: 44)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func prepareForReuse() {
        super.prepareForReuse()
        loadTask?.cancel()
        loadTask = nil
        posterView.image = nil
        posterURL = ""
        onDelete = nil
    }

    func configure(video: SavedVideo, kind: ProfileLibraryListController.Kind, onDelete: @escaping () -> Void) {
        self.onDelete = onDelete
        titleLabel.text = video.title
        episodeLabel.text = video.episode
        episodeLabel.isHidden = video.episode.isEmpty
        if kind == .history {
            if video.position.isFinite && video.position > 0 {
                progressLabel.text = "已观看 \(Int(min(video.position, 86_400_000)) / 60) 分钟"
                progressLabel.isHidden = false
            } else {
                progressLabel.isHidden = true
            }
            let formatter = DateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .none
            dateLabel.text = formatter.string(from: video.updated)
            dateLabel.isHidden = false
        } else {
            progressLabel.isHidden = true
            dateLabel.isHidden = true
        }
        deleteButton.setImage(UIImage(systemName: kind == .history ? "trash" : "heart.slash"), for: .normal)
        loadPoster(video.poster)
    }

    private func loadPoster(_ url: String) {
        loadTask?.cancel()
        loadTask = nil
        posterView.image = nil
        posterURL = url
        guard let source = URL(string: url), ["http", "https"].contains(source.scheme?.lowercased() ?? "") else { return }
        let pixels = PosterImagePipeline.pixelBucket(Int(72 * UIScreen.main.scale * 2))
        loadTask = Task { [weak self] in
            let image = await PosterImagePipeline.shared.image(url: source, pixels: pixels, visible: true)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard let self = self, self.posterURL == url else { return }
                self.posterView.image = image
            }
        }
    }

    @objc private func deleteTapped() {
        onDelete?()
    }
}