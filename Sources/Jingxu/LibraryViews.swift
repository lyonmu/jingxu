import SwiftUI

struct PhotoDetail: View {
  let photo: Photo
  @State private var copied = false
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(photo.title).font(.headline)
      Text(photo.artist)
      Text("\(photo.width) × \(photo.height) · JPEG").foregroundStyle(Palette.muted)
      if photo.source != .local {
        Text("经 " + photo.source.rawValue + " 发现 · 原图未改动")
        if let credit = photo.credit, !credit.isEmpty { Text(credit) }
        if let url = photo.page, RedirectPolicy.allowed(url), url.host == "commons.wikimedia.org" {
          Link("Wikimedia Commons 作品页 ↗", destination: url)
        }
        if let url = photo.licenseURL, CommonsClient.licensePath(url) != nil {
          Link(photo.license + " ↗", destination: url)
        }
        Button(copied ? "已复制" : "复制署名") {
          NSPasteboard.general.clearContents()
          copied = NSPasteboard.general.setString(photo.attribution, forType: .string)
        }
      }
    }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
  }
}

struct TopicsView: View {
  @ObservedObject var model: AppModel
  @State private var topics: [Topic]
  @State private var query: String
  init(model: AppModel) {
    self.model = model
    _topics = State(initialValue: model.prefs.topics)
    _query = State(initialValue: model.prefs.query)
  }
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      TextField("自定义关键词 · 留空使用主题", text: $query).textFieldStyle(.roundedBorder).disabled(
        !model.prefs.sources.contains(.openverse))
      Text(
        model.prefs.sources.contains(.openverse) ? "自定义关键词优先，清空后恢复所选主题。" : "开启 Openverse 后可使用关键词。"
      ).font(.caption).foregroundStyle(Palette.muted)
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
        ForEach(Array(Topic.allCases.enumerated()), id: \.element) { n, topic in
          let active = topics.contains(topic)
          Button {
            if active { topics.removeAll { $0 == topic } } else { topics.append(topic) }
          } label: {
            HStack {
              Scenery(index: n).frame(width: 80, height: 68).clipShape(
                RoundedRectangle(cornerRadius: 6))
              Text(topic.rawValue)
              Spacer()
              Image(systemName: active ? "checkmark.circle.fill" : "circle").foregroundStyle(
                active ? Palette.accent : Palette.muted)
            }.padding(6).background(Palette.soft, in: RoundedRectangle(cornerRadius: 10))
          }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
        }
      }
      Spacer()
      HStack {
        Spacer()
        Button("取消") { Windows.shared.close("壁纸主题") }.keyboardShortcut(.cancelAction)
        Button("应用") {
          model.configure {
            $0.topics = topics
            $0.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
          }
          Windows.shared.close("壁纸主题")
        }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction).disabled(
          topics.isEmpty)
      }
    }.padding(20)
  }
}

enum GalleryPage: String, CaseIterable {
  case history = "历史"
  case favorites = "我的收藏"
  case originals = "已应用原图"
}

extension AppModel {
  func gallery(_ page: GalleryPage) {
    Windows.shared.show("景序图库", size: NSSize(width: 720, height: 510)) {
      GalleryView(model: self, page: page).id(page)
    }
  }
}

