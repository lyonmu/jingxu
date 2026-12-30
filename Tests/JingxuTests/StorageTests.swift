import Foundation
import Testing

@testable import Jingxu

@Test func cacheIsolation() throws {
  let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: base) }
  var old = try Cache(parent: base, owner: "test")
  let data = try sampleJPEG()
  try old.put(data)
  let unrelated = old.directory.appendingPathComponent("mine.jpg")
  try data.write(to: unrelated)
  #expect(throws: Problem.cache) { try Cache(parent: base, owner: "other") }
  var new = try Cache(parent: base.appendingPathComponent("new"), owner: "test")
  try old.copy(to: &new)
  try old.clear()
  #expect(old.size == 0)
  #expect(try new.get(JPEG.hash(data)) == data)
  #expect(try Data(contentsOf: unrelated) == data)
  try new.put(data, limit: 1)
  #expect(new.size == 0)
}
@Test func budgetAndRecovery() async throws {
  let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: base) }
  let store = ImageStore(root: base, owner: "test")
  let image = try JPEG(sampleJPEG())
  await #expect(throws: Problem.budget) { try await store.publish(image, budget: 0) }
  let url = try await store.publish(image, budget: image.bytes.count)
  #expect(try await store.publish(image, budget: 0) == url)
  #expect(try await store.originals().count == 1)
  #expect(throws: Problem.invalid) { try store.file("../other") }
  var lib = LibraryStore(root: base)
  try lib.save([1], key: "example")
  try lib.save([2], key: "example")
  try Data("broken".utf8).write(to: base.appendingPathComponent("example.json"))
  #expect(try lib.read("example", as: [Int].self) == [1])
  #expect(lib.restored)
}

@Test func migrationAndExport() async throws {
  let fm = FileManager.default
  let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? fm.removeItem(at: base) }
  let external = base.appendingPathComponent("external", isDirectory: true)
  try fm.createDirectory(at: external, withIntermediateDirectories: true)
  let folder = try Folder(external)
  let store = ImageStore(root: base, owner: "test", cacheRoot: base)
  let jpeg = try JPEG(sampleJPEG())
  let key = try await store.cache(jpeg.preview, folder: nil)
  try await store.migrate(from: nil, to: folder, startEmpty: false)
  #expect(try await store.cached(key, folder: folder) == jpeg.preview)
  #expect(try await store.cached(key, folder: nil) == jpeg.preview)
  let original = try await store.publish(jpeg, budget: 100000)
  let photo = Photo(
    id: "photo", source: .local, title: "a", width: 48, height: 32, digest: jpeg.digest)
  try await store.export(photo, directory: folder, destination: nil)
  await #expect(throws: (any Error).self) {
    try await store.export(photo, directory: folder, destination: nil)
  }
  let exported = external.appendingPathComponent("Jingxu-" + jpeg.digest.prefix(12) + ".jpg")
  try await store.clear(folder)
  #expect(try Data(contentsOf: exported) == jpeg.bytes)
  #expect(try Data(contentsOf: original) == jpeg.bytes)
  let link = external.appendingPathComponent("JingxuCache").appendingPathComponent(key + ".jpg")
  try fm.createSymbolicLink(at: link, withDestinationURL: exported)
  await #expect(throws: Problem.cache) {
    try await store.migrate(from: nil, to: folder, startEmpty: false)
  }
  #expect(try await store.cached(key, folder: nil) == jpeg.preview)
  #expect(try Data(contentsOf: exported) == jpeg.bytes)
}
