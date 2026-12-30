import Foundation

final class RedirectPolicy: NSObject, URLSessionTaskDelegate {
  static func allowed(_ url: URL?) -> Bool {
    guard let url, url.scheme == "https", url.user == nil, url.password == nil,
      url.port == nil || url.port == 443
    else { return false }
    return [
      "api.openverse.org", "commons.wikimedia.org", "upload.wikimedia.org", "thumb.wikimedia.org",
    ].contains(url.host ?? "")
  }
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest
  ) async -> URLRequest? {
    Self.allowed(request.url) && request.url?.host == response.url?.host ? request : nil
  }
}

actor GalleryHTTP {
  private let session: URLSession
  private var blocked: [String: Date] = [:]
  init() {
    let config = URLSessionConfiguration.ephemeral
    config.httpAdditionalHeaders = [
      "User-Agent": "Jingxu/1.0 (https://github.com/lyonmu/jingxu)", "Accept-Encoding": "gzip",
    ]
    config.timeoutIntervalForRequest = 20
    config.timeoutIntervalForResource = 90
    config.httpMaximumConnectionsPerHost = 1
    config.httpShouldSetCookies = false
    session = URLSession(configuration: config, delegate: RedirectPolicy(), delegateQueue: nil)
  }
  static func retryDate(_ value: String?, now: Date) -> Date {
    if let value, let seconds = Double(value), seconds >= 0 {
      return now.addingTimeInterval(seconds)
    }
    let format = DateFormatter()
    format.locale = Locale(identifier: "en_US_POSIX")
    format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
    return value.flatMap(format.date(from:)) ?? now.addingTimeInterval(3600)
  }
  func load(_ url: URL, limit: Int = JPEG.limit) async throws -> Data {
    try Task.checkCancellation()
    guard RedirectPolicy.allowed(url), let host = url.host else { throw Problem.forbidden }
    if let until = blocked[host], until > Date() { throw Problem.limited }
    let (stream, response) = try await session.bytes(from: url)
    defer { stream.task.cancel() }
    guard let http = response as? HTTPURLResponse, RedirectPolicy.allowed(response.url) else {
      throw Problem.forbidden
    }
    if http.statusCode == 429 || http.value(forHTTPHeaderField: "X-RateLimit-Remaining") == "0" {
      blocked[host] = Self.retryDate(http.value(forHTTPHeaderField: "Retry-After"), now: Date())
      if http.statusCode == 429 { throw Problem.limited }
    }
    if http.statusCode >= 500 { throw Problem.network }
    guard http.statusCode == 200, response.expectedContentLength <= limit else {
      throw Problem.invalid
    }
    var data = Data()
    data.reserveCapacity(max(0, Int(response.expectedContentLength)))
    for try await byte in stream {
      guard data.count < limit else { throw Problem.invalid }
      if data.count % 65536 == 0 { try Task.checkCancellation() }
      data.append(byte)
    }
    return data
  }
}

struct OpenverseClient {
  struct Response: Decodable {
    let results: [Hit]
    let pageCount: Int
    enum CodingKeys: String, CodingKey {
      case results
      case pageCount = "page_count"
    }
  }
  struct Hit: Decodable {
    let foreignLandingURL: URL?
    let licenseURL: URL?
    let source: String?
    let mature: Bool?
    enum CodingKeys: String, CodingKey {
      case foreignLandingURL = "foreign_landing_url"
      case licenseURL = "license_url"
      case source, mature
    }
    var pageID: Int? {
      guard source == "wikimedia", mature == false, let page = foreignLandingURL,
        page.host == "commons.wikimedia.org", RedirectPolicy.allowed(page),
        let value = URLComponents(url: page, resolvingAgainstBaseURL: false)?.queryItems?.first(
          where: { $0.name == "curid" })?.value
      else { return nil }
      return Int(value)
    }
  }
  static func search(_ text: String, page: Int, http: GalleryHTTP) async throws -> Response {
    var url = URLComponents(string: "https://api.openverse.org/v1/images/")!
    url.queryItems = [
      "q": text, "source": "wikimedia", "license": "cc0,by,by-sa", "aspect_ratio": "wide",
      "size": "large", "extension": "jpg", "page_size": "20", "page": String(page),
    ].map { URLQueryItem(name: $0.key, value: $0.value) }
    return try JSONDecoder().decode(
      Response.self, from: await http.load(url.url!, limit: 2_000_000))
  }
}