struct GalleryView: View {
  @ObservedObject var model: AppModel
  @State var page: GalleryPage
  @State private var selected: Photo?
  @State private var chosen: Asset?
  @State private var image: Data?
  private var groups: [(day: Date, entries: [Entry])] {
    let days = Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.date) }
    return days.keys.sorted(by: >).map { ($0, days[$0] ?? []) }
  }
  private var items: [Entry] {
    if page == .favorites {
      return model.favorites.map {
        Entry(photo: $0.photo, date: $0.date, trigger: "收藏", displays: [])
      }
    }
    return model.history.reversed().flatMap { entry in
      entry.appliedPhotos.map { photo in
        var item = entry
        item.photo = photo
        return item
      }
    }
  }
  var body: some View {
    VStack(spacing: 16) {
      Picker("图库", selection: $page) {
        ForEach(GalleryPage.allCases, id: \.self) { p in Text(p.rawValue).tag(p) }
      }.pickerStyle(.segmented).labelsHidden().frame(maxWidth: 420)
      HStack(alignment: .top, spacing: 16) {
        ScrollView {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: 12)], spacing: 14) {
            if page == .originals {
              ForEach(model.assets) { asset in
                Button {
                  chosen = asset
                  selected = model.history.reversed().lazy.flatMap(\.appliedPhotos).first {
                    $0.digest == asset.id
                  }
                  image = nil
                } label: {
                  VStack {
                    AsyncThumbnail(model: model, photo: nil, asset: asset)
                    Text(sizeText(asset.size)).font(.caption)
                  }
                }.buttonStyle(.plain).accessibilityLabel("查看原图 " + String(asset.id.prefix(8)))
              }
            } else {
              ForEach(groups, id: \.day) { group in
                Section {
                  ForEach(group.entries.indices, id: \.self) { index in
                    let entry = group.entries[index]
                    Button {
                      if selected?.id != entry.photo.id { image = nil }
                      selected = entry.photo
                    } label: {
                      VStack(alignment: .leading, spacing: 5) {
                        AsyncThumbnail(model: model, photo: entry.photo)
                        Text(entry.photo.title).lineLimit(1)
                        Text(
                          entry.date.formatted(date: .omitted, time: .shortened) + " · "
                            + entry.photo.artist
                        ).font(.caption).foregroundStyle(Palette.muted).lineLimit(1)
                      }
                    }.buttonStyle(.plain)
                  }
                } header: {
                  Text(group.day.formatted(date: .abbreviated, time: .omitted)).font(.headline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
              }
            }
          }
          if page == .originals ? model.assets.isEmpty : items.isEmpty {
            Text("这里还没有照片").foregroundStyle(Palette.muted).padding(.top, 80)
          }
        }
        Divider()
        ScrollView {
          VStack(alignment: .leading, spacing: 10) {
            if selected != nil || chosen != nil {
              if let image {
                Artwork(data: image).frame(height: 148)
              } else {
                Label("暂无本地预览", systemImage: "photo").frame(maxWidth: .infinity, minHeight: 148)
                  .background(Palette.soft, in: RoundedRectangle(cornerRadius: 10))
              }
              if let selected {
                PhotoDetail(photo: selected)
                if page != .originals {
                  HStack {
                    Button("应用") { model.rotate(selected: selected) }.buttonStyle(
                      ActionStyle(primary: true)
                    ).disabled(!model.ready || model.busy)
                    Button(model.favorites.contains { $0.photo.id == selected.id } ? "取消收藏" : "收藏")
                    { model.toggleFavorite(selected) }
                    Button("保存") { model.savePhoto(selected) }
                  }
                }
              }
              if let asset = chosen {
                Text("移除原图可能影响其他桌面。正在使用的原图受保护。").font(.caption)
                Button("移除这张原图") {
                  if confirm("移除已应用原图？", "其他桌面可能仍在使用该文件。历史与收藏记录将保留。", action: "移除") {
                    model.remove(asset)
                    chosen = nil
                    selected = nil
                  }
                }.disabled(!model.canRemove(asset) || model.busy)
              }
            } else {
              Text("选择照片查看详情").foregroundStyle(Palette.muted)
            }
            Text(page == .originals ? model.storageMessage : model.message).font(.caption)
          }
        }.frame(width: 265)
      }
    }.padding(18).buttonStyle(ActionStyle())
      .onChange(of: page) { _ in
        selected = nil
        chosen = nil
        image = nil
      }
      .task(id: chosen?.id) { if let chosen { image = try? await model.store.thumbnail(chosen) } }
      .task(id: selected?.id) {
        if let selected, page != .originals {
          let data = await model.thumbnail(selected)
          if !Task.isCancelled { image = data }
        }
      }
  }
}

struct AsyncThumbnail: View {
  let model: AppModel
  let photo: Photo?
  var asset: Asset?
  @State private var data: Data?
  var body: some View {
    ZStack {
      Palette.soft
      if let data, let image = NSImage(data: data) {
        GeometryReader { geo in
          Image(nsImage: image).resizable().scaledToFill().frame(
            width: geo.size.width, height: geo.size.height
          ).clipped()
        }
      } else {
        Image(systemName: "photo")
      }
    }.frame(height: 96).clipShape(RoundedRectangle(cornerRadius: 9)).task(
      id: photo?.id ?? asset?.id
    ) {
      if let photo {
        data = await model.thumbnail(photo)
      } else if let asset {
        data = try? await model.store.thumbnail(asset)
      }
    }
  }
}
