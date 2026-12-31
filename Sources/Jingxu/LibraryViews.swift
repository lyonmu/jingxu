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
  let back: () -> Void
  @State private var topics: [Topic]
  @State private var query: String
  init(model: AppModel, back: @escaping () -> Void) {
    self.model = model
    self.back = back
    _topics = State(initialValue: model.prefs.topics)
    _query = State(initialValue: model.prefs.query)
  }
  var body: some View {
    let online = model.prefs.sources.contains(.commons) || model.prefs.sources.contains(.openverse)
    let searchable = model.prefs.sources.contains(.openverse)
    ScrollView(showsIndicators: false) {
      VStack(alignment: .leading, spacing: 10) {
        TextField("自定义关键词 · 留空使用主题", text: $query).textFieldStyle(.roundedBorder)
          .disabled(!searchable)
        Group {
          if !online {
            Text("请先在「通用」中开启在线图源。")
          } else if searchable {
            Text("自定义关键词优先，清空后恢复所选主题。")
          } else {
            Text("开启 Openverse 后可使用关键词。")
          }
        }.font(.caption).foregroundStyle(Palette.muted)
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
          ForEach(Array(Topic.allCases.enumerated()), id: \.element) { n, topic in
            let active = topics.contains(topic)
            Button {
              if active { topics.removeAll { $0 == topic } } else { topics.append(topic) }
            } label: {
              VStack(spacing: 0) {
                Scenery(index: n).frame(height: 64)
                HStack {
                  Text(topic.rawValue)
                  Spacer()
                  Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(active ? Palette.accent : Palette.muted)
                }.padding(.horizontal, 10).frame(height: 32)
              }.background(Palette.soft).clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay {
                  if active {
                    RoundedRectangle(cornerRadius: 10).strokeBorder(Palette.accent, lineWidth: 1.5)
                  }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
          }
        }.disabled(!online)
      }.padding(.vertical, 4)
    }
    HStack {
      Text(topics.isEmpty ? "请至少选择一个主题" : "已选 \(topics.count) 个主题")
        .font(.caption).foregroundStyle(Palette.muted)
      Spacer()
      Button("取消", action: back)
      Button("应用") {
        model.configure {
          $0.topics = topics
          $0.query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        back()
      }.buttonStyle(ActionStyle(primary: true)).keyboardShortcut(.defaultAction)
        .disabled(!online || topics.isEmpty)
    }
  }
}

enum GalleryPage: String, CaseIterable {
  case history = "历史"
  case favorites = "我的收藏"
  case originals = "已应用原图"
}

enum GallerySelection {
  case photo(Photo)
  case original(Asset, Photo?)
}

struct GalleryView: View {
  @ObservedObject var model: AppModel
  @Binding var navigation: SettingsNavigation
  private var groups: [(day: Date, entries: [Entry])] {
    let days = Dictionary(grouping: items) { Calendar.current.startOfDay(for: $0.date) }
    return days.keys.sorted(by: >).map { ($0, days[$0] ?? []) }
  }
  private var items: [Entry] {
    if navigation.gallery == .favorites {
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
    Picker("图库", selection: $navigation.gallery) {
      ForEach(GalleryPage.allCases, id: \.self) { p in Text(p.rawValue).tag(p) }
    }.pickerStyle(.segmented).labelsHidden()
      .tint(Palette.color(0xA43E59, 0x705392))
    ScrollView {
      let originals = navigation.gallery == .originals
      let sections = originals ? [] : groups
      if originals ? model.assets.isEmpty : sections.isEmpty {
        VStack(spacing: 10) {
          Image(systemName: navigation.gallery == .favorites ? "heart" : "photo.on.rectangle")
            .font(.title)
          Text("这里还没有照片")
        }.foregroundStyle(Palette.muted).padding(.top, 80)
      }
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
        if originals {
          ForEach(model.assets) { asset in
            Button {
              let photo = model.history.reversed().lazy.flatMap(\.appliedPhotos).first {
                $0.digest == asset.id
              }
              navigation.selection = .original(asset, photo)
            } label: {
              VStack {
                AsyncThumbnail(model: model, photo: nil, asset: asset)
                Text(sizeText(asset.size)).font(.caption)
              }
            }.buttonStyle(.plain).accessibilityLabel("查看原图 " + String(asset.id.prefix(8)))
          }
        } else {
          ForEach(sections, id: \.day) { group in
            Section {
              ForEach(group.entries.indices, id: \.self) { index in
                let entry = group.entries[index]
                Button {
                  navigation.selection = .photo(entry.photo)
                } label: {
                  VStack(alignment: .leading, spacing: 5) {
                    AsyncThumbnail(model: model, photo: entry.photo)
                    Text(entry.photo.title).lineLimit(1).help(entry.photo.title)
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
      if originals && !model.storageMessage.isEmpty {
        Text(model.storageMessage).font(.caption)
      }
    }.id(navigation.gallery)
  }
}

struct GalleryDetail: View {
  @ObservedObject var model: AppModel
  let selection: GallerySelection
  let back: () -> Void
  @State private var image: Data?
  var body: some View {
    ScrollView {
      VStack(alignment: .leading, spacing: 10) {
        if let image {
          Artwork(data: image).frame(height: 176)
        } else {
          Label("暂无本地预览", systemImage: "photo").frame(maxWidth: .infinity, minHeight: 176)
            .background(Palette.soft, in: RoundedRectangle(cornerRadius: 10))
        }
        switch selection {
        case .photo(let photo):
          PhotoDetail(photo: photo)
          HStack {
            Button("应用") { model.rotate(selected: photo) }.buttonStyle(ActionStyle(primary: true))
              .disabled(!model.ready || model.busy || model.blocked || model.migrating)
            Button(model.favorites.contains { $0.photo.id == photo.id } ? "取消收藏" : "收藏") {
              model.toggleFavorite(photo)
            }
            Button("保存") { model.savePhoto(photo) }
          }
          Text(model.message).font(.caption)
        case .original(let asset, let photo):
          if let photo { PhotoDetail(photo: photo) }
          Text(sizeText(asset.size))
          Text("移除原图可能影响其他桌面。正在使用的原图受保护。").font(.caption)
          Button("移除这张原图") {
            if confirm("移除已应用原图？", "其他桌面可能仍在使用该文件。历史与收藏记录将保留。", action: "移除") {
              model.remove(asset)
              back()
            }
          }.disabled(!model.canRemove(asset) || model.busy)
          Text(model.storageMessage).font(.caption)
        }
      }
    }.task {
      switch selection {
      case .photo(let photo): image = await model.thumbnail(photo)
      case .original(let asset, _): image = try? await model.store.thumbnail(asset)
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