struct CommonsClient {
  struct Response: Decodable {
    struct Query: Decodable { let pages: [Page] }
    let query: Query?
    let `continue`: [String: String]?
    let error: Failure?
    struct Failure: Decodable { let code: String }
  }
  struct Page: Decodable {
    let pageid: Int?
    let title: String
    let imageinfo: [Info]?
  }
  struct Info: Decodable {
    struct Field: Decodable { let value: String }
    let width, height, size: Int
    let url, descriptionurl: URL
    let thumburl: URL?
    let mime, sha1: String
    let extmetadata: [String: Field]?
  }
  static func text(_ html: String?) -> String {
    (html ?? "").replacingOccurrences(of: "<[^>]*>", with: "", options: .regularExpression)
      .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#39;", with: "'")
      .replacingOccurrences(of: "&quot;", with: "\"").trimmingCharacters(
        in: .whitespacesAndNewlines)
  }
  static func licensePath(_ url: URL?) -> String? {
    guard let url, url.scheme == "https", url.host == "creativecommons.org", url.user == nil,
      url.port == nil
    else { return nil }
    return url.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
  }
  static func photo(_ page: Page, filter: String, hits: [OpenverseClient.Hit]?) -> Photo? {
    guard let id = page.pageid, let info = page.imageinfo?.first, info.mime == "image/jpeg",
      info.size > 0, info.size <= JPEG.limit, info.width > 0, info.height > 0,
      info.width <= 80_000_000 / info.height,
      info.url.host == "upload.wikimedia.org", info.descriptionurl.host == "commons.wikimedia.org",
      let thumb = info.thumburl,
      ["upload.wikimedia.org", "thumb.wikimedia.org"].contains(thumb.host ?? ""),
      [info.url, info.descriptionurl, thumb].allSatisfy({ RedirectPolicy.allowed($0) }),
      let meta = info.extmetadata, meta["Restrictions"]?.value == "",
      let name = meta["LicenseShortName"]?.value,
      let link = meta["LicenseUrl"]?.value, let license = URL(string: link),
      let path = licensePath(license)
    else { return nil }
    let artist = text(meta["Artist"]?.value)
    guard !artist.isEmpty else { return nil }
    let versions = ["2.0", "2.5", "3.0", "4.0"]
    let valid =
      (name == "CC0" && path == "publicdomain/zero/1.0")
      || versions.contains { version in
        (name == "CC BY " + version && path == "licenses/by/" + version)
          || (name == "CC BY-SA " + version && path == "licenses/by-sa/" + version)
      }
    guard valid else { return nil }
    if let hits {
      guard let hit = hits.first(where: { $0.pageID == id }), licensePath(hit.licenseURL) == path
      else { return nil }
    }
    return Photo(
      id: "commons:\(id)", source: hits == nil ? .commons : .openverse,
      title: String(page.title.dropFirst(5)), width: info.width, height: info.height,
      artist: artist, license: name, licenseURL: license, page: info.descriptionurl,
      original: info.url, thumbnail: thumb, version: info.sha1, size: info.size, filter: filter,
      credit: text(meta["Credit"]?.value))
  }
  static func batch(
    topic: Topic, filter: String, hits: [OpenverseClient.Hit]?, cursor: [String: String],
    http: GalleryHTTP
  ) async throws -> ([Photo], [String: String]?) {
    var params = [
      "action": "query", "format": "json", "formatversion": "2", "prop": "imageinfo",
      "iiprop": "url|size|mime|extmetadata|sha1", "iiurlwidth": "960",
      "iiextmetadatafilter": "Artist|LicenseShortName|LicenseUrl|Restrictions|Credit",
    ]
    if let hits {
      let ids = hits.compactMap(\.pageID)
      guard !ids.isEmpty else { return ([], nil) }
      params["pageids"] = ids.map(String.init).joined(separator: "|")
    } else {
      params["generator"] = "categorymembers"
      params["gcmtitle"] = "Category:Featured pictures of " + topic.category
      params["gcmtype"] = "file"
      params["gcmlimit"] = "36"
      params.merge(cursor) { current, _ in current }
    }
    var url = URLComponents(string: "https://commons.wikimedia.org/w/api.php")!
    url.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
    let response = try JSONDecoder().decode(
      Response.self, from: await http.load(url.url!, limit: 4_000_000))
    if let error = response.error {
      throw error.code == "ratelimited" ? Problem.limited : Problem.network
    }
    return (
      response.query?.pages.compactMap { photo($0, filter: filter, hits: hits) } ?? [],
      response.continue
    )
  }
}

