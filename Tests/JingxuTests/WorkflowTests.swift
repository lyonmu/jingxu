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
  model.configure { $0.target = "all" }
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

@MainActor @Test func localPreview() async throws {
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
  let desktop = DesktopService(
    matches: { _, _ in false }, write: { _, _ in Issue.record("预览不应写入桌面") })
  let model = AppModel(
    defaults: defaults, root: root, desktop: desktop,
    displays: [Display(id: "one", name: "one", width: 10, height: 10)])
  model.configure {
    $0.sources = [.local]
    $0.local = bookmark
  }
  model.rotate(previewOnly: true)
  try await idle(model)
  #expect(model.candidate?.source == .local, Comment(rawValue: model.message))
  #expect(model.scheduler.next == nil && model.history.isEmpty)
  #expect(try Data(contentsOf: source) == image)
}
