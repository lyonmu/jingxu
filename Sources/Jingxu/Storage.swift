import Foundation

struct Entry: Codable, Identifiable, Sendable {
  var id = UUID()
  var photo: Photo
  var date = Date()
  var trigger: String
  var displays: [Display]
  var results: [String: Outcome] = [:]
  // 一轮仍然只有一个历史游标。共享壁纸和旧版记录只需要 photo。
  var byDisplay: [String: Photo]?
  func assigned(to display: Display) -> Photo? {
    if let byDisplay { return byDisplay[display.id] }
    return photo
  }
  var appliedPhotos: [Photo] {
    guard byDisplay != nil else { return [photo] }
    return displays.compactMap { d in
      guard results[d.id]?.accepted == true else { return nil }
      return assigned(to: d)
    }
  }
  var failed: [Display] {
    displays.filter { results[$0.id] == .failed || results[$0.id] == .offline }
  }
}

struct Favorite: Codable, Sendable {
  let photo: Photo
  var date = Date()
}

struct LibraryStore {
  private struct Index<Value: Codable>: Codable {
    var schemaVersion = 1
    var value: Value
  }
  let root: URL
  private let fm = FileManager.default
  private(set) var restored = false
  static var support: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Jingxu", isDirectory: true)
  }
  init(root: URL = Self.support) { self.root = root }
  private func file(_ key: String) -> URL { root.appendingPathComponent(key + ".json") }
  func save<T: Codable>(_ value: T, key: String) throws {
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let url = file(key)
    let bytes = try JSONEncoder().encode(Index(value: value))
    if fm.fileExists(atPath: url.path) {
      let old = try Data(contentsOf: url)
      _ = try JSONDecoder().decode(Index<T>.self, from: old)
      try old.write(to: url.appendingPathExtension("backup"), options: .atomic)
    }
    try bytes.write(to: url, options: .atomic)
  }
  mutating func read<T: Codable>(_ key: String, as: T.Type) throws -> T? {
    let url = file(key)
    guard fm.fileExists(atPath: url.path) else { return nil }
    func decode(_ data: Data) throws -> T {
      let index = try JSONDecoder().decode(Index<T>.self, from: data)
      guard index.schemaVersion == 1 else { throw CocoaError(.fileReadUnknown) }
      return index.value
    }
    let data = try Data(contentsOf: url)
    do { return try decode(data) } catch is DecodingError {
      let previous = try Data(contentsOf: url.appendingPathExtension("backup"))
      let value = try decode(previous)
      try data.write(to: url.appendingPathExtension("damaged-" + UUID().uuidString))
      try previous.write(to: url, options: .atomic)
      restored = true
      return value
    }
  }
  func finishPending() throws {
    let url = file("pending")
    if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
  }
  private func month(_ date: Date) -> String {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = TimeZone(secondsFromGMT: 0)!
    let c = cal.dateComponents([.year, .month], from: date)
    return String(format: "history-%04d-%02d", c.year!, c.month!)
  }
  func saveMonth(_ entries: [Entry], date: Date) throws {
    let key = month(date)
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    guard let interval = calendar.dateInterval(of: .month, for: date) else {
      throw CocoaError(.fileWriteUnknown)
    }
    try save(entries.filter { $0.date >= interval.start && $0.date < interval.end }, key: key)
  }
  mutating func history(now: Date = Date()) throws -> [Entry] {
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    let keys = try fm.contentsOfDirectory(atPath: root.path).filter {
      $0.range(of: "^history-[0-9]{4}-[0-9]{2}\\.json$", options: .regularExpression) != nil
    }
    var entries = [Entry]()
    for name in keys {
      let key = String(name.dropLast(5))
      let batch = try read(key, as: [Entry].self) ?? []
      let retained = batch.filter { now.timeIntervalSince($0.date) < 90 * 86400 }
      if retained.count != batch.count { try save(retained, key: key) }
      entries += retained
    }
    return entries.sorted { $0.date < $1.date }
  }
}

