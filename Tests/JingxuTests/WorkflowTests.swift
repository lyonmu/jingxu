import Foundation
import Testing

@testable import Jingxu

@MainActor
private func idle(_ model: AppModel) async throws {
  for _ in 0..<300 {
    if !model.busy { return }
    try await Task.sleep(for: .milliseconds(10))
  }
  Issue.record("请求超时")
}

@MainActor @Test func transactionAndRetry() async throws {
  let id = UUID().uuidString
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
  let defaults = try #require(UserDefaults(suiteName: id))
  defer {
    defaults.removePersistentDomain(forName: id)
    try? FileManager.default.removeItem(at: root)
  }
  let displays = ["one", "two"].map { Display(id: $0, name: $0, width: 20, height: 20) }
  var writes = [String]()
  var secondFails = true
  var applied = [String: URL]()
  let desktop = DesktopService(
    matches: { url, d in applied[d.id] == url },
    write: { url, d in
      writes.append(d.id)
      if secondFails && d.id == "two" { throw CocoaError(.fileWriteUnknown) }
      applied[d.id] = url
    })
  let model = AppModel(defaults: defaults, root: root, desktop: desktop, displays: displays)
  let image = try JPEG(sampleJPEG())
  let url = try await model.store.publish(image, budget: 100000)
  let photo = Photo(
    id: "sample", source: .local, title: "demo.jpg", width: 48, height: 32, digest: image.digest)
  model.configure { $0.target = .shared }
  model.rotate(selected: photo)
  model.configure { $0.sources = [] }
  try await idle(model)
  #expect(writes.isEmpty && model.history.isEmpty && model.scheduler.next == nil)
  model.configure { $0.sources = [.commons] }
  model.rotate(selected: photo)
  model.rotate(selected: photo)
  try await idle(model)
  #expect(writes == ["one", "two"])
  #expect(model.canRetry && model.history.count == 1 && model.scheduler.next != nil)
  secondFails = false
  model.retryFailed()
  try await idle(model)
  #expect(writes == ["one", "two", "two"])
  #expect(model.history.count == 1 && !model.canRetry)
  model.toggleFavorite(photo)
  model.pause()
  let again = AppModel(defaults: defaults, root: root, desktop: desktop, displays: displays)
  #expect(again.favorites.first?.photo.id == photo.id)
  #expect(again.scheduler.paused && again.scheduler.next == nil)
  #expect(again.history.count == 1)
  again.rotate(selected: photo)
  try await idle(again)
  #expect(again.history.count == 1 && writes.count == 3)
  #expect(try Data(contentsOf: url) == image.bytes)
}

@MainActor @Test func oneClickLocalStart() async throws {
  let id = UUID().uuidString
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
  let defaults = try #require(UserDefaults(suiteName: id))
  defer {
    defaults.removePersistentDomain(forName: id)
    try? FileManager.default.removeItem(at: root)
  }
  let folder = root.appendingPathComponent("pictures", isDirectory: true)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  let source = folder.appendingPathComponent("photo.jpg")
  let image = try sampleJPEG()
  try image.write(to: source)
  let bookmark = try Folder(folder, readOnly: true)
  var written: [URL] = []
  let desktop = DesktopService(
    matches: { file, _ in written.last == file }, write: { file, _ in written.append(file) })
  let model = AppModel(
    defaults: defaults, root: root, desktop: desktop,
    displays: [Display(id: "one", name: "one", width: 10, height: 10)])
  model.configure {
    $0.sources = [.local]
    $0.local = bookmark
  }
  #expect(model.scheduler.next == nil && model.history.isEmpty && written.isEmpty)
  model.rotate()
  try await idle(model)
  #expect(model.photo?.source == .local, Comment(rawValue: model.message))
  #expect(model.scheduler.next != nil && model.history.count == 1 && written.count == 1)
  #expect(try Data(contentsOf: source) == image)
}

@MainActor @Test func pendingRecoveryAndHistory() async throws {
  let id = UUID().uuidString
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
  let defaults = try #require(UserDefaults(suiteName: id))
  defer {
    defaults.removePersistentDomain(forName: id)
    try? FileManager.default.removeItem(at: root)
  }
  let library = LibraryStore(root: root)
  let store = ImageStore(root: root, owner: id, cacheRoot: root)
  let screens = [Display(id: "1", name: "1", width: 10, height: 10)]
  let image = try JPEG(sampleJPEG())
  let url = try await store.publish(image, budget: 100000)
  let photo = Photo(
    id: "a", source: .local, title: "a.jpg", width: 48, height: 32, digest: image.digest)
  let previous = Entry(
    photo: photo, date: Date().addingTimeInterval(-3600), trigger: "手动", displays: screens,
    results: ["1": .updated])
  try library.saveMonth([previous], date: previous.date)
  let pending = Entry(photo: photo, trigger: "计划", displays: screens)
  try library.save(pending, key: "pending")
  var written = 0
  var active: URL? = url
  let desktop = DesktopService(
    matches: { file, _ in file == active },
    write: { file, _ in
      written += 1
      active = file
    })
  let model = AppModel(defaults: defaults, root: root, desktop: desktop, displays: screens)
  #expect(model.history.count == 2 && model.current?.id == pending.id && written == 0)
  #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("pending.json").path))
  model.pause()
  active = nil
  model.move(-1)
  try await idle(model)
  #expect(
    model.current?.id == previous.id && model.history.count == 2 && model.scheduler.next == nil)
  active = nil
  model.move(1)
  try await idle(model)
  #expect(model.current?.id == pending.id && model.history.count == 2 && written == 2)
  #expect(model.history.last?.trigger == "计划")
  model.configure { $0.sources = [] }
  model.pause()
  #expect(model.scheduler.next == nil)
  model.configure { $0.sources = [.commons] }
  #expect(model.scheduler.next != nil)
}

