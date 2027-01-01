import Foundation
import Testing

@testable import Blackrim

func commit(_ i: Int, _ parents: [Int]) -> Commit {
  Commit(id: "c\(i)", parents: parents, subject: "test", author: "Tester", time: 0)
}

@Test func topology() throws {
  let repo = Repo(
    commits: [
      commit(0, [1, 3]), commit(1, [2]), commit(2, [5]), commit(3, [4]), commit(4, [5]),
      commit(5, [6]), commit(6, []),
    ],
    branches: [Branch(name: "main", tip: 0), Branch(name: "work", tip: 3)])
  let g = Graph(repo, repo.branches, exceptions: [], expanded: false)
  #expect(g.rows.map(\.count) == [1, 2, 2, 1, 1])
  #expect(g.rows.map { g.order[$0.start] } == [0, 1, 3, 5, 6])
  #expect(g.width == 2)
  let open = Graph(repo, repo.branches, exceptions: ["c3"], expanded: false)
  #expect(open.rows.map(\.count) == [1, 2, 1, 1, 1, 1])
  let filtered = Graph(repo, [repo.branches[1]], exceptions: [], expanded: false)
  #expect(filtered.order == [3, 4, 5, 6])
  #expect(filtered.width == 1)
  #expect(filtered.rows.count == 1)
  let merged = Graph(repo, [repo.branches[0]], exceptions: [], expanded: true)
  #expect(merged.order.count == 7)
  #expect(merged.rows.flatMap(\.labels) == [0])
}
@Test func fanout() {
  let n = 2000
  let repo = Repo(
    commits: (0..<n).map { commit($0, [n]) } + [commit(n, [])],
    branches: (0..<n).map { Branch(name: "work/\($0)", tip: $0) })
  let g = Graph(repo, repo.branches, exceptions: [], expanded: false)
  #expect(g.width == 2)
  #expect(g.joins.count == n - 1)
  #expect(g.rows.count == n + 1)
}
@Test func states() throws {
  var repo = Repo(
    commits: [commit(0, [2]), commit(1, [2]), commit(2, [])],
    branches: [
      Branch(name: "main", tip: 0), Branch(name: "work", tip: 1, path: "/work", presence: "存在"),
      Branch(name: "backup/work-2026", tip: 2),
    ], base: "main")
  repo.annotate(
    ["c0": 0],
    pulls: [Pull(number: 1, state: "Merged", head: "work", sha: "c1", base: "main", merge: "c0")])
  #expect(repo.branches.map(\.status) == ["取り込み済み", "Squash候補", "取り込み済み"])
  #expect(repo.branches[2].backupOf == "work")
  var f = Filter(
    query: "w*", mode: "glob", work: "あり", pr: "Merged", presence: "存在",
    ancestor: "backup/work-2026")
  #expect(try f.select(repo).map(\.name) == ["work"])
  f.mode = "正規表現"
  f.query = "^WORK$"
  #expect(try f.select(repo).count == 1)
  f.ancestor = "main"
  #expect(try f.select(repo).isEmpty)
  repo.shallow = true
  repo.annotate([:], pulls: [])
  #expect(repo.branches[1].status == "未確認")
}
@Test func gitIntegration() throws {
  let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: tmp) }
  let git = Git(url: tmp)
  for args in [
    ["init", "-b", "main"], ["commit", "--allow-empty", "-m", "初期"], ["switch", "-c", "work"],
    ["commit", "--allow-empty", "-m", "実装"], ["switch", "main"],
    ["merge", "--no-ff", "work", "-m", "統合"], ["worktree", "add", "other", "work"],
    ["update-ref", "refs/remotes/origin/work", "work"],
  ] {
    _ = try git.run(
      ["-c", "user.name=Tester", "-c", "user.email=test@example.org", "-c", "commit.gpgSign=false"]
        + args)
  }
  let repo = try git.load()
  #expect(repo.commits.count == 3)
  #expect(repo.commits[0].parents.count == 2)
  #expect(repo.commits[1].subject == "実装")
  #expect(repo.branches.map(\.name) == ["main", "origin/work", "work"])
  #expect(repo.branches.last?.path.hasSuffix("/other") == true)
  #expect(repo.branches.last?.status == "取り込み済み")
}

@Test func squashIntegration() throws {
  let tmp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
  defer { try? FileManager.default.removeItem(at: tmp) }
  let git = Git(url: tmp)
  func run(_ args: String...) throws {
    _ = try git.run(
      ["-c", "user.name=Tester", "-c", "user.email=test@example.org", "-c", "commit.gpgSign=false"]
        + args)
  }
  try run("init", "-b", "main")
  try run("commit", "--allow-empty", "-m", "base")
  try run("switch", "-c", "feature")
  for text in ["one", "two"] {
    try Data(text.utf8).write(to: tmp.appendingPathComponent("example"))
    try run("add", "example")
    try run("commit", "-m", text)
  }
  try run("switch", "main")
  try run("merge", "--squash", "feature")
  try run("commit", "-m", "combined")
  let repo = try git.load()
  #expect(repo.branches.last?.status == "Squash候補")
  #expect(repo.branches.last?.evidence.contains("ツリー") == true)
}

@Test func independentSegments() {
  let repo = Repo(
    commits: [commit(0, [1]), commit(1, [2]), commit(2, [3]), commit(3, [])],
    branches: [Branch(name: "main", tip: 0), Branch(name: "tagged", tip: 2)], base: "main")
  let initial = Graph(repo, repo.branches, exceptions: [], expanded: nil)
  #expect(initial.rows.map(\.disclosure) == [true, false, true, false])
  let changed = Graph(repo, repo.branches, exceptions: ["c0"], expanded: nil)
  #expect(changed.rows.map(\.count) == [2, 1, 1])
  #expect(changed.rows.map(\.segmentStart) == [0, 2, 2])
}

@Test func branchSelectionAndConditions() throws {
  let repo = Repo(branches: [
    Branch(name: "main", tip: 0), Branch(name: "origin/main", tip: 0, remote: true),
  ])
  var filter = Filter(query: "*main", mode: "glob", work: "あり")
  filter.include(repo.branches)
  #expect(filter.scope == "すべて")
  #expect(try filter.select(repo).isEmpty)
  filter = filter.resettingConditions(in: repo)
  #expect(filter.query == "*main" && filter.mode == "glob")
  #expect(filter.focus == ["main", "origin/main"])
  #expect(try filter.select(repo).count == 2)
  filter.focus.remove("main")
  #expect(try filter.select(repo).map(\.name) == ["origin/main"])
  filter.focus.removeAll()
  #expect(try filter.select(repo).count == 2)
  #expect(try filter.resettingConditions(in: repo).select(repo).map(\.name) == ["main"])
}
