import SwiftUI

struct FilterPanel: View {
  @ObservedObject var store: Store
  @State private var choosing = false
  @State private var query = ""
  @FocusState private var focused: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      if choosing {
        branchSearch
      } else {
        HStack {
          Text("フィルター").font(.headline)
          Spacer()
          Button("リセット") { store.filter = store.filter.resettingConditions(in: store.repo) }
            .buttonStyle(.link).font(.callout).disabled(
              store.filter == store.filter.resettingConditions(in: store.repo))
        }
        Divider()
        options("範囲", \.scope, ["ローカル", "リモート", "すべて"])
        options(
          store.repo.base.isEmpty ? "main なし" : store.repo.base + " へ", \.status,
          ["取り込み済み", "Squash候補", "未マージ候補", "未確認"])
        options("Worktree", \.work, ["あり", "なし"])
        options("PR", \.pr, ["Open", "Merged", "Closed", "不明"])
        options("リモート", \.presence, ["存在", "見つからない", "追跡参照なし", "不明"])
        Divider()
        HStack {
          Button {
            query = ""
            choosing = true
          } label: {
            HStack {
              Image(systemName: "point.3.connected.trianglepath.dotted").frame(width: 16)
              Text("先端を含む")
              Spacer()
              Text(store.filter.ancestor.isEmpty ? "ブランチを選択" : store.filter.ancestor)
                .lineLimit(1).truncationMode(.middle)
                .foregroundStyle(
                  store.filter.ancestor.isEmpty ? Color.secondary : Color.accentColor)
              Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
            }.contentShape(Rectangle())
          }.buttonStyle(.plain)
          if !store.filter.ancestor.isEmpty {
            Button {
              store.filter.ancestor = ""
            } label: {
              Image(systemName: "xmark.circle.fill")
            }
            .buttonStyle(.plain).accessibilityLabel("先端の条件を解除")
          }
        }.frame(height: 24)
        Toggle(isOn: $store.filter.backups) {
          HStack {
            Image(systemName: "clock.arrow.circlepath").frame(width: 16)
            Text("バックアップ候補のみ")
          }.frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch).controlSize(.small)
      }
    }.font(.system(size: 13)).padding(18).frame(width: 480)
  }

  private func options(_ title: String, _ key: WritableKeyPath<Filter, String>, _ choices: [String])
    -> some View
  {
    HStack(spacing: 3) {
      Text(title).foregroundStyle(.secondary).frame(width: 92, alignment: .leading)
      ForEach(choices, id: \.self) { value in
        let selected = store.filter[keyPath: key] == value
        Option(title: value, selected: selected) {
          store.filter[keyPath: key] = selected ? "すべて" : value
        }.accessibilityLabel(title + " " + value)
      }
    }
  }

  private var matches: [Branch] {
    store.repo.branches.filter { query.isEmpty || $0.name.localizedCaseInsensitiveContains(query) }
  }
  private func select(_ value: String) {
    store.filter.ancestor = value
    choosing = false
  }
  @ViewBuilder private var branchSearch: some View {
    Button {
      choosing = false
    } label: {
      Label("先端を含む", systemImage: "chevron.left").font(.headline)
    }
    .buttonStyle(.plain)
    HStack {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      TextField("ブランチを検索", text: $query).textFieldStyle(.plain).focused($focused)
        .onSubmit { if let first = matches.first { select(first.name) } }
        .onAppear { focused = true }
    }.padding(8).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
    let results = matches
    List(results) { branch in
      Button {
        select(branch.name)
      } label: {
        HStack {
          Text(branch.name).lineLimit(1).truncationMode(.middle)
          Spacer()
          if branch.name == store.filter.ancestor {
            Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
          }
        }.contentShape(Rectangle())
      }.buttonStyle(.plain).help(branch.name)
    }.listStyle(.plain).scrollContentBackground(.hidden).frame(height: 242)
      .overlay { if results.isEmpty { Text("一致するブランチがありません").foregroundStyle(.secondary) } }
  }
}

private struct Option: View {
  let title: String
  let selected: Bool
  let action: () -> Void
  @State private var hovering = false
  var body: some View {
    Button(action: action) {
      Text(title).font(.system(size: 12, weight: selected ? .semibold : .regular))
        .fixedSize().padding(.horizontal, 9).frame(height: 26)
        .foregroundStyle(selected ? Color.white : Color.primary)
        .background(
          selected ? Color.accentColor : Color.primary.opacity(hovering ? 0.10 : 0.045),
          in: RoundedRectangle(cornerRadius: 7)
        )
        .contentShape(Rectangle())
    }.buttonStyle(.plain).onHover { hovering = $0 }
      .accessibilityAddTraits(selected ? .isSelected : [])
      .help(selected ? "選択を解除" : title)
  }
}
