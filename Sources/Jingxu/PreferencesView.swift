import ServiceManagement
import SwiftUI

func sourceHint(_ prefs: Preferences) -> String {
  if prefs.sources.isEmpty { return "已停止取图，当前壁纸不变。" }
  if prefs.ready.isEmpty { return "请选择可读取的本地图片文件夹。" }
  if prefs.ready.contains(.openverse) {
    if !prefs.keyword.isEmpty { return "关键词由 Openverse 检索，Wikimedia 核验许可并提供图片。" }
    if !prefs.sources.contains(.commons) { return "Openverse 检索仍会访问 Wikimedia 核验许可并下载图片。" }
    return "将访问 Commons 精选分类和 Openverse 搜索，可在设置中改为仅本地。"
  }
  if prefs.sources.contains(.commons) { return "在线图片来自 Commons 精选分类，关键词搜索已停用。" }
  return "仅从所选目录读取 JPEG，不联网取图。"
}

func sizeText(_ bytes: Int) -> String {
  ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .binary)
}

@MainActor
func confirm(_ title: String, _ detail: String, action: String) -> Bool {
  let alert = NSAlert()
  alert.messageText = title
  alert.informativeText = detail
  alert.addButton(withTitle: action)
  alert.addButton(withTitle: "取消")
  return alert.runModal() == .alertFirstButtonReturn
}

extension AppModel {
  func savePhoto(_ photo: Photo, ask: Bool = false) {
    var destination: URL?
    if prefs.export == nil || ask {
      let panel = NSSavePanel()
      panel.allowedContentTypes = [.jpeg]
      panel.nameFieldStringValue = "Jingxu-" + String(photo.digest?.prefix(12) ?? "image") + ".jpg"
      guard panel.runModal() == .OK, let url = panel.url else { return }
      destination = url
    }
    Task {
      do {
        try await export(photo, to: destination)
        message = "原图已保存。"
      } catch {
        message = error.localizedDescription
        if destination == nil && confirm("无法保存到原目录", "文件重名或目录不可用。已有文件未被覆盖。", action: "另存为…") {
          savePhoto(photo, ask: true)
        }
      }
    }
  }
}

