import SwiftUI
import MapKit

// MARK: - 집·직장 위치 (Phase 4 교통 준비)
// 위치는 기기 안에만 저장해요. 아직 어디에도 보내지 않아요.
// 검색은 Apple 지도 검색(MKLocalSearch)을 써요. 위치 권한은 필요 없어요.
// 교통이 Premium이라, 잠겨 있으면 잠금 카드를 보여 줘요.

/// 집 위치: 하나뿐이라 기기 설정(UserDefaults)에 저장해요. 직장 위치는 Workplace.location
@MainActor
final class HomeLocationStore: ObservableObject {
    static let shared = HomeLocationStore()
    static let key = "commute.homeLocation"

    @Published var location: PlaceLocation? {
        didSet { save() }
    }

    init() {
        location = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(PlaceLocation.self, from: $0) }
    }

    private func save() {
        if let location, let data = try? JSONEncoder().encode(location) {
            UserDefaults.standard.set(data, forKey: Self.key)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.key)
        }
    }
}

extension PlaceLocation {
    /// 설정 줄 설명: "Calgary Public Library · 800 3 St SE" / 주소가 없으면 이름만
    var summaryText: String {
        address.isEmpty ? name : "\(name) · \(address)"
    }
}

// MARK: - 화면: Settings > Home location

struct HomeLocationView: View {
    @ObservedObject private var home = HomeLocationStore.shared

    var body: some View {
        LocationPickerView(
            title: "Home location",
            purpose: "Where your trips to work start and after-work trips end.",
            current: home.location,
            onSave: { home.location = $0 },
            onRemove: { home.location = nil }
        )
    }
}

// MARK: - 화면: Settings > Workplaces > Location

struct WorkplaceLocationView: View {
    let workplaceID: UUID
    @EnvironmentObject private var store: ShiftStore

    private var workplace: Workplace? {
        store.workplaces.first { $0.id == workplaceID }
    }

    var body: some View {
        LocationPickerView(
            title: workplace.map { "\($0.name) location" } ?? "Workplace location",
            purpose: "Where your trips to this workplace end.",
            current: workplace?.location,
            onSave: { place in update { $0.location = place } },
            onRemove: { update { $0.location = nil } }
        )
    }

    /// 최신 직장 정보를 가져와 고친 뒤 저장 (근무에도 반영돼요)
    private func update(_ change: (inout Workplace) -> Void) {
        guard var latest = workplace else { return }
        change(&latest)
        store.updateWorkplace(latest)
    }
}

// MARK: - 위치 고르기 화면 (집·직장 같이 씀)

struct LocationPickerView: View {
    let title: String
    let purpose: String
    let current: PlaceLocation?
    let onSave: (PlaceLocation) -> Void
    let onRemove: () -> Void

    @ObservedObject private var premium = PremiumAccess.shared
    @ObservedObject private var weather = WeatherStore.shared
    @StateObject private var search = PlaceSearch()
    @State private var resolvingID: String?          // 고른 결과의 좌표를 찾는 중
    @State private var message: String?
    @State private var isConfirmingRemove = false

    var body: some View {
        Group {
            if premium.isUnlocked(.transit) {
                list
            } else {
                ScrollView {
                    PremiumLockedCard(title: "Transit Assistant")
                        .padding(24)
                }
            }
        }
        .foregroundStyle(AppColor.primary)
        .background(AppColor.background)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .onAppear { search.setRegion(around: weather.city) }
        .confirmationDialog("Remove this location?", isPresented: $isConfirmingRemove, titleVisibility: .visible) {
            Button("Remove location", role: .destructive) { onRemove() }
        }
    }

