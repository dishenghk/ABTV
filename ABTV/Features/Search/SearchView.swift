import SwiftUI

struct BiliSearchView: View {
    let mid: Int64
    let showResults: (String) -> Void

    @State private var query = ""
    @State private var history: [String] = []
    @State private var historyOwner: Int64?
    @State private var expandedHistory = false
    @State private var confirmClear = false
    @State private var hotWords: [SearchWord] = []
    @State private var hotTitle = "热门搜索"
    @State private var hotError: String?
    @State private var attempt = 0
    @State private var suggestions: [SearchWord] = []
    @State private var suggestedQuery = ""

    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var historyKey: String { "abtv.search.history.\(mid)" }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            SearchKeyboard(query: $query, submit: search)
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 54) {
                    if term.isEmpty {
                        if !history.isEmpty { historySection }
                        hotSection
                    } else {
                        SearchWordSection(title: "猜你想搜",
                                          words: [SearchWord(term)] + (suggestedQuery == term ? suggestions : []),
                                          select: search)
                    }
                }
                .padding(.top, 54)
                .padding(.bottom, 80)
                .frame(width: 1260, alignment: .leading)
            }
            .scrollIndicators(.hidden)
            .focusSection()
        }
        .frame(width: 1920, height: 1080, alignment: .topLeading)
        .background(.black)
        .onChange(of: mid, initial: true) { _, _ in
            guard historyOwner != mid else { return }
            historyOwner = mid
            history = UserDefaults.standard.stringArray(forKey: historyKey) ?? []
            query = ""
            expandedHistory = false
            confirmClear = false
        }
        .task(id: attempt) { await loadHotWords() }
        .task(id: term) { await loadSuggestions(for: term) }
        .alert("清空历史", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("确定清空", role: .destructive) {
                UserDefaults.standard.removeObject(forKey: historyKey)
                history = []
                expandedHistory = false
            }
        } message: {
            Text("清空之后就什么都没有了哦~")
        }
    }

    private var historySection: some View {
        SearchWordSection(title: "历史搜索",
                          words: (expandedHistory ? history : Array(history.prefix(3))).map { SearchWord($0) },
                          select: search) {
            if history.count > 3 {
                Button(expandedHistory ? "收起" : "展开更多") { expandedHistory.toggle() }
            }
            Button("清空") { confirmClear = true }
        }
    }

    @ViewBuilder private var hotSection: some View {
        SearchWordSection(title: hotTitle, words: hotWords, select: search)
        if hotWords.isEmpty {
            VStack(alignment: .leading, spacing: 20) {
                if let hotError {
                    Text(hotError).foregroundStyle(.white.opacity(0.7))
                    Button("重试") { attempt += 1 }.buttonStyle(SearchPillStyle())
                } else {
                    ProgressView().tint(.white)
                }
            }
            .font(.system(size: 28))
            .padding(.leading, 70)
        }
    }

    private func search(_ input: String) {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        let previous = UserDefaults.standard.stringArray(forKey: historyKey) ?? []
        history = [value] + previous.filter { $0 != value }
        UserDefaults.standard.set(history, forKey: historyKey)
        showResults(value)
    }

    private func loadHotWords() async {
        struct Response: Decodable {
            struct Group: Decodable { let title: String?; let list: [SearchWord] }
            let hotwords: Group
        }
        hotError = nil
        do {
            let response: Response = try await BiliWebCatalog.get("/x/tv/search/rec_words", ["query_type": "0"])
            try Task.checkCancellation()
            hotTitle = response.hotwords.title ?? "热门搜索"
            hotWords = SearchWord.unique(response.hotwords.list)
            if hotWords.isEmpty { hotError = "暂无热门搜索" }
        } catch {
            if !Task.isCancelled { hotError = error.localizedDescription }
        }
    }

    private func loadSuggestions(for value: String) async {
        struct Result: Decodable {
            struct Tag: Decodable { let value: String }
            let tag: [Tag]?
        }
        guard !value.isEmpty else { return }
        do {
            try await Task.sleep(for: .milliseconds(250))
            let result: Result = try await BiliWebCatalog.get("/x/tv/suggest", ["term": value])
            try Task.checkCancellation()
            let words = result.tag?.compactMap { $0.value == value ? nil : SearchWord($0.value) } ?? []
            suggestions = SearchWord.unique(words)
            suggestedQuery = value
        } catch {
            if !Task.isCancelled {
                suggestions = []
                suggestedQuery = value
            }
        }
    }
}
