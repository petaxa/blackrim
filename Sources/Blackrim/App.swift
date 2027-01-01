import SwiftUI
import UniformTypeIdentifiers

@MainActor final class Store: ObservableObject {
  @Published var url: URL?
  @Published var repo = Repo()
  @Published var graph = Graph()
  @Published var filter = Filter() { didSet { if filter != oldValue { layout() } } }
  @Published var selected: Int?
  @Published var message = ""
  @Published var loading = false
  @Published var updating = false
  var revision = 0, generation = 0
  var anchor: Int?
  var destination: Int?
  var expanded: Bool?
  var exceptions = Set<String>()
  var job: Task<Void, Never>?
  // Launch arguments belong to the first window only.
  private static var launchPath = CommandLine.arguments.dropFirst().first
  func start() -> Bool {
    defer { Self.launchPath = nil }
    guard let path = Self.launchPath, path.hasPrefix("/") else { return true }
    load(URL(fileURLWithPath: path))
    return false
  }
  func load(_ path: URL, network: Bool = false) {
    guard !loading else { return }
    loading = true
    message = ""
    Task {
      do {
        let new = try await Task.detached(priority: .userInitiated) {
          try Git(url: path).load(network: network)
        }.value
        if path != url {
          filter = Filter()
          exceptions.removeAll()
          expanded = nil
          if !new.branches.contains(where: { !$0.remote }) { filter.scope = "すべて" }
        }
        selected = nil
        graph = Graph()
        revision += 1
        url = path
        repo = new
        layout()
      } catch { message = error.localizedDescription }
      loading = false
    }
  }
  func layout(keep: Int? = nil) {
    generation += 1
    let token = generation
    let repo = repo
    let filter = filter
    let exceptions = exceptions
    let expanded = expanded
    let node = selected.map { graph.order[graph.rows[$0].start] }
    job?.cancel()
    updating = true
    job = Task {
      do {
        try await Task.sleep(for: .milliseconds(45))
        let result = try await Task.detached(priority: .userInitiated) {
          try Graph(repo, filter.select(repo), exceptions: exceptions, expanded: expanded)
        }.value
        guard generation == token else { return }
        anchor = keep
        destination = keep.flatMap { index in
          let id = self.graph.order[self.graph.rows[index].start]
          return result.rows.firstIndex {
            result.order[$0.start] <= id && result.order[$0.end] >= id
          }
        }
        selected = node.flatMap { id in
          result.rows.firstIndex { result.order[$0.start] <= id && result.order[$0.end] >= id }
        }
        revision += 1
        graph = result
        message = ""
      } catch {
        guard generation == token else { return }
        message = "正規表現を確認してください"
        graph = Graph()
        selected = nil
        revision += 1
      }
      updating = false
    }
  }
  func choose(_ i: Int, _ toggle: Bool) {
    guard graph.rows.indices.contains(i) else { return }
    let r = graph.rows[i]
    if toggle && r.canFold {
      let name = repo.commits[graph.order[r.segmentStart]].id
      if !exceptions.insert(name).inserted { exceptions.remove(name) }
      layout(keep: i)
    } else {
      selected = i
    }
  }
  func all(_ open: Bool) {
    exceptions.removeAll()
    expanded = open
    layout(keep: selected)
  }
}

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate {
  func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    true
  }
}