    private var list: some View {
        List {
            // 지금 저장된 위치
            Section {
                if let current {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(current.name)
                            .font(AppFont.montserrat(15, .semibold, relativeTo: .body))
                        if !current.address.isEmpty {
                            Text(current.address)
                                .font(AppFont.montserrat(12, relativeTo: .caption))
                                .foregroundStyle(AppColor.primary.opacity(0.7))
                        }
                    }
                    Button("Remove location", role: .destructive) {
                        isConfirmingRemove = true
                    }
                    .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
                } else {
                    Text("Not set. Search for an address or place below.")
                        .font(AppFont.montserrat(13, relativeTo: .subheadline))
                        .foregroundStyle(AppColor.primary.opacity(0.7))
                }
            } header: {
                Text(purpose)
                    .font(AppFont.montserrat(12, relativeTo: .footnote))
                    .textCase(nil)
            } footer: {
                Text("Saved only on this device.")
                    .font(AppFont.montserrat(11, relativeTo: .caption))
            }

            if let message {
                Section {
                    Text(message)
                        .font(AppFont.montserrat(12, relativeTo: .footnote))
                        .foregroundStyle(AppColor.primary.opacity(0.7))
                }
            }

            // B. 입력한 글자 그대로 Apple 지도 전체 검색 (추천에 정확한 주소가 없을 때)
            if !search.trimmedQuery.isEmpty {
                Section {
                    Button {
                        Task { await searchTyped() }
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 14, weight: .semibold))
                            Text("Search for \u{201C}\(search.trimmedQuery)\u{201D}")
                                .font(AppFont.montserrat(14, .semibold, relativeTo: .body))
                                .lineLimit(1)
                            Spacer()
                            if search.isSearchingFull {
                                ProgressView()
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(search.isSearchingFull || resolvingID != nil)

                    if search.fullSearchFoundNothing {
                        Text("No results. Check the address and try again.")
                            .font(AppFont.montserrat(12, relativeTo: .footnote))
                            .foregroundStyle(AppColor.primary.opacity(0.7))
                    }
                }
            }

            // 전체 검색 결과: 번호까지 있는 정확한 주소
            if !search.fullResults.isEmpty {
                Section {
                    ForEach(search.fullResults, id: \.self) { item in
                        let place = PlaceSearch.place(from: item)
                        Button {
                            save(place)
                        } label: {
                            placeLabel(title: place.name, subtitle: place.address, isLoading: false)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    sectionHeader("Results")
                }
            }

            // A. 입력하는 동안 추천 (주소만)
            if !search.results.isEmpty {
                Section {
                    ForEach(search.results, id: \.self) { result in
                        resultRow(result)
                    }
                } header: {
                    sectionHeader("Suggestions")
                }
            } else if search.failed {
                Section {
                    Text("Search isn't available right now. Check your connection and try again.")
                        .font(AppFont.montserrat(12, relativeTo: .footnote))
                        .foregroundStyle(AppColor.primary.opacity(0.7))
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .searchable(text: $search.query, prompt: "Search address or place")
        .onSubmit(of: .search) {           // 키보드의 검색 버튼 = 전체 검색
            Task { await searchTyped() }
        }
    }

    private func resultRow(_ result: MKLocalSearchCompletion) -> some View {
        let id = PlaceSearch.id(of: result)
        return Button {
            Task { await choose(result) }
        } label: {
            placeLabel(title: result.title, subtitle: result.subtitle, isLoading: resolvingID == id)
        }
        .buttonStyle(.plain)
        .disabled(resolvingID != nil)
    }

    private func placeLabel(title: String, subtitle: String, isLoading: Bool) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(AppFont.montserrat(14, relativeTo: .body))
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(AppFont.montserrat(11, relativeTo: .caption))
                        .foregroundStyle(AppColor.primary.opacity(0.7))
                }
            }
            Spacer()
            if isLoading {
                ProgressView()
            }
        }
        .contentShape(Rectangle())
    }

    private func sectionHeader(_ text: String) -> some View {
        Text(text)
            .font(AppFont.montserrat(12, .semibold, relativeTo: .footnote))
            .textCase(nil)
    }

