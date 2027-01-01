import SwiftUI

final class HistoryScroll: NSScrollView {
  override func layout() {
    super.layout()
    guard let history = documentView as? History else { return }
    let width = max(history.minimumWidth, contentSize.width)
    if history.frame.width != width {
      history.setFrameSize(NSSize(width: width, height: history.frame.height))
      history.needsDisplay = true
    }
  }
}
struct CanvasView: NSViewRepresentable {
  let graph: Graph
  let repo: Repo
  let revision: Int
  let selected: Int?
  let anchor: Int?
  let destination: Int?
  let action: (Int, Bool) -> Void
  func makeNSView(context: Context) -> NSScrollView {
    let scroll = HistoryScroll()
    scroll.backgroundColor = History.background
    scroll.hasHorizontalScroller = true
    scroll.hasVerticalScroller = true
    let view = History()
    scroll.autohidesScrollers = true
    scroll.documentView = view
    return scroll
  }
  func updateNSView(_ scroll: NSScrollView, context: Context) {
    let view = scroll.documentView as! History
    view.action = action
    if view.revision != revision {
      let offset = anchor.map { CGFloat($0) * view.h - scroll.contentView.bounds.minY }
      scroll.needsLayout = true
      view.graph = graph
      view.repo = repo
      view.revision = revision
      view.setFrameSize(
        NSSize(
          width: scroll.contentSize.width, height: CGFloat(graph.rows.count) * view.h + 2 * view.pad
        ))
      let y = (offset != nil && destination != nil) ? CGFloat(destination!) * view.h - offset! : 0
      view.scroll(NSPoint(x: 0, y: max(0, y)))
    }
    view.selected = selected
    view.needsDisplay = true
  }
}
final class History: NSView {
  override var isFlipped: Bool { true }
  static let background = NSColor(srgbRed: 0.039, green: 0.043, blue: 0.053, alpha: 1)
  let h: CGFloat = 38, pad: CGFloat = 24
  let dateFormatter: DateFormatter = {
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd"
    return formatter
  }()
  var inset: CGFloat { max(24, min(104, (bounds.width - 640) * 0.13)) }
  var graph = Graph(), repo = Repo()
  var revision = -1
  var selected: Int?
  var action: ((Int, Bool) -> Void)?
  var pitch: CGFloat { max(7, min(34, 260 / CGFloat(max(1, graph.width)))) }
  var left: CGFloat { inset + CGFloat(graph.width - 1) * pitch + 23 }
  var minimumWidth: CGFloat { 610 + CGFloat(graph.width - 1) * pitch }
  override func setFrameSize(_ size: NSSize) {
    super.setFrameSize(NSSize(width: max(minimumWidth, size.width), height: size.height))
  }
  override func mouseDown(with event: NSEvent) {
    let pt = convert(event.locationInWindow, from: nil)
    guard pt.y >= pad else { return }
    let i = Int((pt.y - pad) / h)
    if graph.rows.indices.contains(i) {
      let disclosure = graph.rows[i].disclosure && (left - 6...left + 19).contains(pt.x)
      if !disclosure || event.clickCount == 1 {
        action?(i, disclosure || event.clickCount == 2)
      }
    }
  }
  let palette: [NSColor] = [
    NSColor(white: 0.79, alpha: 1),
    NSColor(srgbRed: 0.65, green: 0.80, blue: 0.94, alpha: 1),
    NSColor(srgbRed: 0.57, green: 0.82, blue: 0.78, alpha: 1),
    NSColor(srgbRed: 0.77, green: 0.72, blue: 0.94, alpha: 1),
  ]
  func color(_ l: Int) -> NSColor { l == 0 ? palette[0] : palette[1 + (l - 1) % 3] }
  func x(_ lane: Int) -> CGFloat { inset + CGFloat(lane) * pitch }
  func y(_ r: Int) -> CGFloat { pad + (CGFloat(r) + 0.5) * h }
  func label(
    _ s: String, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ c: NSColor = .labelColor,
    _ font: NSFont = .systemFont(ofSize: 15)
  ) {
    let style = NSMutableParagraphStyle()
    style.lineBreakMode = .byTruncatingTail
    (s as NSString).draw(
      in: NSRect(
        x: x, y: y - ceil(font.ascender - font.descender) / 2, width: max(1, w), height: 22),
      withAttributes: [.font: font, .foregroundColor: c, .paragraphStyle: style])
  }
  func line(_ a: CGFloat, _ b: CGFloat, _ c: CGFloat, _ d: CGFloat, _ hue: NSColor) {
    let p = NSBezierPath()
    p.move(to: NSPoint(x: a, y: b))
    let bend = min(11, (d - b) / 2)
    p.curve(
      to: NSPoint(x: c, y: d), controlPoint1: NSPoint(x: a, y: b + bend),
      controlPoint2: NSPoint(x: c, y: d - bend))
    hue.withAlphaComponent(0.8).setStroke()
    p.lineWidth = 1.5
    p.stroke()
  }
  override func draw(_ rect: NSRect) {
    Self.background.setFill()
    rect.fill()
    let lo = max(0, Int((rect.minY - pad) / h) - 1)
    let hi = min(graph.rows.count, Int((rect.maxY - pad) / h) + 2)
    guard hi > lo else { return }
    if let i = selected, (lo..<hi).contains(i) {
      palette[1].withAlphaComponent(0.13).setFill()
      NSRect(x: 0, y: y(i) - h / 2, width: bounds.width, height: h).fill()
    }
    for spans in graph.edges {
      var a = 0
      var b = spans.count
      while a < b {
        let mid = (a + b) / 2
        if spans[mid].to < lo { a = mid + 1 } else { b = mid }
      }
      for e in spans.dropFirst(a) {
        if e.from >= hi { break }
        let lane = x(e.lane)
        let c = color(e.lane)
        let start = y(e.from)
        let end = y(e.to)
        if e.source != e.lane { line(x(e.source), start, lane, start + h * 0.48, c) }
        line(
          lane, max(start + (e.source == e.lane ? 0 : h * 0.48), rect.minY - 32), lane,
          min(end, rect.maxY + 32), c)
      }
    }
    for i in lo..<hi {
      let r = graph.rows[i]
      let cy = y(i)
      let cx = x(r.lane)
      let hue = color(r.lane)
      let commit = repo.commits[graph.order[r.start]]
      for l in graph.joins[i] ?? [] {
        line(cx, cy, x(l), cy + h * 0.46, color(l))
        color(l).setFill()
        NSBezierPath(ovalIn: NSRect(x: x(l) - 2.5, y: cy + h * 0.46 - 2.5, width: 5, height: 5))
          .fill()
      }
      let diameter: CGFloat = r.labels.isEmpty ? 8 : 10
      let dot = NSBezierPath(
        roundedRect: NSRect(
          x: cx - diameter / 2, y: cy - diameter / 2, width: diameter, height: diameter),
        xRadius: 5,
        yRadius: 5)
      Self.background.setStroke()
      dot.lineWidth = 2
      dot.stroke()
      hue.setFill()
      dot.fill()
      if commit.parents.count > 1 {
        Self.background.setFill()
        NSBezierPath(ovalIn: NSRect(x: cx - 2, y: cy - 2, width: 4, height: 4)).fill()
      }
      let muted = NSColor(white: 0.72, alpha: 1)
      if r.disclosure {
        label(r.count > 1 ? "▶" : "▼", left, cy, 16, muted, .systemFont(ofSize: 11))
      }
      let right = bounds.width - inset
      let hash = right - 208
      var pos = left + 21
      let head = graph.rows[i - (r.start - r.segmentStart)]
      if let n = head.labels.first {
        let ref = graph.refs[n]
        let title =
          (ref.current ? "● " : "") + ref.name
          + (head.labels.count > 1 ? "  +\(head.labels.count - 1)" : "")
        let font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        let width = min(
          230, (hash - pos) * 0.42,
          ceil((title as NSString).size(withAttributes: [.font: font]).width) + 2)
        if r.start == r.segmentStart {
          label(title, pos, cy, width, ref.name == repo.base ? .labelColor : palette[1], font)
        }
        pos += width + 16
      }
      if r.canFold {
        let summary = "(\(r.segmentCount) コミット)"
        let font = NSFont.systemFont(ofSize: 13)
        let width = ceil((summary as NSString).size(withAttributes: [.font: font]).width) + 3
        if r.disclosure { label(summary, pos, cy, width, muted, font) }
        pos += width + 16
      }
      label(commit.subject, pos, cy, hash - pos - 18, r.count > 1 ? muted : .labelColor)
      label(
        String(commit.id.prefix(8)), hash, cy, 90, muted,
        .monospacedSystemFont(ofSize: 14, weight: .regular))
      label(
        dateFormatter.string(from: Date(timeIntervalSince1970: commit.time)),
        right - 88, cy, 96, muted, .monospacedDigitSystemFont(ofSize: 14, weight: .regular))
    }
  }
}
