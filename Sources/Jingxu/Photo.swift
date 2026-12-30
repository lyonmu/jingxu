import CryptoKit
import Darwin
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum Source: String, Codable, CaseIterable, Sendable {
  case commons = "Wikimedia Commons"
  case openverse = "Openverse"
  case local = "本地图源"
}

enum Topic: String, Codable, CaseIterable, Sendable {
  case landscapes = "自然风光"
  case mountains = "山峰"
  case forests = "森林"
  case coasts = "海岸"
  case cityscapes = "城市"
  case aurora = "星空"
  var category: String { String(describing: self) }
  var search: String {
    switch self {
    case .landscapes: "nature landscape"
    case .mountains: "mountain"
    case .forests: "forest"
    case .coasts: "coast"
    case .cityscapes: "city skyline"
    case .aurora: "night sky stars"
    }
  }
}

enum Problem: String, LocalizedError {
  case invalid = "照片格式、尺寸或内容校验未通过。"
  case insufficient = "不同屏幕需要不同照片，请增加合适的图片或改用多屏壁纸一致。"
  case empty = "没有更多合适的照片，请调整主题、图源或显示器。"
  case unavailable = "无法访问所选目录，请重新授权或更换目录。"
  case offline = "目标显示器已断开，请检查连接。"
  case budget = "原图空间已满，请整理已应用原图或调高预算。"
  case forbidden = "无法核实来源或许可。"
  case network = "图库服务暂时不可用，请稍后重试。"
  case limited = "图库请求已限流，请稍后再试。"
  case cache = "无法确认缓存目录归属或校验失败，请另选位置。"
  case missing = "原图不可用，请检查图源和目录授权。"
  var errorDescription: String? { rawValue }
}

struct Photo: Codable, Identifiable, Sendable {
  var id: String
  var source: Source
  var title: String
  var width, height: Int
  var artist = "本地图片"
  var license = "本地图片"
  var licenseURL: URL?
  var page: URL?
  var original: URL?
  var thumbnail: URL?
  var version: String?
  var size = 0
  var digest: String?
  var filter: String?
  var credit: String?
  var previewKey: String?
  var identities: Set<String> { Set([id, version, digest].compactMap { $0 }) }
  var attribution: String {
    if source == .local { return "本地图片 · " + title }
    return [
      "《" + title + "》／" + artist, credit, "Wikimedia Commons", page?.absoluteString, license,
      licenseURL?.absoluteString, "原图未改动",
    ].compactMap { $0 }.joined(separator: " · ")
  }
  func fits(_ displays: [Display]) -> Bool {
    !displays.isEmpty && displays.allSatisfy { width >= $0.width && height >= $0.height }
  }
  func cropLoss(_ screens: [Display]) -> Double {
    screens.reduce(0) { sum, s in
      let ratio = Double(width) * Double(s.height) / (Double(height) * Double(s.width))
      return sum + 1 - min(ratio, 1 / ratio)
    }
  }
}

struct Folder: Codable, Equatable, Sendable {
  let path: String
  let bookmark: Data
  init(_ url: URL, readOnly: Bool = false) throws {
    path = url.path
    bookmark = try url.bookmarkData(
      options: readOnly
        ? [.withSecurityScope, .securityScopeAllowOnlyReadAccess] : [.withSecurityScope],
      includingResourceValuesForKeys: nil, relativeTo: nil)
  }
  func access<T>(_ body: (URL) throws -> T) throws -> T {
    var stale = false
    let url = try URL(
      resolvingBookmarkData: bookmark, options: [.withSecurityScope, .withoutUI, .withoutMounting],
      relativeTo: nil, bookmarkDataIsStale: &stale)
    guard !stale, url.startAccessingSecurityScopedResource() else { throw Problem.unavailable }
    defer { url.stopAccessingSecurityScopedResource() }
    return try body(url)
  }
}