    private func save(_ place: PlaceLocation) {
        onSave(place)
        message = nil
        search.query = ""
    }

    /// 입력한 글자 그대로 검색
    @MainActor
    func searchTyped() async {
        message = nil
        await search.searchFull()
    }

    /// 고른 결과의 좌표를 찾아 저장해요
    @MainActor
    func choose(_ result: MKLocalSearchCompletion) async {
        resolvingID = PlaceSearch.id(of: result)
        message = nil
        if let place = await PlaceSearch.resolve(result) {
            save(place)
        } else {
            message = "Couldn't find that place. Try another search."
        }
        resolvingID = nil
    }
}

// MARK: - Apple 지도 주소 검색 (입력하는 동안 결과 추천)

@MainActor
final class PlaceSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var query = "" {
        didSet {
            let text = trimmedQuery
            if text.isEmpty {
                results = []
                failed = false
            }
            // 글자를 바꾸면 지난 전체 검색 결과는 지워요
            fullResults = []
            fullSearchFoundNothing = false
            completer.queryFragment = text
        }
    }
    @Published private(set) var results: [MKLocalSearchCompletion] = []   // 입력 중 추천
    @Published private(set) var failed = false
    @Published private(set) var fullResults: [MKMapItem] = []             // 전체 검색 결과
    @Published private(set) var isSearchingFull = false
    @Published private(set) var fullSearchFoundNothing = false

    private let completer = MKLocalSearchCompleter()
    private var region: MKCoordinateRegion?

    var trimmedQuery: String { query.trimmingCharacters(in: .whitespaces) }

    override init() {
        super.init()
        completer.delegate = self
        // 주소만 추천해요. 장소 종류를 섞으면 주소 추천이 이상해질 수 있어요 (건물 이름은 전체 검색으로)
        completer.resultTypes = .address
    }

    /// 날씨 도시가 있으면 그 근처 결과를 먼저 보여 줘요 (위치 권한 없이)
    func setRegion(around city: WeatherCity?) {
        guard let latitude = city?.latitude, let longitude = city?.longitude else { return }
        let nearby = MKCoordinateRegion(
            center: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            latitudinalMeters: 60_000, longitudinalMeters: 60_000)
        region = nearby
        completer.region = nearby
    }

    /// 입력한 글자 그대로 Apple 지도 검색: 번호까지 있는 정확한 주소와 건물·가게
    func searchFull() async {
        let text = trimmedQuery
        guard !text.isEmpty, !isSearchingFull else { return }
        isSearchingFull = true
        fullSearchFoundNothing = false
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = text
        if let region { request.region = region }
        let items = (try? await MKLocalSearch(request: request).start().mapItems) ?? []
        isSearchingFull = false
        guard text == trimmedQuery else { return }   // 검색하는 동안 글자가 바뀌었으면 버려요
        fullResults = Array(items.prefix(10))
        fullSearchFoundNothing = items.isEmpty
    }

    /// 지도 결과 → 이름·주소·좌표
    static func place(from item: MKMapItem) -> PlaceLocation {
        let placemark = item.placemark
        let address = placemark.title ?? ""
        let name = item.name ?? address
        return PlaceLocation(
            name: name,
            address: address == name ? "" : address,
            latitude: placemark.coordinate.latitude,
            longitude: placemark.coordinate.longitude
        )
    }

    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        MainActor.assumeIsolated {
            guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            results = completer.results
            failed = false
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            results = []
            failed = true
        }
    }

    static func id(of result: MKLocalSearchCompletion) -> String {
        "\(result.title)|\(result.subtitle)"
    }

    /// 추천 결과 → 이름·주소·좌표. 못 찾으면 nil
    static func resolve(_ result: MKLocalSearchCompletion) async -> PlaceLocation? {
        let request = MKLocalSearch.Request(completion: result)
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else { return nil }
        return place(from: item)
    }
}
