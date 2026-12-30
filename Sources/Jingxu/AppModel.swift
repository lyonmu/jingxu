import AppKit
import Combine
import Network
import OSLog

@MainActor
final class AppModel: ObservableObject {
  @Published private(set) var prefs = Preferences()
  @Published private(set) var scheduler = RotationScheduler()
  @Published private(set) var history: [Entry] = []
  @Published private(set) var favorites: [Favorite] = []
  @Published private(set) var screens: [Display] = []
  @Published private(set) var current: Entry?
  @Published var displayID = "" { didSet { if oldValue != displayID { restorePreview() } } }
  @Published private(set) var preview: Data?
  @Published private(set) var busy = false
  @Published private(set) var blocked = false
  @Published var message = ""
  @Published var storageMessage = ""
  @Published var cacheSize = 0
  @Published var assets: [Asset] = []
  @Published var migrating = false
  private let desktop: DesktopService
  private let defaults: UserDefaults
  private let coordinator: RotationCoordinator
  let store: ImageStore
  private var library: LibraryStore
  private var timer: Task<Void, Never>?
  private var request: Task<Void, Never>?
  private var retry: Task<Void, Never>?
  private var connection: NWPathMonitor?
  @Published private(set) var localUnavailable = false
  var activePrefs: Preferences {
    var value = prefs
    if localUnavailable { value.local = nil }
    return value
  }
  private var subscriptions = Set<AnyCancellable>()
  private var writing = false
  private var partial: Entry?
  private let log = Logger(subsystem: "com.lyonmu.Jingxu", category: "Rotation")

  var displayed: Display? {
    guard let current else { return nil }
    let available = current.displays.filter { current.results[$0.id]?.accepted == true }
    return available.first { $0.id == displayID } ?? available.first
  }
  var position: Int? { history.firstIndex { $0.id == current?.id } }
  var photo: Photo? { displayed.flatMap { current?.assigned(to: $0) } ?? current?.photo }
  var ready: Bool { !activePrefs.ready.isEmpty }
  var canRetry: Bool { partial != nil }
  var nextText: String {
    if !ready { return "等待可用图源" }
    if scheduler.frequency == .manual { return "手动更换" }
    if scheduler.paused { return "已暂停自动更换" }
    guard let due = scheduler.next else { return "尚未开始" }
    return "下次 "
      + due.formatted(
        date: Calendar.current.isDateInToday(due) ? .omitted : .abbreviated, time: .shortened)
  }

