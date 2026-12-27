import SwiftUI
import Combine

enum SearchFilter: String, CaseIterable, Identifiable {
    case all = "Alle"
    case gerDub = "Ger Dub"
    
    var id: String { rawValue }
}

struct SearchAnime: Identifiable, Hashable, Codable {
    let id: UUID
    let title: String
    let imageURL: URL?
    let url: String

    init(id: UUID = UUID(), title: String, imageURL: URL? = nil, url: String = "") {
        self.id = id
        self.title = title
        self.imageURL = imageURL
        self.url = url
    }
}

class SearchViewModel: ObservableObject {
    @Published var query = ""
    @Published var filter: SearchFilter = .all
    @Published var results: [SearchAnime] = []
    @Published var isLoading = false
    
    private var cancellables = Set<AnyCancellable>()
    
    init() {
        Publishers.CombineLatest(
            $query
                .debounce(for: .seconds(0.3), scheduler: DispatchQueue.main)
                .removeDuplicates(),
            $filter
        )
        .sink { [weak self] (query, filter) in
            self?.performSearch(query: query, filter: filter)
        }
        .store(in: &cancellables)
        
        performSearch(query: "", filter: .all)
    }
    
    private func performSearch(query: String, filter: SearchFilter) {
        isLoading = true
        Task {
            do {
                let items: [MediaItem]
                if query.isEmpty {
                    // 1. Try to load live popular suggestions from AniWorld home feed
                    if let homeRows = try? await AniworldEngine.shared.fetchHomePage(),
                       let popular = homeRows.first(where: { $0.title.localizedCaseInsensitiveContains("beliebt") })?.items,
                       !popular.isEmpty {
                        items = popular
                    } else {
                        // 2. Curated fallback if offline
                        items = Anime.curatedList.prefix(24).map { anime in
                            return MediaItem(
                                title: anime.title,
                                url: anime.url,
                                posterUrl: anime.posterURL?.absoluteString ?? "",
                                description: anime.synopsis,
                                genres: anime.genres.joined(separator: ", "),
                                site: "aniworld",
                                tags: anime.genres,
                                rank: anime.rank
                            )
                        }
                    }
                } else {
                    items = try await AniworldEngine.shared.search(keyword: query)
                }
                let filtered = (filter == .gerDub) ? items.filter { it in
                    it.tags.contains(where: { $0.localizedCaseInsensitiveContains("ger") && !$0.localizedCaseInsensitiveContains("sub") })
                } : items
                let fetched = filtered.map { SearchAnime(title: $0.title, imageURL: $0.coverURL, url: $0.url) }
                await MainActor.run {
                    self.results = fetched
                    self.isLoading = false
                }
            } catch {
                await MainActor.run {
                    self.results = []
                    self.isLoading = false
                }
            }
        }
    }
    
    func clear() {
        query = ""
    }
}

struct SearchView: View {
    @StateObject private var vm = SearchViewModel()
    private let accent = Color(hex: "#10B981")
    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]
    
    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                // Unified Compact Header (matches Bibliothek, Kalender & Genres)
                Text("Suche")
                    .font(.title2.bold())
                    .foregroundColor(.white)
                    .padding(.horizontal, 16)
                    .padding(.top, 6)

                // Search Input
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass")
                        .foregroundColor(accent)
                    TextField("Anime suchen...", text: $vm.query)
                        .foregroundColor(.white)
                        .disableAutocorrection(true)
                        .textInputAutocapitalization(.never)
                    if !vm.query.isEmpty {
                        Button(action: { vm.clear() }) {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.gray)
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(Color(hex: "#141824"))
                .cornerRadius(10)
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(Color.white.opacity(0.08), lineWidth: 1)
                )
                .padding(.horizontal, 16)
                
                // Unified Pill Filter Switch (matches Bibliothek | Verlauf)
                HStack(spacing: 8) {
                    ForEach(SearchFilter.allCases) { filter in
                        let isSelected = vm.filter == filter
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                vm.filter = filter
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: filter == .all ? "square.grid.2x2.fill" : "headphones")
                                    .font(.caption.bold())
                                Text(filter.rawValue)
                                    .font(.subheadline.bold())
                            }
                            .foregroundColor(isSelected ? .black : .white.opacity(0.8))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(isSelected ? accent : Color(hex: "#141824"))
                            .cornerRadius(10)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(isSelected ? accent : Color.white.opacity(0.08), lineWidth: 1)
                            )
                        }
                    }
                }
                .padding(.horizontal, 16)
                
                if vm.isLoading {
                    ProgressView()
                        .tint(accent)
                        .scaleEffect(1.3)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                }
                
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach(vm.results) { item in
                            let targetAnime = Anime(
                                title: item.title,
                                posterURL: item.imageURL,
                                url: item.url
                            )
                            NavigationLink(destination: DetailView(anime: targetAnime)) {
                                AnimeGridItem(anime: item)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle("")
            .navigationBarHidden(true)
            .background(Color(hex: "#090B10").ignoresSafeArea())
        }
        .preferredColorScheme(.dark)
    }
}

struct AnimeGridItem: View {
    let anime: SearchAnime
    
    private var resolvedImageURL: URL? {
        if let u = anime.imageURL, !u.absoluteString.isEmpty, !u.absoluteString.contains("placeholder"), !u.absoluteString.contains("/public/img/cover/") {
            return u
        }
        return nil
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            AsyncImage(url: resolvedImageURL) { phase in
                switch phase {
                case .empty:
                    ZStack {
                        Color(hex: "#1A1C22")
                        ProgressView().tint(Color(hex: "#10B981"))
                    }
                    .frame(height: 145)
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(height: 145)
                        .clipped()
                case .failure:
                    Color(hex: "#1A1C22")
                        .frame(height: 145)
                        .overlay {
                            Image(systemName: "film")
                                .font(.title2)
                                .foregroundStyle(.secondary)
                        }
                @unknown default:
                    Color(hex: "#1A1C22")
                        .frame(height: 145)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(Color.white.opacity(0.1), lineWidth: 0.8)
            )
            
            Text(anime.title)
                .font(.caption.bold())
                .foregroundColor(.white)
                .lineLimit(2)
        }
        .padding(8)
        .background(Color(hex: "#141519"))
        .cornerRadius(12)
    }
}

struct AnimeDetailView: View {
    let anime: SearchAnime
    
    var body: some View {
        VStack {
            AsyncImage(url: anime.imageURL) { phase in
                switch phase {
                case .empty:
                    Color.gray.opacity(0.3)
                case .success(let image):
                    image
                        .resizable()
                        .scaledToFit()
                case .failure:
                    Image(systemName: "photo")
                        .resizable()
                        .scaledToFit()
                        .foregroundStyle(.secondary)
                @unknown default:
                    EmptyView()
                }
            }
            .frame(maxHeight: 300)
            .padding()
            
            Text(anime.title)
                .font(.title2)
                .foregroundColor(.white)
                .padding()
            
            Spacer()
        }
        .navigationTitle(anime.title)
        .background(Color.black.ignoresSafeArea())
    }
}