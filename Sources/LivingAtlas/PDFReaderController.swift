import Combine
import PDFKit

struct PDFOutlineNode: Identifiable, Equatable {
  let id: Int
  let title: String
  let pageIndex: Int?
  let depth: Int
}

@MainActor final class PDFReaderController: ObservableObject {
  @Published private(set) var currentPageIndex = 0
  @Published private(set) var pageCount = 0
  @Published private(set) var outlineItems: [PDFOutlineNode] = []
  @Published var findBarVisible = false
  @Published var findQuery = ""
  @Published private(set) var findMatches: [PDFSelection] = []
  @Published private(set) var activeMatchIndex = 0
  @Published var tocVisible = false

  private(set) weak var view: PDFView?
  private weak var document: PDFDocument?
  private var pageChanges: AnyCancellable?
  private var destinations: [Int: PDFDestination] = [:]
  private var searchTask: Task<Void, Never>?
  private var finder: PDFMatchCollector?
  private(set) var searching = false
  private var citation: [PDFSelection] = []

  func attach(view: PDFView, document: PDFDocument) {
    if self.view === view, self.document === document { syncCurrentPage(); return }
    detach()
    if view.document !== document { view.document = document }
    self.view = view
    self.document = document
    citation = view.highlightedSelections ?? []
    pageCount = document.pageCount
    var items: [PDFOutlineNode] = []
    var remaining = 500
    func visit(_ parent: PDFOutline, depth: Int) {
      guard depth <= 5 else { return }
      for index in 0..<min(remaining, max(0, parent.numberOfChildren)) {
        guard remaining > 0 else { break }
        remaining -= 1
        guard let child = parent.child(at: index) else { continue }
        let destination = child.destination ?? (child.action as? PDFActionGoTo)?.destination
        let page = destination?.page.map { document.index(for: $0) }.flatMap { (0..<pageCount).contains($0) ? $0 : nil }
        let id = items.count
        if page != nil { destinations[id] = destination }
        let label = child.label?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        items.append(.init(id: id, title: label.isEmpty ? AtlasL10n.Studio.toc : label,
          pageIndex: page, depth: depth))
        visit(child, depth: depth + 1)
      }
    }
    if let root = document.outlineRoot { visit(root, depth: 0) }
    outlineItems = items
    syncCurrentPage()
    pageChanges = NotificationCenter.default.publisher(for: .PDFViewPageChanged, object: view)
      .receive(on: RunLoop.main).sink { [weak self] _ in self?.syncCurrentPage() }
  }

  func detach() {
    pageChanges = nil
    clearSearch()
    view = nil
    document = nil
    citation = []
    destinations = [:]
    outlineItems = []
    pageCount = 0
    currentPageIndex = 0
    tocVisible = false
    findBarVisible = false
  }

  func syncCurrentPage() {
    guard let document, view?.document === document, let page = view?.currentPage else { return }
    let index = document.index(for: page)
    if (0..<pageCount).contains(index), index != currentPageIndex { currentPageIndex = index }
  }

  func goToPage(_ oneBasedPage: Int) {
    let index = max(1, min(pageCount, oneBasedPage)) - 1
    guard let view, let document, view.document === document, let page = document.page(at: index) else { return }
    view.go(to: page)
    currentPageIndex = index
  }

  func goToOutline(_ node: PDFOutlineNode) {
    guard let index = node.pageIndex else { return }
    if let destination = destinations[node.id], view?.document === document {
      view?.go(to: destination)
      currentPageIndex = index
    } else { goToPage(index + 1) }
  }

  // PDFKit's currentSelection belongs exclusively to the reader and excerpt tools.
  func citationChanged(in view: PDFView) {
    guard self.view === view, view.document === document else { return }
    citation = view.highlightedSelections ?? []
    if !findMatches.isEmpty { view.highlightedSelections = findMatches }
  }

  func search(_ query: String) {
    let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty, let document, view?.document === document else { clearSearch(); return }
    if findQuery != query { findQuery = query }
    cancelFind()
    searching = true
    searchTask = Task { [weak self, weak document] in
      // Wait for PDFKit to finish cancelling before installing the next delegate.
      while document?.isFinding == true {
        do { try await Task.sleep(for: .milliseconds(15)) } catch { return }
      }
      guard !Task.isCancelled, let self, let document, self.document === document else { return }
      let collector = PDFMatchCollector { [weak self, weak document] collector in
        guard let self, let document, self.document === document, self.finder === collector else { return }
        document.delegate = collector.previous
        self.finder = nil
        self.searching = false
        guard self.findQuery == query, self.view?.document === document else { return }
        self.findMatches = collector.matches
        if !collector.matches.isEmpty { self.showMatch(0) }
      }
      collector.previous = document.delegate
      finder = collector
      document.delegate = collector
      document.beginFindString(trimmed, withOptions: .caseInsensitive)
    }
  }

  func nextMatch() { showMatch(activeMatchIndex + 1) }
  func previousMatch() { showMatch(activeMatchIndex - 1) }

  private func showMatch(_ index: Int) {
    guard !findMatches.isEmpty, let view, view.document === document else { return }
    findMatches[activeMatchIndex].color = NSColor.systemYellow.withAlphaComponent(0.28)
    activeMatchIndex = (index + findMatches.count) % findMatches.count
    let match = findMatches[activeMatchIndex]
    match.color = NSColor.systemOrange.withAlphaComponent(0.65)
    view.highlightedSelections = findMatches
    view.go(to: match)
    syncCurrentPage()
  }

  func clearSearch() {
    findQuery = ""
    cancelFind()
  }

  private func cancelFind() {
    searchTask?.cancel()
    searchTask = nil
    if let finder, document?.delegate === finder {
      document?.delegate = finder.previous
      document?.cancelFindString()
    }
    finder = nil
    searching = false
    findMatches = []
    activeMatchIndex = 0
    if let document, view?.document === document { view?.highlightedSelections = citation }
  }
}

private final class PDFMatchCollector: NSObject, PDFDocumentDelegate {
  weak var previous: PDFDocumentDelegate?
  var matches: [PDFSelection] = []
  let finish: (PDFMatchCollector) -> Void

  init(finish: @escaping (PDFMatchCollector) -> Void) { self.finish = finish }

  func didMatchString(_ instance: PDFSelection) {
    instance.color = NSColor.systemYellow.withAlphaComponent(0.28)
    matches.append(instance)
  }

  func documentDidEndDocumentFind(_ notification: Notification) {
    DispatchQueue.main.async { self.finish(self) }
  }
}
