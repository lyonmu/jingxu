import Foundation

struct Selection: Sendable {
  var photo: Photo
  let preview: Data
  let file: URL
  var message: String?
}

actor RotationCoordinator {
  let pool: CandidatePool
  let store: ImageStore
  init(store: ImageStore, root: URL? = nil) {
    self.store = store
    pool = CandidatePool(root: root)
  }

  private func local(_ prefs: Preferences, displays: [Display], excluding: Set<String>) throws -> (
    Photo, JPEG
  ) {
    guard let folder = prefs.local else { throw Problem.unavailable }
    return try folder.access { root in
      let files = try LocalPhotoSource.files(root)
      guard !files.isEmpty else { throw Problem.unavailable }
      for file in files.shuffled() {
        try Task.checkCancellation()
        guard let (photo, image) = try? LocalPhotoSource.load(file, folder: folder),
          photo.fits(displays), !excluding.contains(photo.id), !excluding.contains(image.digest)
        else { continue }
        return (photo, image)
      }
      throw Problem.empty
    }
  }

  private func fetch(_ photo: Photo, prefs: Preferences) async throws -> JPEG {
    guard prefs.permits(photo) else { throw Problem.missing }
    try Task.checkCancellation()
    if photo.source == .local {
      guard let folder = prefs.local, photo.title == (photo.title as NSString).lastPathComponent
      else { throw Problem.unavailable }
      return try folder.access {
        try JPEG(JPEG.read($0.appendingPathComponent(photo.title)), expected: photo)
      }
    }
    guard let url = photo.original, url.host == "upload.wikimedia.org" else {
      throw Problem.forbidden
    }
    return try JPEG(await pool.http.load(url), expected: photo)
  }

  func prepare(
    _ photo: Photo, prefs: Preferences, displays: [Display], image: JPEG? = nil,
    excluding: Set<String> = []
  ) async throws -> Selection {
    guard photo.fits(displays) else { throw Problem.invalid }
    let jpeg: JPEG
    if let image {
      jpeg = image
    } else if let stored = try? await store.load(photo) {
      jpeg = stored
    } else {
      let used = try await store.originals().reduce(0) { $0 + $1.size }
      guard photo.size <= prefs.budgetGiB * 1024 * 1024 * 1024 - used else { throw Problem.budget }
      jpeg = try await fetch(photo, prefs: prefs)
    }
    try Task.checkCancellation()
    guard !excluding.contains(jpeg.digest) else { throw Problem.empty }
    let url = try await store.publish(jpeg, budget: prefs.budgetGiB * 1024 * 1024 * 1024)
    var result = Selection(photo: photo, preview: jpeg.preview, file: url)
    result.photo.digest = jpeg.digest
    do { result.photo.previewKey = try await store.cache(jpeg.preview, folder: prefs.cache) } catch
    { result.message = "缓存目录不可用，已暂停写入缓存。" }
    return result
  }

  func plan(
    prefs: Preferences, displays: [Display], current: Entry?, history: [Entry],
    selected: Photo? = nil, entry: Entry? = nil, retrying: Bool = false
  ) async throws -> [String: Selection] {
    guard let first = displays.first else { throw Problem.offline }
    let separate =
      retrying ? entry?.byDisplay != nil : prefs.target == .independent && displays.count > 1
    if !separate {
      let result: Selection
      if let fixed = entry?.assigned(to: first) ?? entry?.photo ?? selected {
        result = try await prepare(fixed, prefs: prefs, displays: displays)
      } else {
        result = try await choose(
          prefs: prefs, displays: displays, current: current?.photo, history: history, used: [])
      }
      return Dictionary(uniqueKeysWithValues: displays.map { ($0.id, result) })
    }
    var used = Set<String>()
    var selections = [String: Selection]()
    // 先给像素要求更高的屏幕选图，避免较小屏幕占用唯一的大图。
    let order = displays.sorted { $0.width * $0.height > $1.width * $1.height }
    var fixed = entry?.byDisplay ?? [:]
    if let pinned = selected ?? entry?.photo, entry?.byDisplay == nil { fixed[first.id] = pinned }
    for screen in order.filter({ fixed[$0.id] != nil }) + order.filter({ fixed[$0.id] == nil }) {
      try Task.checkCancellation()
      let result: Selection
      if let photo = fixed[screen.id] {
        result = try await prepare(photo, prefs: prefs, displays: [screen], excluding: used)
      } else {
        // 从一致切回独立时，允许一块屏幕保留原图，其余屏幕仍须使用不同照片。
        let prior = current?.assigned(to: screen)
        let allowReuse = current?.byDisplay == nil && !used.isEmpty
        do {
          result = try await choose(
            prefs: prefs, displays: [screen], current: allowReuse ? nil : prior,
            history: history, used: used)
        } catch Problem.empty where !used.isEmpty { throw Problem.insufficient }
      }
      guard used.isDisjoint(with: result.photo.identities) else { throw Problem.insufficient }
      used.formUnion(result.photo.identities)
      selections[screen.id] = result
    }
    return selections
  }

  private func choose(
    prefs: Preferences, displays: [Display], current: Photo?, history: [Entry], used: Set<String>
  ) async throws -> Selection {
    let recent = history.filter { Date().timeIntervalSince($0.date) < 30 * 86400 }.flatMap(
      \.appliedPhotos)
    let exclusions = used.union(recent.flatMap(\.identities)).union(current?.identities ?? [])
    var lastError: Error = Problem.empty
    let remaining =
      prefs.budgetGiB * 1024 * 1024 * 1024
      - (try await store.originals()).reduce(0) { $0 + $1.size }
    for source in await pool.order(prefs) {
      do {
        try Task.checkCancellation()
        let photo: Photo
        let image: JPEG?
        if source == .local {
          (photo, image) = try local(prefs, displays: displays, excluding: exclusions)
        } else {
          photo = try await pool.online(
            source, prefs: prefs, displays: displays, excluding: exclusions)
          image = nil
        }
        if let version = photo.version, exclusions.contains(version) { throw Problem.empty }
        guard photo.size <= remaining else { throw Problem.budget }
        let selection = try await prepare(
          photo, prefs: prefs, displays: displays, image: image, excluding: exclusions)
        try Task.checkCancellation()
        await pool.used(source)
        return selection
      } catch {
        try Task.checkCancellation()
        if error as? Problem != .empty { lastError = error }
      }
    }
    // Reuse only locally retained photos from still eligible sources, oldest use first.
    var seen = Set<String>()
    let unique = history.reversed().flatMap(\.appliedPhotos).filter { seen.insert($0.id).inserted }
    for photo in unique.reversed()
    where prefs.permits(photo) && photo.fits(displays) && photo.id != current?.id
      && photo.digest != current?.digest && used.isDisjoint(with: photo.identities)
    {
      try Task.checkCancellation()
      guard let jpeg = try? await store.load(photo) else { continue }
      return Selection(
        photo: photo, preview: jpeg.preview, file: try store.file(photo.digest),
        message: lastError as? Problem == .budget ? "原图空间已满，正在使用本地照片。" : "正在使用已保留的照片。")
    }
    throw lastError
  }
}
