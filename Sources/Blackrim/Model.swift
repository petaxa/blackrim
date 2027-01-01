import Foundation

struct Commit {
  let id: String
  let parents: [Int]
  let subject: String
  let author: String
  let time: Double
  var tree = ""
}
struct Pull: Decodable {
  let number: Int
  let state, head, sha, base: String
  let merge: String?
}
struct Branch: Identifiable {
  let name: String
  let tip: Int
  var remote = false
  var current = false
  var path = ""
  var upstream = ""
  var tracking = ""
  var presence = "不明"
  var status = "未確認"
  var pulls: [Pull] = []
  var backupOf: String?
  var evidence = ""
  var id: String { name }
  var pr: String { pulls.first?.state ?? "不明" }
}
struct Repo {
  var commits: [Commit] = []
  var branches: [Branch] = []
  var base = ""
  var shallow = false
  var checked = ""
  func reachable(_ roots: [Int]) -> [Bool] {
    var seen = Array(repeating: false, count: commits.count)
    var stack = roots
    while let i = stack.popLast() {
      if seen[i] { continue }
      seen[i] = true
      stack += commits[i].parents
    }
    return seen
  }
  func relation(_ a: Int, _ b: Int) -> String {
    if a == b { return "同じ先端" }
    if a < b && reachable([a])[b] { return "比較先の先端を含む" }
    if b < a && reachable([b])[a] { return "比較先に含まれる" }
    return shallow ? "不明（浅い履歴）" : "互いの先端を含まない"
  }
  mutating func annotate(_ ids: [String: Int], pulls: [Pull]) {
    let main = branches.first { $0.name == base }
    let inBase = reachable(main.map { [$0.tip] } ?? [])
    // Record exact before/after snapshots for single-parent changes on main.
    // Cache each off-main linear chain's attachment point in one pass.
    var snapshots = [Int: Int]()
    var attachment = Array(repeating: -1, count: commits.count)
    if !shallow {
      var current = main?.tip
      while let i = current, let p = commits[i].parents.first {
        if commits[i].parents.count == 1 && commits[i].tree != commits[p].tree { snapshots[p] = i }
        current = p
      }
      for i in commits.indices.reversed() {
        if inBase[i] {
          attachment[i] = i
        } else if commits[i].parents.count == 1 {
          attachment[i] = attachment[commits[i].parents[0]]
        }
      }
    }
    let byHead = Dictionary(grouping: pulls, by: { $0.head })
    let names = Set(branches.map(\.name))
    for i in branches.indices {
      var b = branches[i]
      b.status = "未確認"
      b.evidence = ""
      b.backupOf = nil
      b.pulls = []
      let short = b.remote ? String(b.name.dropFirst("origin/".count)) : b.name
      if !b.remote || b.name.hasPrefix("origin/") {
        b.pulls = (byHead[short] ?? []).filter { $0.sha == commits[b.tip].id }.sorted {
          $0.number > $1.number
        }
      }
      if inBase[b.tip] {
        b.status = "取り込み済み"
      } else if main != nil && !shallow {
        b.status = "未マージ候補"
        if b.pulls.contains(where: { p in
          guard p.state == "Merged", p.base == "main", let hash = p.merge, let j = ids[hash],
            inBase[j]
          else { return false }
          return commits[j].parents.count == 1
        }) {
          b.status = "Squash候補"
          b.evidence = "同一先端の統合済み PR と親が一つの統合コミット"
        } else if let j = snapshots[attachment[b.tip]], !commits[j].tree.isEmpty,
          commits[j].tree == commits[b.tip].tree, commits[b.tip].parents.first != attachment[b.tip]
        {
          b.status = "Squash候補"
          b.evidence = "共通の起点から複数コミットで到達したツリーが基準の単一コミット " + commits[j].id.prefix(10) + " と一致"
        } else if b.pulls.contains(where: { $0.state == "Merged" && $0.base == "main" }) {
          b.status = "未確認"
        }
      }
      let prefix = b.remote ? String(b.name.prefix(while: { $0 != "/" })) + "/" : ""
      let local = String(b.name.dropFirst(prefix.count))
      for marker in [
        "backup/", "backup-", "bak/", "backup_", "-backup", ".bak", "_backup", "/backup",
      ] {
        guard let range = local.range(of: marker) else { continue }
        var source =
          range.lowerBound == local.startIndex
          ? String(local[range.upperBound...]) : String(local[..<range.lowerBound])
        while !source.isEmpty {
          if names.contains(prefix + source) && prefix + source != b.name {
            b.backupOf = prefix + source
            break
          }
          guard let pos = source.lastIndex(where: { "-_.".contains($0) }) else { break }
          source = String(source[..<pos])
        }
        if b.backupOf != nil { break }
      }
      branches[i] = b
    }
  }
}
struct Filter: Equatable {
  var query = "", mode = "部分一致", scope = "ローカル", status = "すべて", work = "すべて", pr = "すべて",
    presence = "すべて", ancestor = ""
  var focus = Set<String>()
  var backups = false
  mutating func include(_ branches: [Branch]) {
    for branch in branches {
      focus.insert(branch.name)
      if scope != "すべて" && branch.remote != (scope == "リモート") { scope = "すべて" }
    }
  }
  func defaultScope(in repo: Repo) -> String {
    if !repo.branches.contains(where: { !$0.remote }) { return "すべて" }
    if !focus.isEmpty && repo.branches.contains(where: { $0.remote && focus.contains($0.name) }) {
      return "すべて"
    }
    return "ローカル"
  }
  func resettingConditions(in repo: Repo) -> Filter {
    Filter(query: query, mode: mode, scope: defaultScope(in: repo), focus: focus)
  }
  func select(_ repo: Repo) throws -> [Branch] {
    let regex =
      mode == "正規表現" && !query.isEmpty
      ? try NSRegularExpression(pattern: query, options: .caseInsensitive) : nil
    var derived: [Bool] = []
    if let root = repo.branches.first(where: { $0.name == ancestor }) {
      derived = Array(repeating: false, count: repo.commits.count)
      derived[root.tip] = true
      for i in (0..<root.tip).reversed()
      where repo.commits[i].parents.contains(where: { derived[$0] }) { derived[i] = true }
    }
    return repo.branches.filter { b in
      guard focus.isEmpty || focus.contains(b.name),
        scope == "すべて" || b.remote == (scope == "リモート"),
        !backups || b.backupOf != nil,
        status == "すべて" || b.status == status,
        work == "すべて" || b.path.isEmpty == (work == "なし"),
        pr == "すべて" || b.pulls.contains(where: { $0.state == pr })
          || (pr == "不明" && b.pulls.isEmpty),
        presence == "すべて" || b.presence == presence,
        ancestor.isEmpty || (!derived.isEmpty && derived[b.tip])
      else { return false }
      if query.isEmpty { return true }
      if let regex {
        return regex.firstMatch(in: b.name, range: NSRange(b.name.startIndex..., in: b.name)) != nil
      }
      if mode == "glob" { return fnmatch(query.lowercased(), b.name.lowercased(), 0) == 0 }
      return b.name.localizedCaseInsensitiveContains(query)
    }
  }
}