struct PreferencesView: View {
  @ObservedObject var model: AppModel
  @State var navigation: SettingsNavigation
  let back: () -> Void
  @State private var login = SMAppService.mainApp.status
  @State private var status = ""
  private var prefs: Preferences { model.prefs }
  private var used: Int { model.assets.reduce(0) { $0 + $1.size } }
  private var budget: Int { prefs.budgetGiB * 1024 * 1024 * 1024 }
  var body: some View {
    HStack {
      Button("‹ 返回") {
        if navigation.selection != nil { navigation.selection = nil } else { back() }
      }.keyboardShortcut(.cancelAction)
      Spacer()
    }.overlay {
      Text(navigation.selection == nil ? "设置" : navigation.gallery.rawValue).font(.headline)
    }
    ZStack {
      VStack(spacing: 12) {
        tabs
        switch navigation.page {
        case .topics:
          TopicsView(model: model, back: back)
        case .gallery:
          GalleryView(model: model, navigation: $navigation)
        case .general: scroll(general)
        case .displays: scroll(displays)
        case .storage: scroll(storage)
        case .about: scroll(about)
        }
      }
      .opacity(navigation.selection == nil ? 1 : 0)
      .disabled(navigation.selection != nil)
      .accessibilityHidden(navigation.selection != nil)
      if let selection = navigation.selection {
        GalleryDetail(model: model, selection: selection) { navigation.selection = nil }
      }
    }.onChange(of: navigation.page) { _ in status = "" }
  }
  private func scroll(_ content: some View) -> some View {
    ScrollView(showsIndicators: false) {
      VStack(alignment: .leading, spacing: 12) {
        content
        if !status.isEmpty { Text(status).foregroundStyle(Palette.accent).font(.caption) }
      }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 4)
        .toggleStyle(.switch)
    }
  }
  private var tabs: some View {
    HStack(spacing: 2) {
      ForEach(PanelPage.allCases, id: \.self) { item in
        let active = navigation.page == item
        Button {
          navigation.page = item
        } label: {
          Text(item.rawValue).fontWeight(active ? .semibold : .regular).lineLimit(1)
            .frame(maxWidth: .infinity, minHeight: 28)
            .foregroundStyle(active ? Palette.onAccent : Palette.text)
            .background(
              active ? Palette.accent : Color.clear, in: RoundedRectangle(cornerRadius: 7)
            )
            .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
      }
    }.padding(3).background(Palette.soft, in: RoundedRectangle(cornerRadius: 10))
  }
  private func choose(readOnly: Bool = false, _ selected: (Folder) -> Void) {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = !readOnly
    panel.prompt = "选择文件夹"
    guard panel.runModal() == .OK, let url = panel.url else { return }
    do { selected(try Folder(url, readOnly: readOnly)) } catch {
      status = error.localizedDescription
    }
  }
  private func changeCache(_ next: Folder?) {
    let path = (next?.path ?? ImageStore.defaultCache.path) + "/JingxuCache"
    let old = model.prefs.cache
    Task {
      let available = (try? await model.store.cacheSize(old)) != nil
      guard !available || old?.path != next?.path else { return }
      let detail =
        available
        ? "将校验并迁移 " + sizeText(model.cacheSize) + " 缓存到\n" + path
        : "原目录不可用。使用新位置，旧盘内容保持不变。\n" + path
      if confirm("更换缓存位置", detail, action: "确认") { model.migrate(next, startEmpty: !available) }
    }
  }
  private func caption(_ text: String) -> some View {
    Text(text).font(.caption).foregroundStyle(Palette.muted).textSelection(.enabled).fixedSize(
      horizontal: false, vertical: true)
  }
  private func switchRow(_ title: String, isOn: Binding<Bool>) -> some View {
    HStack {
      Text(title)
      Spacer()
      Toggle(title, isOn: isOn).labelsHidden()
    }
  }
  private var general: some View {
    Group {
      HStack {
        Text("壁纸图源").font(.headline)
        Spacer()
        caption("\(model.activePrefs.ready.count) 个可用")
      }
      ForEach(Source.allCases, id: \.self) { source in
        switchRow(
          source.rawValue,
          isOn: Binding(
            get: { prefs.sources.contains(source) },
            set: { enabled in
              model.configure {
                if enabled { $0.sources.insert(source) } else { $0.sources.remove(source) }
              }
            }))
      }
      if prefs.sources.contains(.local) {
        caption(prefs.local?.path ?? "尚未选择图片目录")
        Button(prefs.local == nil ? "选择文件夹…" : "更换文件夹…") {
          choose(readOnly: true) { folder in model.configure { $0.local = folder } }
        }
      }
      if model.localUnavailable { caption(Problem.unavailable.rawValue) }
      caption(sourceHint(model.activePrefs))
      Divider()
      ScheduleView(model: model, inSettings: true)
      Divider()
      switchRow(
        "登录时启动景序",
        isOn: Binding(
          get: { login == .enabled || login == .requiresApproval },
          set: { value in
            Task {
              do {
                if value {
                  try SMAppService.mainApp.register()
                } else {
                  try await SMAppService.mainApp.unregister()
                }
                status = ""
              } catch { status = error.localizedDescription }
              login = SMAppService.mainApp.status
            }
          }))
      if login == .requiresApproval {
        Button("在系统设置中批准登录项") { SMAppService.openSystemSettingsLoginItems() }
      }
    }
  }
  private var displays: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text("多屏壁纸").font(.headline)
      ForEach(DisplayMode.allCases, id: \.self) { mode in
        let selected = prefs.target == mode
        Button {
          model.configure { $0.target = mode }
        } label: {
          HStack(spacing: 10) {
            Image(systemName: selected ? "largecircle.fill.circle" : "circle").foregroundStyle(
              selected ? Palette.accent : Palette.muted)
            VStack(alignment: .leading, spacing: 5) {
              Text(mode.label).fontWeight(.semibold)
              Text(mode == .independent ? "每块屏幕随机使用不同的照片。" : "所有屏幕使用同一张随机照片。")
                .font(.caption).foregroundStyle(Palette.muted)
            }
            Spacer()
          }.padding(12).background(
            selected ? Palette.soft : Palette.surface, in: RoundedRectangle(cornerRadius: 10)
          ).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
      }
      Divider()
      caption("已连接 \(model.screens.count) 块屏幕。设置从下次换图开始生效。")
      if model.screens.count == 1 { caption("连接更多屏幕后即可看到多屏效果。") }
    }
  }
  private var storage: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text("缓存目录").font(.headline)
      caption((prefs.cache?.path ?? ImageStore.defaultCache.path) + "/JingxuCache")
      HStack {
        Button("选择文件夹…") { choose { changeCache($0) } }
        if prefs.cache != nil { Button("恢复默认") { changeCache(nil) } }
      }
      HStack {
        Text("应用缓存 " + sizeText(model.cacheSize))
        Spacer()
        Button("清理缓存") { model.clearCache() }
      }
      caption("仅清理可再生文件，保留原图与导出的副本。")
      if !model.storageMessage.isEmpty { caption(model.storageMessage) }
      Divider()
      Text("保存原图").font(.headline)
      caption(prefs.export?.path ?? "每次询问")
      HStack {
        Button("选择保存目录…") { choose { folder in model.configure { $0.export = folder } } }
        if prefs.export != nil { Button("每次询问") { model.configure { $0.export = nil } } }
      }
      Divider()
      Picker(
        "已应用原图预算",
        selection: Binding(
          get: { prefs.budgetGiB }, set: { value in model.configure { $0.budgetGiB = value } })
      ) {
        ForEach([1, 2, 4, 8, 16, 32], id: \.self) { n in Text("\(n) GiB").tag(n) }
      }
      ProgressView(value: min(1, Double(used) / Double(budget)))
      caption(
        "已用 " + sizeText(used) + "，剩余 " + sizeText(max(0, budget - used)) + "。到限时轮换符合条件的已保留照片。")
      Button("整理已应用原图 ›") {
        navigation = SettingsNavigation(page: .gallery, gallery: .originals)
      }
    }.disabled(model.busy || model.migrating).onAppear { model.refreshStorage() }
  }
  private var about: some View {
    VStack(alignment: .leading, spacing: 14) {
      Scenery().frame(height: 120).clipShape(RoundedRectangle(cornerRadius: 12))
      Text(
        "景序 Jingxu　"
          + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
      ).font(.headline)
      Text("Commons 提供精选分类、许可信息和原图。Openverse 检索 Wikimedia 作品。本地图片只在本机读取。")
      caption("点击照片下的「来源与许可」查看署名。开启在线搜索会将关键词发送至 Openverse。景序不上传本地照片，也不管理其他桌面的系统缓存。")
      Link("项目主页", destination: URL(string: "https://github.com/lyonmu/jingxu")!)
    }
  }
}
