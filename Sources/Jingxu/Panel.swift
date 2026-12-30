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
  @State private var previewScreen = ""
  @State private var opener = "settings"
  @FocusState private var focus: String?

  private var displayName: String {
    switch model.prefs.target {
    case "main": "主显示器"
    case "all": "全部显示器"
    default: model.targets.first?.name ?? "显示器已断开"
    }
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
        ScrollView { PreferencesView(model: model, page: section).padding(.vertical, 4) }.id(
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
        ScrollView { home }
      }
    }.buttonStyle(ActionStyle()).padding(16)
      .frame(width: 344, height: min(580, (NSScreen.main?.visibleFrame.height ?? 700) - 48))
  }
  private var home: some View {
    VStack(spacing: 10) {
      HStack {
        Text("景序").font(.system(size: 17, weight: .semibold))
        Spacer()
        if model.busy { ProgressView().controlSize(.small) }
        Button(displayName + " ›") { open(.displays, from: "target") }.buttonStyle(.plain).focused(
          $focus, equals: "target"
        ).lineLimit(1)
        Button {
          open(.general, from: "settings")
        } label: {
          Label("设置", systemImage: "gearshape")
        }.focused($focus, equals: "settings")
      }
      Artwork(
        data: model.preview,
        display: model.targets.first { $0.id == previewScreen } ?? model.targets.first
      )
      .frame(height: 176).accessibilityLabel(model.photo?.title ?? "景序风景插画")
      if model.targets.count > 1 {
        Picker("预览裁切", selection: $previewScreen) {
          Text("主显示器").tag("")
          ForEach(model.targets.dropFirst()) { d in Text(d.name).tag(d.id) }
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
        if model.candidate == nil {
          Text("先选一张喜欢的风景").font(.headline)
          Text(sourceHint(model.activePrefs)).font(.caption).foregroundStyle(Palette.muted)
            .fixedSize(
              horizontal: false, vertical: true)
        }
        HStack {
          if let candidate = model.candidate {
            Button("换一张") { model.rotate(previewOnly: true) }
            Button(model.scheduler.frequency == .manual ? "设为壁纸" : "设为壁纸并开始") {
              model.rotate(selected: candidate)
            }.buttonStyle(ActionStyle(primary: true))
          } else {
            Button {
              model.rotate(previewOnly: true)
            } label: {
              Text("预览一张").frame(maxWidth: .infinity)
            }.buttonStyle(ActionStyle(primary: true))
          }
        }.disabled(unavailable)
      } else {
        HStack {
          Button("上一张") { model.move(-1) }.disabled(unavailable || (model.position ?? 0) < 1)
          Button("下一张") { model.move(1) }.buttonStyle(ActionStyle(primary: true)).disabled(
            unavailable)
          Spacer()
          if let photo = model.current?.photo {
            Button(model.favorites.contains { $0.photo.id == photo.id } ? "已收藏" : "收藏") {
              model.toggleFavorite(photo)
            }
            Button("保存") { model.savePhoto(photo) }.help("保存原图")
          }
        }
        HStack {
          Text("上次由景序设置").font(.caption).foregroundStyle(Palette.muted)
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
        Text(model.message).font(.caption).foregroundStyle(Palette.muted).fixedSize(
          horizontal: false, vertical: true
        ).frame(maxWidth: .infinity, alignment: .leading)
      }
      if model.canRetry { Button("仅重试失败屏幕") { model.retryFailed() }.disabled(unavailable) }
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
  var body: some View {
    HStack {
      Text("自动更换")
      Spacer()
      Picker("自动更换", selection: Binding(get: { model.scheduler.frequency }, set: model.frequency)) {
        ForEach(Frequency.allCases, id: \.self) { value in Text(value.rawValue).tag(value) }
      }.labelsHidden().fixedSize()
    }
    HStack {
      Text(model.nextText).monospacedDigit()
      Spacer()
      Button(model.scheduler.paused ? "恢复" : "暂停") { model.pause() }.disabled(
        model.scheduler.frequency == .manual || !model.scheduler.started)
    }
    if model.scheduler.frequency == .m15
      && model.activePrefs.ready.contains(where: { $0 != .local })
    {
      Text("每天最多 96 次，按每张 5 MiB 约 480 MiB。已应用原图保留在本机。").font(.caption).foregroundStyle(
        Palette.muted
      ).fixedSize(horizontal: false, vertical: true)
    }
  }
}
