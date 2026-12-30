import Foundation
import Testing

@testable import Jingxu

@Test func licensingAndIdentity() throws {
  let sample = #"""
    {"pageid":8,"title":"File:Hill.jpg","imageinfo":[{"width":4096,"height":3200,"size":1000,"url":"https://upload.wikimedia.org/hill.jpg","descriptionurl":"https://commons.wikimedia.org/wiki/File:Hill.jpg","thumburl":"https://thumb.wikimedia.org/hill.jpg","mime":"image/jpeg","sha1":"sample","extmetadata":{"Artist":{"value":"<b>A &amp; B</b>"},"Restrictions":{"value":""},"LicenseShortName":{"value":"CC BY 4.0"},"LicenseUrl":{"value":"https://creativecommons.org/licenses/by/4.0/"}}}]}
    """#
  func parse(_ text: String, hits: [OpenverseClient.Hit]? = nil) throws -> Photo? {
    CommonsClient.photo(
      try JSONDecoder().decode(CommonsClient.Page.self, from: Data(text.utf8)), filter: "mountains",
      hits: hits)
  }
  let photo = try #require(try parse(sample))
  #expect(photo.artist == "A & B")
  #expect(try parse(sample.replacingOccurrences(of: "CC BY", with: "CC BY-NC")) == nil)
  #expect(
    try parse(sample.replacingOccurrences(of: "https://upload.", with: "http://upload.")) == nil)
  let hit = OpenverseClient.Hit(
    foreignLandingURL: URL(string: "https://commons.wikimedia.org/w/index.php?curid=8"),
    licenseURL: photo.licenseURL, source: "wikimedia", mature: false)
  #expect(try parse(sample, hits: [hit])?.id == photo.id)
  #expect(try parse(sample, hits: []) == nil)
  #expect(try parse(sample.replacingOccurrences(of: "4096", with: "50000")) == nil)
  #expect(!RedirectPolicy.allowed(URL(string: "https://upload.wikimedia.org.example.com/file")))
  #expect(
    GalleryHTTP.retryDate("125", now: .distantPast) == Date.distantPast.addingTimeInterval(125))
}
@Test func offlineSelection() async {
  let pool = CandidatePool()
  var settings = Preferences()
  settings.query = "rain"
  #expect(await pool.order(settings) == [.openverse])
  settings.sources = [.commons]
  #expect(settings.keyword.isEmpty)
  settings.sources = []
  #expect(await pool.order(settings).isEmpty)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["JINGXU_LIVE"] == "1"))
func onlineSample() async throws {
  let pool = CandidatePool()
  let screens = [Display(id: "test", name: "test", width: 1920, height: 1080)]
  var prefs = Preferences()
  prefs.topics = [.mountains]
  for source in [Source.commons, .openverse] {
    let photo = try await pool.online(source, prefs: prefs, displays: screens, excluding: [])
    let thumbnail = try #require(photo.thumbnail)
    let preview = try JPEG(await pool.http.load(thumbnail))
    #expect(preview.width > 0)
  }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["JINGXU_ORIGINAL"] == "1"))
func firstOnlineWallpaper() async throws {
  let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  defer { try? FileManager.default.removeItem(at: base) }
  let store = ImageStore(root: base, owner: "sample", cacheRoot: base)
  let coordinator = RotationCoordinator(store: store)
  let screens = [Display(id: "test", name: "test", width: 3420, height: 2224)]
  let prefs = Preferences()
  let first = try await coordinator.choose(
    prefs: prefs, displays: screens, preview: true, current: nil, history: [])
  #expect(first.file == nil)
  let prepared = try await coordinator.prepare(first.photo, prefs: prefs, displays: screens)
  #expect(prepared.photo.digest != nil)
  #expect(try await store.originals().count == 1)
}