struct Cache {
  private struct Item: Codable {
    let size: Int
    var accessed: Date
  }
  private struct Manifest: Codable {
    let owner: String
    var items: [String: Item] = [:]
  }
  let directory: URL
  private var manifest: Manifest
  private let fm = FileManager.default
  private var index: URL { directory.appendingPathComponent(".jingxu-v1.json") }
  var size: Int { manifest.items.values.reduce(0) { $0 + $1.size } }

  init(parent: URL, owner: String) throws {
    directory = parent.appendingPathComponent("JingxuCache", isDirectory: true)
    manifest = Manifest(owner: owner)
    if fm.fileExists(atPath: directory.path) {
      guard try directory.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false,
        try index.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
      else { throw Problem.cache }
      let saved = try JSONDecoder().decode(Manifest.self, from: JPEG.read(index))
      guard saved.owner == owner,
        saved.items.allSatisfy({ $0.key.validDigest && (1...JPEG.limit).contains($0.value.size) })
      else {
        throw Problem.cache
      }
      manifest = saved
    } else {
      try fm.createDirectory(at: directory, withIntermediateDirectories: true)
      try persist()
    }
  }
  private func persist() throws {
    try JSONEncoder().encode(manifest).write(to: index, options: .atomic)
  }
  private func file(_ key: String) -> URL { directory.appendingPathComponent(key + ".jpg") }
  mutating func get(_ key: String) throws -> Data? {
    guard key.validDigest, manifest.items[key] != nil else { return nil }
    let data = try JPEG.read(file(key))
    guard JPEG.hash(data) == key else { throw Problem.cache }
    manifest.items[key]?.accessed = Date()
    try persist()
    return data
  }
  mutating func put(_ data: Data, limit: Int = 500 * 1024 * 1024) throws {
    let key = JPEG.hash(data)
    if fm.fileExists(atPath: file(key).path) {
      guard manifest.items[key] != nil else { throw Problem.cache }
    } else {
      try data.write(to: file(key), options: .withoutOverwriting)
    }
    guard try JPEG.hash(JPEG.read(file(key))) == key else { throw Problem.cache }
    manifest.items[key] = Item(size: data.count, accessed: Date())
    var used = size
    for (old, item) in manifest.items.sorted(by: { $0.value.accessed < $1.value.accessed }) {
      if used <= limit { break }
      try remove(old)
      used -= item.size
    }
    try persist()
  }
  private mutating func remove(_ key: String) throws {
    let url = file(key)
    if fm.fileExists(atPath: url.path) {
      guard try JPEG.hash(JPEG.read(url)) == key else { throw Problem.cache }
      try fm.removeItem(at: url)
    }
    manifest.items[key] = nil
  }
  mutating func clear() throws {
    for key in Array(manifest.items.keys) { try remove(key) }
    try persist()
  }
  func copy(to other: inout Cache) throws {
    let old = directory.resolvingSymlinksInPath().standardizedFileURL.path
    let new = other.directory.resolvingSymlinksInPath().standardizedFileURL.path
    guard old != new, !new.hasPrefix(old + "/"), !old.hasPrefix(new + "/") else {
      throw Problem.cache
    }
    guard
      (try other.directory.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        .volumeAvailableCapacity ?? 0) >= size
    else { throw CocoaError(.fileWriteOutOfSpace) }
    for key in manifest.items.keys {
      guard fm.fileExists(atPath: file(key).path) else { continue }
      let data = try JPEG.read(file(key))
      guard JPEG.hash(data) == key else { throw Problem.cache }
      try other.put(data, limit: Int.max)
    }
  }
}

extension String {
  var validDigest: Bool { utf8.count == 64 && allSatisfy { $0.isASCII && $0.isHexDigit } }
}