struct Preferences: Codable, Sendable {
  var sources: Set<Source> = [.commons, .openverse]
  var local, export, cache: Folder?
  var topics: [Topic] = [.landscapes]
  var query = ""
  var target: DisplayMode = .independent
  var budgetGiB = 2
  var ready: [Source] {
    Source.allCases.filter {
      sources.contains($0) && ($0 != .local || local != nil) && ($0 != .commons || keyword.isEmpty)
    }
  }
  var keyword: String { sources.contains(.openverse) ? query : "" }
  func permits(_ photo: Photo) -> Bool {
    guard ready.contains(photo.source) else { return false }
    if photo.source == .local { return photo.filter == local?.path }
    if !keyword.isEmpty { return photo.filter == "q:" + keyword }
    return topics.contains { photo.filter == $0.category }
  }
}

struct JPEG: Sendable {
  static let limit = 50 * 1024 * 1024
  let bytes, preview: Data
  let width, height: Int
  let digest: String
  static func hash(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
  }
  static func read(_ url: URL) throws -> Data {
    let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
    guard fd >= 0 else { throw Problem.invalid }
    let file = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
    defer { try? file.close() }
    var info = stat()
    guard fstat(fd, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
      info.st_size > 0, info.st_size <= limit,
      let data = try file.read(upToCount: limit + 1), data.count == info.st_size
    else { throw Problem.invalid }
    return data
  }
  init(_ data: Data, expected: Photo? = nil) throws {
    guard data.count <= Self.limit, data.starts(with: [255, 216, 255]),
      data.suffix(2) == Data([255, 217]),
      let src = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetType(src) as String? == UTType.jpeg.identifier,
      CGImageSourceGetCount(src) == 1,
      let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
      let w = props[kCGImagePropertyPixelWidth] as? Int,
      let h = props[kCGImagePropertyPixelHeight] as? Int,
      w > 0, h > 0, w <= 80_000_000 / h
    else { throw Problem.invalid }
    let rotated = (props[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
    width = rotated ? h : w
    height = rotated ? w : h
    bytes = data
    digest = Self.hash(data)
    if let expected {
      guard expected.width == width, expected.height == height,
        expected.digest == nil || expected.digest == digest
      else { throw Problem.invalid }
      if let version = expected.version {
        let actual = Insecure.SHA1.hash(data: data).map { String(format: "%02x", $0) }.joined()
        guard version == actual else { throw Problem.invalid }
      }
    }
    let buffer = NSMutableData()
    guard
      let image = CGImageSourceCreateThumbnailAtIndex(
        src, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceCreateThumbnailWithTransform: true,
          kCGImageSourceThumbnailMaxPixelSize: 960,
        ] as CFDictionary), CGImageSourceGetStatusAtIndex(src, 0) == .statusComplete,
      let dest = CGImageDestinationCreateWithData(
        buffer, UTType.jpeg.identifier as CFString, 1, nil)
    else { throw Problem.invalid }
    CGImageDestinationAddImage(dest, image, nil)
    guard CGImageDestinationFinalize(dest) else { throw Problem.invalid }
    preview = buffer as Data
  }
}

enum LocalPhotoSource {
  static func files(_ directory: URL) throws -> [URL] {
    guard
      !FileManager.default.fileExists(
        atPath: directory.appendingPathComponent(".jingxu-v1.json").path)
    else { throw Problem.unavailable }
    return try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: [.isSymbolicLinkKey, .isRegularFileKey],
      options: .skipsHiddenFiles
    ).filter {
      guard ["jpg", "jpeg"].contains($0.pathExtension.lowercased()),
        let info = try? $0.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey])
      else { return false }
      return info.isRegularFile == true && info.isSymbolicLink == false
    }
  }
  static func load(_ file: URL, folder: Folder) throws -> (Photo, JPEG) {
    let image = try JPEG(JPEG.read(file))
    let photo = Photo(
      id: "local:" + image.digest, source: .local, title: file.lastPathComponent,
      width: image.width, height: image.height, size: image.bytes.count, digest: image.digest,
      filter: folder.path)
    return (photo, image)
  }
}
