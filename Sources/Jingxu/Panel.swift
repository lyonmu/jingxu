import SwiftUI

enum PanelPage: String, CaseIterable {
  case general = "通用"
  case displays = "显示器"
  case storage = "存储"
  case about = "关于"
}
struct Panel: View {
  @ObservedObject var model: AppModel
  @State private var page: PanelPage?
  @State private var detail = false
  @State private var opener = "settings"
  @FocusState private var focus: String?

  private var panelHeight: CGFloat {
    min(
      model.current == nil && page == nil ? 504 : 560,
      (NSScreen.main?.visibleFrame.height ?? 700) - 48)
  }
  private var summary: String {
    let online = model.activePrefs.ready.filter { $0 != .local }.count
    let local = model.activePrefs.ready.contains(.local)
    if online == 0 { return local ? "仅本地" : "暂无可用图源" }
    return "在线 \(online) 个" + (local ? " + 本地" : "")
  }
  private func back() {
    detail = false
    page = nil
    DispatchQueue.main.async { focus = opener }
  }
  private func open(_ page: PanelPage, from: String) {
    opener = from
    self.page = page
  }
  var body: some View {
    VStack(spacing: 12) {
      if let section = page {
        HStack {
          Button("‹ 返回", action: back).keyboardShortcut(.cancelAction)
          Spacer()
          Text("设置").font(.headline)
          Spacer()
          Color.clear.frame(width: 58, height: 1)
        }
        HStack(spacing: 4) {
          ForEach(PanelPage.allCases, id: \.self) { item in
            Button {
              page = item
            } label: {
              Text(item.rawValue).frame(maxWidth: .infinity)
            }
            .buttonStyle(ActionStyle(primary: item == section)).accessibilityAddTraits(
              item == section ? .isSelected : [])
          }
        }
        ScrollView(showsIndicators: false) {
          PreferencesView(model: model, page: section).padding(.vertical, 4)
        }.id(
          section)
      } else if detail, let photo = model.photo {
        HStack {
          Button("‹ 返回", action: back).keyboardShortcut(.cancelAction)
          Spacer()
          Text("来源与许可").font(.headline)
        }
        ScrollView {
          Artwork(data: model.preview).frame(height: 176)
          PhotoDetail(photo: photo)
        }
      } else {
        if panelHeight < (model.current == nil ? 430 : 510) {
          ScrollView(showsIndicators: false) { home }
        } else {
          home
        }
      }
    }.buttonStyle(ActionStyle()).padding(16)
      .frame(width: 344, height: panelHeight)
  }
  private var home: some View {
    VStack(spacing: 8) {
      HStack {
        Text("景序").font(.system(size: 17, weight: .semibold))
        Spacer()
        if model.busy { ProgressView().controlSize(.small) }
        Button(model.prefs.target.label + " ›") { open(.displays, from: "target") }.buttonStyle(
          .plain
        ).focused(
          $focus, equals: "target"
        ).lineLimit(1)
        Button {
          open(.general, from: "settings")
        } label: {
          Label("设置", systemImage: "gearshape")
        }.focused($focus, equals: "settings")
      }
      Artwork(data: model.preview, display: model.displayed)
        .frame(minHeight: 48, maxHeight: 176).layoutPriority(-1)
        .accessibilityLabel(model.photo?.title ?? "景序风景插画")
      if let current = model.current, current.byDisplay != nil, current.appliedPhotos.count > 1 {
        Picker(
          "当前壁纸",
          selection: Binding(get: { model.displayed?.id ?? "" }, set: { model.displayID = $0 })
        ) {
          ForEach(current.displays.filter { current.results[$0.id]?.accepted == true }) { screen in
            let number = (current.displays.firstIndex(of: screen) ?? 0) + 1
            Text("\(number) · " + screen.name).tag(screen.id)
          }
        }
      }
      if let photo = model.photo {
        HStack {
          Text(photo.title).fontWeight(.semibold).lineLimit(1).help(photo.title)
          Spacer()
          Button("来源与许可 ›") {
            opener = "detail"
            detail = true
          }.buttonStyle(.plain).focused($focus, equals: "detail").foregroundStyle(Palette.accent)
        }
        HStack {
          Text(photo.artist).lineLimit(1)
          Spacer()
          Text(photo.source == .local ? "本地 JPEG" : "Commons · " + photo.license)
        }.font(.caption).foregroundStyle(Palette.muted)
      }
      if model.current == nil {
        Text(sourceHint(model.activePrefs)).font(.caption).foregroundStyle(Palette.muted)
          .fixedSize(horizontal: false, vertical: true)
        Button {
          model.rotate()
        } label: {
          Text(model.busy ? "正在随机选图…" : model.scheduler.frequency == .manual ? "随机换一张" : "开始随机更换")
            .frame(maxWidth: .infinity)
        }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut("n", modifiers: []).disabled(
          unavailable)
      } else {
        HStack {
          Button("上一张") { model.move(-1) }.disabled(unavailable || (model.position ?? 0) < 1)
          Button("下一张") { model.move(1) }.buttonStyle(ActionStyle(primary: true)).disabled(
            unavailable)
          Spacer()
          if let photo = model.photo {
            Button(model.favorites.contains { $0.photo.id == photo.id } ? "已收藏" : "收藏") {
              model.toggleFavorite(photo)
            }
            Button("保存") { model.savePhoto(photo) }.help("保存原图")
          }
        }
        HStack {
          if let current = model.current {
            Text("上次换图 " + current.date.formatted(date: .omitted, time: .shortened)).font(.caption)
              .foregroundStyle(Palette.muted)
          }
          Spacer()
          Button("立即换一张  N") { model.rotate() }.buttonStyle(.plain).foregroundStyle(Palette.accent)
            .keyboardShortcut("n", modifiers: []).disabled(unavailable)
        }
      }
      Divider()
      HStack {
        Text("可用图源")
        Spacer()
        Button(summary + " ›") { open(.general, from: "sources") }.focused(
          $focus, equals: "sources")
      }
      HStack {
        Text("主题")
        Spacer()
        Button(
          (model.prefs.keyword.isEmpty
            ? model.prefs.topics.map(\.rawValue).joined(separator: "、") : model.prefs.keyword)
            + " ›"
        ) {
          Windows.shared.show("壁纸主题", size: NSSize(width: 520, height: 440)) {
            TopicsView(model: model)
          }
        }.lineLimit(1).disabled(
          !model.prefs.sources.contains(.commons) && !model.prefs.sources.contains(.openverse))
      }
      ScheduleView(model: model)
      let budget = model.prefs.budgetGiB * 1024 * 1024 * 1024
      let used = model.assets.reduce(0) { $0 + $1.size }
      if used >= budget * 4 / 5 {
        Text("原图预算剩余 " + sizeText(max(0, budget - used)) + "，可在存储设置中整理。").font(.caption)
          .foregroundStyle(Palette.accent)
      }
      if !model.message.isEmpty {
        HStack {
          Text(model.message).font(.caption).foregroundStyle(Palette.muted)
            .lineLimit(2).help(model.message).frame(maxWidth: .infinity, alignment: .leading)
          if model.canRetry { Button("重试失败屏幕") { model.retryFailed() }.disabled(unavailable) }
        }
      }
      Spacer(minLength: 0).layoutPriority(-2)
      Divider()
      HStack {
        Button("历史") { model.gallery(.history) }
        Button("我的收藏") { model.gallery(.favorites) }
        Spacer()
        Button("退出") { NSApp.terminate(nil) }.keyboardShortcut("q")
      }
    }.padding(.vertical, 2)
  }
  private var unavailable: Bool { model.busy || !model.ready || model.migrating || model.blocked }
}

struct ScheduleView: View {
  @ObservedObject var model: AppModel
  var inSettings = false
  var body: some View {
    HStack {
      Text("自动更换")
      Spacer()
      Picker("自动更换", selection: Binding(get: { model.scheduler.frequency }, set: model.frequency)) {
        ForEach(Frequency.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
      }.labelsHidden().fixedSize()
    }
    if model.scheduler.started && model.scheduler.frequency != .manual {
      HStack {
        Text(model.nextText).monospacedDigit()
        Spacer()
        Button(model.scheduler.paused ? "恢复" : "暂停") { model.pause() }
      }
    }
    if inSettings && model.scheduler.frequency == .m15
      && model.activePrefs.ready.contains(where: { $0 != .local })
    {
      Text("每天最多 96 轮。每张按 5 MiB 估算，每天每屏约 480 MiB，多屏一致时只取一份。").font(.caption).foregroundStyle(
        Palette.muted
      ).fixedSize(horizontal: false, vertical: true)
    }
  }
}