@main struct BlackrimApp: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
  private var revision: String? {
    guard let value = Bundle.main.infoDictionary?["BlackrimRevision"] as? String,
      value != "development" else { return nil }
    return value
  }
  private var versionLabel: String {
    let info = Bundle.main.infoDictionary
    guard let version = info?["CFBundleShortVersionString"] as? String,
      let build = info?["CFBundleVersion"] as? String
    else { return "開発版" }
    return "\(version)（ビルド \(build)）" + (revision == nil ? " 開発版" : "")
  }

  var body: some Scene {
    WindowGroup {
      Browser()
        .frame(minWidth: 780, minHeight: 460)
    }.windowStyle(.hiddenTitleBar).defaultSize(width: 1260, height: 800)
      .commands {
        CommandGroup(replacing: .appInfo) {
          Button("Blackrim について") {
            NSApp.orderFrontStandardAboutPanel(nil)
          }
          Menu("バージョン \(versionLabel)") {
            if let revision {
              Text("コミット \(revision.prefix(12))")
            }
            Button("バージョン情報をコピー") {
              let pasteboard = NSPasteboard.general
              pasteboard.clearContents()
              let suffix = revision.map { " · \($0)" } ?? ""
              pasteboard.setString("Blackrim \(versionLabel)\(suffix)", forType: .string)
            }
            Button("起動中の Blackrim を Finder に表示") {
              NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
            }
          }
        }
      }
  }
}
struct Browser: View {
  @StateObject var s = Store()
  @FocusState var searching: Bool
  @State private var choosingFolder = false
  @State private var started = false
  @State var info = false
  @State var showFilters = false
  @State var showBranches = false
  @State var branchQuery = ""
  var body: some View {
    VStack(spacing: 0) {
      header
      Divider()
      if !s.message.isEmpty {
        Text(s.message).foregroundStyle(.orange).padding(8).textSelection(.enabled)
      }
      if s.url == nil {
        ContentUnavailableView {
          VStack(spacing: 4) {
            Image(nsImage: NSApp.applicationIconImage)
              .resizable().frame(width: 96, height: 96).accessibilityHidden(true)
            Text("Blackrim")
          }
        } description: {
          Text("ローカルの Git リポジトリを選択してください")
        } actions: {
          if s.loading {
            ProgressView()
          } else {
            Button("フォルダを開く…") { choosingFolder = true }.buttonStyle(.borderedProminent)
              .keyboardShortcut("o")
          }
        }
      } else {
        if s.graph.rows.isEmpty && (s.loading || s.updating) {
          ProgressView("履歴を読み込み中…").frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if s.graph.rows.isEmpty {
          ContentUnavailableView(
            "該当するブランチがありません", systemImage: "line.3.horizontal.decrease.circle",
            description: Text("条件を解除するか、リモートを含めてください"))
        } else {
          CanvasView(
            graph: s.graph, repo: s.repo, revision: s.revision, selected: s.selected,
            anchor: s.anchor, destination: s.destination, action: s.choose)
          if let i = s.selected, s.graph.rows.indices.contains(i) {
            Divider()
            inspector(s.graph.rows[i]).overlay(alignment: .topTrailing) {
              Button {
                s.selected = nil
              } label: {
                Image(systemName: "xmark.circle.fill")
              }.buttonStyle(.plain).padding(10).keyboardShortcut(.cancelAction)
            }
          }
        }
        Divider()
        HStack {
          Button {
            info.toggle()
          } label: {
            Label("判定について", systemImage: "info.circle").labelStyle(.iconOnly)
          }.popover(isPresented: $info) {
            Text(
              """
              取り込み済み  ·  基準の履歴から先端に到達可能（早送りを含む）
              Squash候補  ·  同じ先端の main 向け統合済み PR で統合コミットの親が一つ、または共通の起点からの複数変更が基準の単一変更と同一ツリー。詳細欄に根拠を表示します。
              未マージ候補  ·  先端が基準履歴に含まれず、該当するマージ済み PR を未確認。手動の取り込みは判定できません。

              派生は現在の先端の包含で判定します。バックアップは名前から推定します。
              PR は origin と同一の GitHub リポジトリで名前・先端が一致するもののみ。照会には認証済み gh が必要です。
              追跡参照なしはローカルの情報です。照会で見つからない場合も削除履歴は不明です。
              """
            ).frame(width: 380).padding()
          }
          Text(s.repo.checked.isEmpty ? "ローカル情報のみ" : s.repo.checked).lineLimit(2).help(
            s.repo.checked)
          if let url = s.url {
            Button {
              s.load(url)
            } label: {
              Image(systemName: "arrow.clockwise")
            }
            .keyboardShortcut("r").help("ローカル履歴を再読み込み").disabled(s.loading)
            Button("origin・PR を照会") { s.load(url, network: true) }.disabled(s.loading)
          }
          Spacer()
          if s.repo.shallow { Text("浅い履歴").foregroundStyle(.orange) }
          Text(
            "\(s.graph.refs.count) ブランチ   ·   \(s.graph.order.count) コミット   ·   \(s.graph.rows.count) 行"
          ).monospacedDigit()
          Button("すべて展開") { s.all(true) }
          Button("折りたたむ") { s.all(false) }
        }.buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
          .padding(.horizontal, 18).padding(.vertical, 8).background(Color.white.opacity(0.025))
      }
    }
    .navigationTitle(s.url?.lastPathComponent ?? "Blackrim")
    .preferredColorScheme(.dark)
    .background(Color(nsColor: History.background))
    .ignoresSafeArea(.container, edges: .top)
    .onAppear {
      guard !started else { return }
      started = true
      choosingFolder = s.start()
    }
    .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
      switch result {
      case .success(let url): s.load(url)
      case .failure(let error): s.message = error.localizedDescription
      }
    }
  }
  var filterCount: Int { active.count + (s.filter.backups ? 1 : 0) }
  var header: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack(spacing: 12) {
        Divider().frame(height: 18)
        if let url = s.url {
          Text(url.lastPathComponent).font(.system(size: 15, weight: .semibold))
            .lineLimit(1).truncationMode(.middle).help(url.path)
          Divider().frame(height: 18)
          Button {
            branchQuery = ""
            showBranches.toggle()
          } label: {
            control("表示ブランチ", "point.3.connected.trianglepath.dotted", s.filter.focus.count)
          }.keyboardShortcut("b").help("表示するブランチを選択 ⌘B")
            .popover(isPresented: $showBranches) { branches }
          Button {
            showFilters.toggle()
          } label: {
            control("フィルター", "slider.horizontal.3", filterCount)
          }.keyboardShortcut("f", modifiers: [.command, .shift]).help("フィルター ⇧⌘F")
            .popover(isPresented: $showFilters) { FilterPanel(store: s) }
          Spacer(minLength: 0)
          if s.loading || s.updating { ProgressView().controlSize(.small) }
          HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("ブランチを検索  ⌘F", text: $s.filter.query).textFieldStyle(.plain).focused(
              $searching
            )
            .background(Button("") { searching = true }.keyboardShortcut("f").hidden())
            if !s.filter.query.isEmpty {
              Button {
                s.filter.query = ""
              } label: {
                Image(systemName: "xmark.circle.fill")
              }.buttonStyle(.plain)
            }
            Menu {
              Picker("検索方法", selection: $s.filter.mode) {
                ForEach(["部分一致", "正規表現", "glob"], id: \.self) { Text($0) }
              }
            } label: {
              HStack(spacing: 4) {
                Text(s.filter.mode)
                Image(systemName: "chevron.down").font(.caption2)
              }
            }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().font(.callout)
          }.padding(.horizontal, 10).frame(minWidth: 220, maxWidth: 310, minHeight: 31)
            .overlay(
              RoundedRectangle(cornerRadius: 7).stroke(Color.white.opacity(searching ? 0.55 : 0.2)))
        } else {
          Text("Blackrim").font(.headline)
          Spacer()
        }
      }.buttonStyle(.plain).font(.system(size: 14))
        .padding(.leading, 78).frame(height: 48)
        .background(WindowDragGestureView())
      if s.url != nil && (filterCount > 0 || !s.filter.focus.isEmpty) {
        HStack {
          ScrollView(.horizontal, showsIndicators: false) {
            HStack {
              ForEach(s.filter.focus.sorted(), id: \.self) { name in
                chip(name) { s.filter.focus.remove(name) }
              }
              ForEach(active, id: \.0) { title, key in
                chip(title) {
                  s.filter[keyPath: key] = s.filter.resettingConditions(in: s.repo)[keyPath: key]
                }
              }
              if s.filter.backups { chip("バックアップ候補") { s.filter.backups = false } }
            }
          }
          if !s.filter.focus.isEmpty {
            Button("選択解除") { s.filter.focus.removeAll() }.buttonStyle(.link)
          }
          if filterCount > 0 {
            Button("フィルター解除") { s.filter = s.filter.resettingConditions(in: s.repo) }.buttonStyle(
              .link)
          }
        }.font(.callout).padding(.bottom, 10).frame(height: 36)
      }
    }.padding(.horizontal, 16).background(Color(white: 0.075))
  }
  func control(_ title: String, _ icon: String, _ count: Int) -> some View {
    HStack(spacing: 6) {
      Image(systemName: icon)
      Text(title)
      if count > 0 { Text(String(count)).monospacedDigit().bold() }
      Image(systemName: "chevron.down").font(.caption2)
    }.fixedSize().font(.system(size: 13, weight: .medium))
      .padding(.horizontal, 10).frame(height: 30)
      .foregroundStyle(count > 0 ? Color(red: 0.65, green: 0.81, blue: 1) : .primary)
      .background(
        count > 0 ? Color.blue.opacity(0.18) : Color.white.opacity(0.07),
        in: RoundedRectangle(cornerRadius: 7)
      )
      .contentShape(Rectangle())
  }
  var active: [(String, WritableKeyPath<Filter, String>)] {
    let keys: [(String, WritableKeyPath<Filter, String>)] = [
      ("範囲", \.scope), ("統合", \.status), ("Worktree", \.work), ("PR", \.pr), ("リモート", \.presence),
      ("先端を含む", \.ancestor),
    ]
    let defaults = s.filter.resettingConditions(in: s.repo)
    return keys.compactMap { name, key in
      let value = s.filter[keyPath: key]
      return value == defaults[keyPath: key] ? nil : (name + " · " + value, key)
    }
  }
  func chip(_ title: String, _ remove: @escaping () -> Void) -> some View {
    Button(action: remove) {
      HStack(spacing: 5) {
        Text(title)
        Image(systemName: "xmark").font(.caption2.bold())
      }
      .padding(.horizontal, 9).padding(.vertical, 4).background(
        Color.accentColor.opacity(0.13), in: Capsule())
    }.buttonStyle(.plain)
  }
  var branches: some View {
    let matches = s.repo.branches.filter {
      branchQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(branchQuery)
    }
    return VStack(spacing: 12) {
      HStack {
        Text("表示ブランチ").font(.headline)
        Spacer()
        Text(s.filter.focus.isEmpty ? "選択なし · 条件に合う全件" : "\(s.filter.focus.count) 件選択中")
          .foregroundStyle(.secondary)
      }
      TextField("候補を検索", text: $branchQuery).textFieldStyle(.roundedBorder)
      HStack {
        Button("候補をすべて選択") { s.filter.include(matches) }.disabled(matches.isEmpty)
        Spacer()
        Button("選択解除") { s.filter.focus.removeAll() }.disabled(s.filter.focus.isEmpty)
      }.buttonStyle(.link)
      ScrollView {
        LazyVStack(spacing: 2) {
          ForEach(matches) { b in
            branchButton(b)
          }
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { if matches.isEmpty { Text("一致するブランチがありません").foregroundStyle(.secondary) } }
      Divider()
      HStack {
        Text("\(s.graph.refs.count) ブランチを表示").foregroundStyle(.secondary)
        Spacer()
        Button("完了") { showBranches = false }.keyboardShortcut(.defaultAction)
      }
    }.padding(16).frame(width: 380, height: 440)
  }
  func branchButton(_ b: Branch) -> some View {
    let checked = s.filter.focus.contains(b.name)
    return Button {
      if checked {
        s.filter.focus.remove(b.name)
      } else {
        s.filter.include([b])
      }
    } label: {
      HStack {
        Image(
          systemName: checked ? "checkmark.square.fill" : "square"
        )
        .foregroundStyle(Color.accentColor)
        Text(b.name).lineLimit(1).truncationMode(.middle)
        Spacer()
        if b.current { Text("現在").font(.caption).foregroundStyle(.secondary) }
        if b.remote { Text("リモート").font(.caption).foregroundStyle(.secondary) }
        if b.backupOf != nil { Image(systemName: "clock.arrow.circlepath") }
        if !b.path.isEmpty { Image(systemName: "folder") }
      }.padding(.horizontal, 8).frame(height: 30)
        .background(
          checked ? Color.blue.opacity(0.12) : Color.clear,
          in: RoundedRectangle(cornerRadius: 6)
        )
        .contentShape(Rectangle())
    }.buttonStyle(.plain).help(b.name + " · " + b.status + " · " + b.path)
      .accessibilityAddTraits(checked ? .isSelected : [])
  }
  func inspector(_ row: Row) -> some View {
    let c = s.repo.commits[s.graph.order[row.start]]
    let refs = row.labels.isEmpty ? [row.owner] : row.labels
    return ScrollView {
      VStack(alignment: .leading, spacing: 6) {
        Text(c.subject).font(.headline)
        Text("\(c.author)  ·  \(Date(timeIntervalSince1970:c.time).formatted())  ·  \(c.id)")
        Text(
          "親  " + c.parents.map { String(s.repo.commits[$0].id.prefix(10)) }.joined(separator: "  ")
        )
        if row.count > 1 { Text("先頭の詳細を表示中  ·  \(row.count) 件をまとめて表示") }
        ForEach(refs, id: \.self) { n in
          let b = s.graph.refs[n]
          Text(
            (row.labels.isEmpty ? "表示上の所属  " : "先端  ") + b.name + "  ·  " + b.status + "  ·  "
              + b.presence
          ).bold()
          if !b.evidence.isEmpty { Text(b.evidence) }
          if !b.path.isEmpty { Text("Worktree  " + b.path) }
          if !b.upstream.isEmpty { Text("追跡  " + b.upstream) }
          if let name = b.backupOf, let target = s.repo.branches.first(where: { $0.name == name }) {
            Text("バックアップ元候補  \(name)  ·  \(s.repo.relation(b.tip,target.tip))")
          }
          ForEach(b.pulls, id: \.number) { pr in Text("#\(pr.number)  \(pr.state) → \(pr.base)") }
        }
      }.frame(maxWidth: .infinity, alignment: .leading).font(.callout).textSelection(.enabled)
        .padding(12)
    }.frame(height: 150)
  }
}

struct WindowDragGestureView: NSViewRepresentable {
  final class DragArea: NSView {
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
  }
  func makeNSView(context: Context) -> NSView { DragArea() }
  func updateNSView(_ view: NSView, context: Context) {}
}
