import Foundation

struct Row {
  let start, end, lane, owner: Int
  let labels: [Int]
  let segmentStart, segmentCount: Int
  var canFold: Bool { segmentCount > 1 }
  var disclosure: Bool { canFold && start == segmentStart }
  var count: Int { end - start + 1 }
}
struct Edge {
  let from, to, source, target, lane: Int
}
struct Graph {
  var order: [Int] = []
  var rows: [Row] = []
  var edges: [[Edge]] = []
  var joins = [Int: [Int]]()
  var refs: [Branch] = []
  var width: Int { edges.count }
  init() {}
  init(_ repo: Repo, _ branches: [Branch], exceptions: Set<String>, expanded: Bool?) {
    refs = branches
    let commits = repo.commits
    var owner = Array(repeating: -1, count: commits.count)
    var tips = [Int: [Int]]()
    // First-parent ownership gives the main line priority across merges.
    for (n, b) in branches.enumerated() {
      tips[b.tip, default: []].append(n)
      var node: Int? = b.tip
      while let i = node, owner[i] == -1 {
        owner[i] = n
        node = commits[i].parents.first
      }
    }
    var children = Array(repeating: 0, count: commits.count)
    for i in commits.indices where owner[i] >= 0 {
      order.append(i)
      for p in commits[i].parents {
        children[p] += 1
        if owner[p] == -1 { owner[p] = owner[i] }
      }
    }
    // Reserve a lane per pending parent. Spans in each lane never overlap.
    var pending = [Int: Int]()
    var free = IndexSet()
    var incoming = [Int: [(Int, Int, Int)]]()
    func allocate() -> Int {
      if let l = free.first {
        free.remove(l)
        return l
      }
      edges.append([])
      return edges.count - 1
    }
    var k = 0
    while k < order.count {
      let first = order[k]
      let n = owner[first]
      var end = k
      if children[first] <= 1 {
        while end + 1 < order.count {
          let next = order[end + 1]
          guard commits[order[end]].parents == [next], children[next] == 1, tips[next] == nil,
            commits[next].parents.count <= 1, owner[next] == n
          else { break }
          end += 1
        }
      }
      let segment = k
      let defaultOpen = expanded ?? (branches[n].current || branches[n].name == repo.base)
      let open = defaultOpen != exceptions.contains(commits[first].id)
      while k <= end {
        let last = open ? k : end
        let id = order[k]
        let r = rows.count
        let lane = pending.removeValue(forKey: id) ?? allocate()
        rows.append(
          Row(
            start: k, end: last, lane: lane, owner: n, labels: tips[id] ?? [],
            segmentStart: segment, segmentCount: end - segment + 1))
        for (from, src, l) in incoming.removeValue(forKey: id) ?? [] {
          edges[l].append(Edge(from: from, to: r, source: src, target: lane, lane: l))
          if l != lane { free.insert(l) }
        }
        free.insert(lane)
        for (idx, p) in commits[order[last]].parents.enumerated() {
          if let shared = pending[p] {
            joins[r, default: []].append(shared)
            continue
          }
          let l: Int
          if idx == 0 {
            l = lane
            free.remove(l)
          } else {
            l = allocate()
          }
          if pending[p] == nil { pending[p] = l }
          incoming[p, default: []].append((r, lane, l))
        }
        k = last + 1
      }
    }
  }
}