  init(
    defaults: UserDefaults = .standard, root: URL = LibraryStore.support,
    desktop: DesktopService = .live, displays: [Display]? = nil
  ) {
    self.defaults = defaults
    self.desktop = desktop
    library = LibraryStore(root: root)
    let owner = defaults.string(forKey: "cache-owner") ?? UUID().uuidString
    defaults.set(owner, forKey: "cache-owner")
    store = ImageStore(
      root: root, owner: owner, cacheRoot: displays == nil ? ImageStore.defaultCache : root)
    coordinator = RotationCoordinator(store: store, root: root)
    screens = displays ?? DesktopService.displays
    do {
      if let data = defaults.data(forKey: "preferences") {
        prefs = try JSONDecoder().decode(Preferences.self, from: data)
      }
      if let data = defaults.data(forKey: "schedule") {
        scheduler = try JSONDecoder().decode(RotationScheduler.self, from: data)
      }
      validateLocal()
      history = try library.history()
      favorites = try library.read("favorites", as: [Favorite].self) ?? []
      current = try library.read("current", as: Entry.self) ?? history.last
      if let pending = try library.read("pending", as: Entry.self) { try recover(pending) }
      if current != nil && (!scheduler.started || (scheduler.next == nil && ready)) {
        scheduler.started = true
        scheduler.reset(now: Date(), ready: ready)
      }
      if library.restored { message = "已从上一次有效索引恢复，损坏的文件已隔离。" }
    } catch {
      block(error)
      return
    }
    if displays == nil { observeSystem() }
    restorePreview()
    refreshStorage()
    checkTime()
  }
  private func validateLocal() {
    localUnavailable = false
    guard prefs.sources.contains(.local), let folder = prefs.local else { return }
    localUnavailable =
      (try? folder.access { FileManager.default.isReadableFile(atPath: $0.path) }) != true
    if localUnavailable { message = Problem.unavailable.rawValue }
  }
  private func volumeChanged() {
    let wasReady = ready
    let old = localUnavailable
    validateLocal()
    if old != localUnavailable {
      cancelPending()
      if !localUnavailable { message = "本地目录已恢复。" }
    }
    if wasReady != ready { scheduler.reset(now: Date(), ready: ready) }
    checkTime()
  }
  private func observeSystem() {
    let notifications = NSWorkspace.shared.notificationCenter
    notifications.publisher(for: NSWorkspace.didMountNotification)
      .merge(with: notifications.publisher(for: NSWorkspace.didUnmountNotification))
      .receive(on: RunLoop.main).sink { [weak self] _ in self?.volumeChanged() }.store(
        in: &subscriptions)
    NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)
      .merge(
        with: NotificationCenter.default.publisher(for: .NSSystemClockDidChange),
        NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)
      )
      .receive(on: RunLoop.main).sink { [weak self] _ in self?.volumeChanged() }.store(
        in: &subscriptions)
    NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
      .receive(on: RunLoop.main).sink { [weak self] _ in
        guard let self else { return }
        self.screens = DesktopService.displays
        if !self.writing { self.request?.cancel() }
      }.store(in: &subscriptions)
  }
  private func block(_ error: Error) {
    blocked = true
    timer?.cancel()
    retry?.cancel()
    message = "本地记录读写失败，已停止换图。" + error.localizedDescription
  }
  private func persist() {
    do {
      defaults.set(try JSONEncoder().encode(prefs), forKey: "preferences")
      defaults.set(try JSONEncoder().encode(scheduler), forKey: "schedule")
    } catch { block(error) }
  }
  func configure(_ change: (inout Preferences) -> Void) {
    guard !blocked else { return }
    let before = ready
    var value = prefs
    change(&value)
    let changed =
      prefs.sources != value.sources || prefs.topics != value.topics || prefs.query != value.query
      || prefs.local != value.local || prefs.target != value.target
    prefs = value
    guard changed else {
      persist()
      return
    }
    validateLocal()
    cancelPending()
    partial = nil
    Task {
      do { try await coordinator.pool.reset() } catch { message = error.localizedDescription }
    }
    if ready != before { scheduler.reset(now: Date(), ready: ready) }
    if !localUnavailable { message = ready ? "将在下次更换时生效。" : "已停止取图，当前壁纸不变。" }
    checkTime()
  }
  func frequency(_ value: Frequency) {
    scheduler.frequency = value
    if value == .manual { scheduler.paused = false }
    reschedule()
  }
  func pause() {
    scheduler.paused.toggle()
    reschedule()
  }
  private func awaitConnection(until deadline: Date) {
    connection?.cancel()
    let monitor = NWPathMonitor()
    connection = monitor
    monitor.pathUpdateHandler = { [weak self, weak monitor] path in
      guard path.status == .satisfied else { return }
      Task { @MainActor in
        guard let self, let monitor, self.connection === monitor else { return }
        monitor.cancel()
        self.connection = nil
        guard self.scheduler.next == deadline, Date() < deadline else { return }
        self.retry?.cancel()
        self.rotate(automatic: true, attempt: 2)
      }
    }
    monitor.start(queue: DispatchQueue(label: "Jingxu.Network"))
  }
  private func cancelPending() {
    connection?.cancel()
    connection = nil
    retry?.cancel()
    if !writing { request?.cancel() }
  }
  private func reschedule() {
    cancelPending()
    scheduler.reset(now: Date(), ready: ready)
    checkTime()
  }
  func checkTime(now: Date = Date()) {
    timer?.cancel()
    guard !blocked else { return }
    scheduler.timeZoneChanged(now: now)
    if !ready { scheduler.reset(now: now, ready: false) }
    if !busy && !migrating && scheduler.consume(now: now) {
      retry?.cancel()
      rotate(automatic: true)
    }
    persist()
    if let next = scheduler.next, next > now {
      timer = Task { [weak self] in
        do { try await Task.sleep(for: .seconds(next.timeIntervalSince(now))) } catch { return }
        self?.checkTime()
      }
    }
  }
  private func recover(_ pending: Entry) throws {
    var entry = pending
    for display in entry.displays {
      let url = try store.file(entry.assigned(to: display)?.digest)
      guard desktop.matches(url, display) == true else { continue }
      if entry.results[display.id] != .unchanged { entry.results[display.id] = .updated }
    }
    if entry.results.values.contains(.updated) { try commit(entry) }
    try library.finishPending()
  }
  private func commit(_ record: Entry) throws {
    var entry = record
    if let first = record.appliedPhotos.first { entry.photo = first }
    var list = history
    if entry.trigger == "回看" {
      try library.save(entry, key: "current")
      current = entry
      return
    }
    if let index = list.firstIndex(where: { $0.id == entry.id }) {
      list[index] = entry
    } else {
      list.append(entry)
    }
    try library.saveMonth(list, date: entry.date)
    try library.save(entry, key: "current")
    history = list
    current = entry
  }
  func restorePreview() {
    preview = nil
    guard let shown = photo else { return }
    Task {
      let data = await thumbnail(shown)
      if photo?.digest == shown.digest { preview = data }
    }
  }
  func thumbnail(_ photo: Photo) async -> Data? {
    if !migrating, let key = photo.previewKey,
      let data = try? await store.cached(key, folder: prefs.cache)
    {
      return data
    }
    return try? await store.load(photo).preview
  }
  func move(_ delta: Int) {
    if let position, history.indices.contains(position + delta) {
      rotate(entry: history[position + delta])
    } else if delta > 0 {
      rotate()
    }
  }
  func retryFailed() {
    guard let partial else { return }
    rotate(entry: partial, retrying: true)
  }
  func rotate(
    selected: Photo? = nil, entry: Entry? = nil, retrying: Bool = false,
    automatic: Bool = false, attempt: Int = 0
  ) {
    guard !busy, !blocked, !migrating, ready else { return }
    guard !automatic || (scheduler.started && !scheduler.paused && scheduler.frequency != .manual)
    else { return }
    let displays = retrying ? entry?.failed ?? [] : screens
    guard !displays.isEmpty else {
      message = Problem.offline.rawValue
      return
    }
    if !automatic { retry?.cancel() }
    connection?.cancel()
    connection = nil
    busy = true
    message = ""
    let prefs = activePrefs
    let started = Date()
    request = Task { [self] in
      defer {
        writing = false
        busy = false
        request = nil
        checkTime()
        refreshStorage()
        log.info("完成请求，耗时 \(Date().timeIntervalSince(started),privacy:.public) 秒")
      }
      do {
        let plan = try await coordinator.plan(
          prefs: prefs, displays: displays, current: current, history: history, selected: selected,
          entry: entry, retrying: retrying)
        try Task.checkCancellation()
        guard retrying || screens == displays, let first = displays.first,
          let selection = plan[first.id]
        else { throw Problem.offline }
        let files = plan.mapValues(\.file)
        var record =
          entry
          ?? Entry(photo: selection.photo, trigger: automatic ? "计划" : "手动", displays: displays)
        if !retrying {
          if entry != nil { record.trigger = "回看" }
          record.photo = selection.photo
          record.displays = displays
          record.results = [:]
          record.byDisplay =
            prefs.target == .independent && displays.count > 1 ? plan.mapValues(\.photo) : nil
        }
        for display in displays {
          if let url = files[display.id], desktop.matches(url, display) == true {
            record.results[display.id] = .unchanged
          }
        }
        try library.save(record, key: "pending")
        writing = true
        let results = await desktop.apply(files, to: displays)
        record.results.merge(results) { _, new in new }
        do {
          if results.values.contains(.updated) || results.values.contains(.submitted)
            || (current == nil && results.values.contains(.unchanged))
          {
            try commit(record)
            if let displayed, let updated = plan[displayed.id] {
              preview = updated.preview
            } else {
              restorePreview()
            }
            scheduler.started = true
            if !automatic && !retrying || scheduler.next == nil {
              scheduler.reset(now: Date(), ready: ready)
            }
          }
          try library.finishPending()
        } catch {
          block(error)
          return
        }
        partial = record.failed.isEmpty ? nil : record
        let status = record.displays.filter {
          record.results[$0.id] != .updated && record.results[$0.id] != .unchanged
        }.map {
          $0.name + "：" + (record.results[$0.id]?.rawValue ?? "未确认")
        }.joined(separator: "，")
        message = [status, plan.values.compactMap(\.message).first].compactMap { $0 }.filter {
          !$0.isEmpty
        }.joined(separator: "\n")
      } catch {
        if Task.isCancelled { return }
        log.error("请求失败：\(String(describing:type(of:error)),privacy:.public)")
        message = error.localizedDescription + " 当前壁纸不变。"
        let transient =
          (error as? Problem == .network)
          || (error as? URLError).map {
            [.timedOut, .notConnectedToInternet, .networkConnectionLost].contains($0.code)
          } == true
        if automatic, transient, attempt < 2, let next = scheduler.next {
          if (error as? URLError)?.code == .notConnectedToInternet {
            awaitConnection(until: next)
            return
          }
          let delay = Double(attempt == 0 ? 30 : 120) + Double.random(in: 0...3)
          guard Date().addingTimeInterval(delay) < next else { return }
          retry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self, self.scheduler.next == next, Date() < next else { return }
            self.rotate(automatic: true, attempt: attempt + 1)
          }
        }
      }
    }
  }

  func toggleFavorite(_ photo: Photo) {
    var updated = favorites
    if updated.contains(where: { $0.photo.id == photo.id }) {
      updated.removeAll { $0.photo.id == photo.id }
    } else {
      updated.insert(Favorite(photo: photo), at: 0)
    }
    do {
      try library.save(updated, key: "favorites")
      favorites = updated
    } catch { message = error.localizedDescription }
  }
  func refreshStorage() {
    Task {
      do { assets = try await store.originals() } catch {
        storageMessage = error.localizedDescription
      }
      do { cacheSize = try await store.cacheSize(prefs.cache) } catch {
        cacheSize = 0
        storageMessage = "缓存目录不可用，请重新授权或恢复默认。"
      }
    }
  }
  func migrate(_ folder: Folder?, startEmpty: Bool) {
    guard !migrating, !busy else { return }
    let old = prefs.cache
    migrating = true
    Task {
      defer {
        migrating = false
        refreshStorage()
        checkTime()
      }
      do {
        try await store.migrate(from: old, to: folder, startEmpty: startEmpty)
        prefs.cache = folder
        persist()
        guard !blocked else { return }
        storageMessage = "缓存位置已更新。"
        if !startEmpty {
          do { try await store.clear(old) } catch { storageMessage = "已迁移，旧缓存未能完全清理。" }
        }
      } catch { storageMessage = "迁移失败，保留原位置。" + error.localizedDescription }
    }
  }
  func clearCache() {
    Task {
      do {
        try await store.clear(prefs.cache)
        storageMessage = "已清理缓存，保留原图与导出文件。"
        refreshStorage()
      } catch { storageMessage = error.localizedDescription }
    }
  }
  func export(_ photo: Photo, to destination: URL? = nil) async throws {
    try await store.export(
      photo, directory: destination == nil ? prefs.export : nil, destination: destination)
  }
  func remove(_ asset: Asset) {
    guard !busy, canRemove(asset) else { return }
    Task {
      do {
        try await store.remove(asset)
        refreshStorage()
      } catch { storageMessage = error.localizedDescription }
    }
  }
  func canRemove(_ asset: Asset) -> Bool {
    guard current?.appliedPhotos.contains(where: { $0.digest == asset.id }) != true else {
      return false
    }
    return !NSScreen.screens.contains {
      NSWorkspace.shared.desktopImageURL(for: $0)?.resolvingSymlinksInPath()
        == asset.url.resolvingSymlinksInPath()
    }
  }
}