actor CandidatePool {
  private struct Queue: Codable, Sendable {
    var fetched = Date()
    var items: [Photo] = []
    var cursor: [String: String] = [:]
    var page = 1
  }
  private var queues: [String: Queue] = [:]
  private var storage: LibraryStore?
  private var loaded = false
  init(root: URL? = nil) {
    storage = root.map { LibraryStore(root: $0) }
  }
  private func saveQueues() throws {
    try storage?.save(queues, key: "candidates")
  }
  private var last: Source?
  private var topicIndex = 0
  let http = GalleryHTTP()
  func reset() throws {
    queues.removeAll()
    loaded = true
    try saveQueues()
    topicIndex = 0
  }
  func order(_ prefs: Preferences) -> [Source] {
    let ready = prefs.ready
    guard let last, let index = ready.firstIndex(of: last) else { return ready }
    return Array(ready.dropFirst(index + 1)) + Array(ready.prefix(index + 1))
  }
  func used(_ source: Source) {
    last = source
    if source != .local { topicIndex += 1 }
  }

  func online(_ source: Source, prefs: Preferences, displays: [Display], excluding: Set<String>)
    async throws -> Photo
  {
    guard source != .local, prefs.ready.contains(source), !prefs.topics.isEmpty else {
      throw Problem.empty
    }
    let topic = prefs.topics[topicIndex % prefs.topics.count]
    let filter = prefs.keyword.isEmpty ? topic.category : "q:" + prefs.keyword
    let key = source.rawValue + ":" + filter
    if !loaded {
      queues = try storage?.read("candidates", as: [String: Queue].self) ?? [:]
      queues = queues.filter { Date().timeIntervalSince($0.value.fetched) < 86400 }
      loaded = true
    }
    var queue = queues[key] ?? Queue()
    // Only fetch metadata when the current batch has no eligible matches.
    for attempt in 0...1 {
      try Task.checkCancellation()
      let candidates = queue.items.filter { photo in
        photo.fits(displays) && prefs.permits(photo) && photo.source == source
          && !excluding.contains(photo.id) && !excluding.contains(photo.version ?? "")
      }
      if let best = candidates.shuffled().sorted(by: {
        $0.cropLoss(displays) < $1.cropLoss(displays)
      }).prefix(5).randomElement() {
        queue.items.removeAll {
          $0.id == best.id || $0.version == best.version || $0.original == best.original
        }
        queues[key] = queue
        try saveQueues()
        return best
      }
      if attempt == 1 { break }
      var hits: [OpenverseClient.Hit]?
      if source == .openverse {
        let result = try await OpenverseClient.search(
          prefs.keyword.isEmpty ? topic.search : prefs.keyword, page: queue.page, http: http)
        hits = result.results
        queue.page = queue.page >= result.pageCount ? 1 : queue.page + 1
      }
      let batch = try await CommonsClient.batch(
        topic: topic, filter: filter, hits: hits, cursor: queue.cursor, http: http)
      try Task.checkCancellation()
      queue.fetched = Date()
      queue.items = batch.0
      queue.cursor = batch.1 ?? [:]
      queues[key] = queue
      try saveQueues()
    }
    throw Problem.empty
  }
}
