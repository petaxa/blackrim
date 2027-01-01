import Foundation

struct Problem: LocalizedError {
  let errorDescription: String?
  init(_ text: String) { errorDescription = text }
}
struct Git {
  let url: URL
  func run(_ args: [String], input: String = "", github: Bool = false) throws -> String {
    let process = Process()
    let out = Pipe()
    let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try Data(input.utf8).write(to: temp)
    defer { try? FileManager.default.removeItem(at: temp) }
    let file = try FileHandle(forUpdating: temp)
    defer { try? file.close() }
    let err = Pipe()
    process.standardError = err
    process.standardInput = file
    process.standardOutput = out
    process.currentDirectoryURL = url
    var env = ProcessInfo.processInfo.environment
    env["GIT_TERMINAL_PROMPT"] = "0"
    env["GIT_NO_LAZY_FETCH"] = "1"
    env["GH_PROMPT_DISABLED"] = "1"
    env["PATH"] =
      (env["PATH"] ?? "/usr/bin:/bin") + ":/opt/homebrew/bin:/usr/local/bin:" + NSHomeDirectory()
      + "/.local/share/mise/shims"
    process.environment = env
    process.executableURL = URL(fileURLWithPath: github ? "/usr/bin/env" : "/usr/bin/git")
    process.arguments = (github ? ["gh"] : ["--no-pager"]) + args
    let group = DispatchGroup()
    group.enter()
    let errors = NSMutableData()
    DispatchQueue.global().async {
      errors.append(err.fileHandleForReading.readDataToEndOfFile())
      group.leave()
    }
    do { try process.run() } catch {
      err.fileHandleForWriting.closeFile()
      throw error
    }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    group.wait()
    guard process.terminationStatus == 0 else {
      throw Problem(String(decoding: errors as Data, as: UTF8.self))
    }
    return String(decoding: data, as: UTF8.self)
  }

  func githubPulls() throws -> [Pull] {
    let origin = try run(["remote", "get-url", "origin"]).trimmingCharacters(
      in: .whitespacesAndNewlines)
    guard
      let m = origin.firstMatch(
        of:
          #/^(?:https://github\.com/|git@github\.com:|ssh://git@github\.com/)([\w.-]+/[\w.-]+?)(?:\.git)?/?$/#
      )
    else { throw Problem("GitHub.com の origin を確認できません") }
    let data = try run(
      [
        "api", "--hostname", "github.com", "repos/\(m.1)/pulls?state=all&per_page=100",
        "--paginate", "--jq",
        #".[] | select(.head.repo.id == .base.repo.id) | {number,head:.head.ref,sha:.head.sha,base:.base.ref,merge:.merge_commit_sha,state:(if .merged_at then "Merged" elif .state=="open" then "Open" else "Closed" end)}"#,
      ], github: true)
    return try data.split(separator: "\n").map {
      try JSONDecoder().decode(Pull.self, from: Data($0.utf8))
    }
  }
  func load(network: Bool = false) throws -> Repo {
    var repo = Repo()
    repo.shallow = try run(["rev-parse", "--is-shallow-repository"]).hasPrefix("true")
    let refs = try run([
      "for-each-ref",
      "--format=%(refname)%00%(objectname)%00%(HEAD)%00%(worktreepath)%00%(upstream:remotename)%00%(upstream:remoteref)%00%(symref)%00%(upstream)",
      "refs/heads", "refs/remotes",
    ])
    let fields = refs.split(separator: "\n").map { $0.components(separatedBy: "\0") }.filter {
      $0.count == 8 && $0[6].isEmpty
    }
    if fields.isEmpty { return repo }
    let log = try run(
      [
        "log", "--topo-order", "--no-show-signature", "--format=%H%x00%P%x00%ct%x00%T%x00%an%x00%s",
        "--stdin",
      ], input: fields.map { $0[1] + "\n" }.joined())
    let lines = log.split(separator: "\n")
    var ids = [String: Int]()
    for (i, l) in lines.enumerated() { ids[String(l.prefix(while: { $0 != "\0" }))] = i }
    for l in lines {
      let f = l.split(separator: "\0", maxSplits: 5, omittingEmptySubsequences: false)
      guard f.count == 6 else { throw Problem("履歴を読み取れません") }
      let parents = f[1].split(separator: " ").compactMap { ids[String($0)] }
      guard parents.allSatisfy({ $0 > repo.commits.count }) else { throw Problem("履歴の順序を確認できません") }
      repo.commits.append(
        Commit(
          id: String(f[0]), parents: parents, subject: String(f[5]), author: String(f[4]),
          time: Double(f[2]) ?? 0, tree: String(f[3])))
    }
    var pulls: [Pull] = []
    var live: Set<String>?
    if network {
      do {
        let result = try run(["ls-remote", "--heads", "origin"])
        live = Set(
          result.split(separator: "\n").compactMap {
            $0.split(separator: "\t").last.map(String.init)
          })
        repo.checked = "origin 確認済み"
      } catch { repo.checked = "origin 確認失敗" }
      do {
        pulls = try githubPulls()
        repo.checked += " · PR \(pulls.count) 件取得"
      } catch { repo.checked += " · PR 取得失敗 " + String(error.localizedDescription.prefix(120)) }
    }
    let cached = Set(fields.map { $0[0] })
    for f in fields {
      guard let tip = ids[f[1]] else { throw Problem("参照が変わりました。再読み込みしてください") }
      let remote = f[0].hasPrefix("refs/remotes/")
      let short = String(f[0].dropFirst(remote ? 13 : 11))
      let name = !remote && cached.contains("refs/remotes/" + short) ? f[0] : short
      var b = Branch(
        name: name, tip: tip, remote: remote, current: f[2] == "*", path: f[3], upstream: f[7])
      if remote && name.hasPrefix("origin/") { b.tracking = "refs/heads/" + name.dropFirst(7) }
      if !remote && f[4] == "origin" { b.tracking = f[5] }
      if let live, !b.tracking.isEmpty {
        b.presence = live.contains(b.tracking) ? "存在" : "見つからない"
      } else if !remote && !f[7].isEmpty && !cached.contains(f[7]) {
        b.presence = "追跡参照なし"
      }
      repo.branches.append(b)
    }
    repo.base =
      ["main", "origin/main"].first(where: { name in
        repo.branches.contains(where: { $0.name == name && $0.remote == (name == "origin/main") })
      }) ?? ""
    let base = repo.base
    repo.branches.sort { ($0.name == base ? 0 : 1, $0.name) < ($1.name == base ? 0 : 1, $1.name) }
    repo.annotate(ids, pulls: pulls)
    return repo
  }
}