struct Asset: Identifiable, Sendable {
  let id: String
  let size: Int
  let url: URL
}

actor ImageStore {
  private let root: URL
  private let owner: String
  private let fm = FileManager.default
  static let defaultCache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
  private let cacheRoot: URL
  init(root: URL = LibraryStore.support, owner: String, cacheRoot: URL = ImageStore.defaultCache) {
    self.cacheRoot = cacheRoot
    self.root = root.appendingPathComponent("Originals", isDirectory: true)
    self.owner = owner
  }
  private func withCache<T>(_ folder: Folder?, body: (inout Cache) throws -> T) throws
    -> T
  {
    func access(_ parent: URL) throws -> T {
      var cache = try Cache(parent: parent, owner: owner)
      return try body(&cache)
    }
    if let folder { return try folder.access(access) }
    return try access(cacheRoot)
  }
  func cacheSize(_ folder: Folder?) throws -> Int { try withCache(folder) { $0.size } }
  func clear(_ folder: Folder?) throws { try withCache(folder) { try $0.clear() } }
  func cache(_ data: Data, folder: Folder?) throws -> String {
    try withCache(folder) { try $0.put(data) }
    return JPEG.hash(data)
  }
  func cached(_ key: String, folder: Folder?) throws -> Data? {
    try withCache(folder) { try $0.get(key) }
  }
  func migrate(from: Folder?, to: Folder?, startEmpty: Bool) throws {
    try withCache(to) { next in
      if !startEmpty {
        try withCache(from) { old in
          guard old.directory.resolvingSymlinksInPath() != next.directory.resolvingSymlinksInPath()
          else { throw Problem.cache }
          try old.copy(to: &next)
        }
      }
    }
  }
  func originals() throws -> [Asset] {
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    return try fm.contentsOfDirectory(
      at: root, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey]
    ).compactMap { url in
      let key = url.deletingPathExtension().lastPathComponent
      guard key.validDigest, url.pathExtension == "jpg" else { return nil }
      let values = try url.resourceValues(forKeys: [
        .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
      ])
      guard values.isRegularFile == true, values.isSymbolicLink == false, let size = values.fileSize
      else { return nil }
      return Asset(id: key, size: size, url: url)
    }
  }
  nonisolated func file(_ digest: String?) throws -> URL {
    guard let digest, digest.validDigest else { throw Problem.invalid }
    return root.appendingPathComponent(digest + ".jpg")
  }
  func thumbnail(_ asset: Asset) throws -> Data { try JPEG(JPEG.read(file(asset.id))).preview }
  func load(_ photo: Photo) throws -> JPEG {
    try JPEG(JPEG.read(file(photo.digest)), expected: photo)
  }
  func publish(_ image: JPEG, budget: Int) throws -> URL {
    let assets = try originals()
    let url = try file(image.digest)
    if fm.fileExists(atPath: url.path) {
      guard try JPEG.hash(JPEG.read(url)) == image.digest else { throw Problem.invalid }
      return url
    }
    guard assets.reduce(0, { $0 + $1.size }) + image.bytes.count <= budget else {
      throw Problem.budget
    }
    try image.bytes.write(to: url, options: .atomic)
    return url
  }
  func remove(_ asset: Asset) throws {
    let url = try file(asset.id)
    guard asset.url == url, try JPEG.hash(JPEG.read(url)) == asset.id else { throw Problem.invalid }
    try fm.removeItem(at: url)
  }
  func export(_ photo: Photo, directory: Folder?, destination: URL?) throws {
    let data = try load(photo).bytes
    if let directory {
      try directory.access { url in
        try data.write(
          to: url.appendingPathComponent("Jingxu-" + JPEG.hash(data).prefix(12) + ".jpg"),
          options: .withoutOverwriting)
      }
    } else if let destination {
      try data.write(to: destination, options: .atomic)
    } else {
      throw Problem.unavailable
    }
  }
}