@MainActor @Test func acceptedWriteStartsTimerDespiteStaleReadback() async throws {
  let id = UUID().uuidString
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
  let defaults = try #require(UserDefaults(suiteName: id))
  defer {
    defaults.removePersistentDomain(forName: id)
    try? FileManager.default.removeItem(at: root)
  }
  var count = 0
  let desktop = DesktopService(
    matches: { _, _ in false }, write: { _, _ in count += 1 }, readbackDelays: [.zero])
  let model = AppModel(
    defaults: defaults, root: root, desktop: desktop,
    displays: [Display(id: "one", name: "one", width: 10, height: 10)])
  let jpeg = try JPEG(sampleJPEG())
  _ = try await model.store.publish(jpeg, budget: 100000)
  model.frequency(.m15)
  model.rotate(
    selected: Photo(
      id: "a", source: .local, title: "a.jpg", width: 48, height: 32, digest: jpeg.digest))
  try await idle(model)
  #expect(count == 1 && model.current?.results["one"] == .submitted)
  #expect(model.scheduler.started && model.scheduler.next != nil)
  model.pause()
  #expect(model.scheduler.paused && model.scheduler.next == nil)
}

@MainActor @Test func independentScreensRetryReplayAndSharedMode() async throws {
  let id = UUID().uuidString
  let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
  let defaults = try #require(UserDefaults(suiteName: id))
  defer {
    defaults.removePersistentDomain(forName: id)
    try? FileManager.default.removeItem(at: root)
  }
  let folder = root.appendingPathComponent("pictures", isDirectory: true)
  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  let bookmark = try Folder(folder, readOnly: true)
  let displays = ["a", "b"].map { Display(id: $0, name: "Monitor", width: 10, height: 10) }
  var writes = [String: [URL]]()
  var active = [String: URL]()
  var offline = true
  let desktop = DesktopService(
    matches: { file, d in active[d.id] == file },
    write: { file, d in
      writes[d.id, default: []].append(file)
      if d.id == "b" && offline { throw CocoaError(.fileWriteUnknown) }
      active[d.id] = file
    })
  let model = AppModel(defaults: defaults, root: root, desktop: desktop, displays: displays)
  #expect(model.prefs.target == .independent)
  model.configure {
    $0.sources = [.local]
    $0.local = bookmark
  }
  model.frequency(.m15)
  for name in ["a.jpg", "copy.jpg"] {
    try sampleJPEG().write(to: folder.appendingPathComponent(name))
  }
  model.rotate()
  try await idle(model)
  #expect(writes.isEmpty && model.history.isEmpty && !model.scheduler.started)
  #expect(model.message.contains(Problem.insufficient.rawValue))
  try sampleJPEG(shade: 1).write(to: folder.appendingPathComponent("b.jpg"))
  model.rotate()
  try await idle(model)
  #expect(model.history.count == 1 && model.canRetry)
  #expect(writes["a"]?.first != writes["b"]?.first)
  offline = false
  model.retryFailed()
  try await idle(model)
  #expect(writes["a"]?.count == 1 && writes["b"]?.count == 2)
  #expect(writes["b"]?.first == writes["b"]?.last)
  #expect(model.history.count == 1 && model.current?.appliedPhotos.count == 2)
  let first = active
  let original = model.photo
  model.displayID = "b"
  #expect(original?.digest != model.photo?.digest)
  let due = try #require(model.scheduler.next)
  model.checkTime(now: due)
  try await idle(model)
  #expect(model.history.count == 2 && model.current?.trigger == "计划")
  #expect(active["a"] == first["b"] && active["b"] == first["a"])
  model.move(-1)
  try await idle(model)
  #expect(active == first && model.history.count == 2)
  model.pause()
  let restarted = AppModel(defaults: defaults, root: root, desktop: desktop, displays: displays)
  #expect(restarted.current?.appliedPhotos.count == 2 && restarted.scheduler.paused)
  restarted.configure { $0.target = .shared }
  restarted.rotate()
  try await idle(restarted)
  #expect(active["a"] == active["b"] && restarted.current?.byDisplay == nil)
  #expect(restarted.scheduler.next == nil)
  restarted.configure { $0.target = .independent }
  restarted.rotate()
  try await idle(restarted)
  #expect(active["a"] != active["b"] && restarted.current?.appliedPhotos.count == 2)
}

@Test func legacyDisplaySelection() throws {
  for old in ["main", "all", UUID().uuidString] {
    var data = try #require(
      try JSONSerialization.jsonObject(with: JSONEncoder().encode(Preferences())) as? [String: Any])
    data["target"] = old
    data["budgetGiB"] = 8
    let prefs = try JSONDecoder().decode(
      Preferences.self, from: JSONSerialization.data(withJSONObject: data))
    #expect(prefs.target == .independent && prefs.budgetGiB == 8)
  }
  let saved = try JSONEncoder().encode(DisplayMode.shared)
  #expect(try JSONDecoder().decode(DisplayMode.self, from: saved) == .shared)
}
