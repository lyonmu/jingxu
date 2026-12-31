import SwiftUI
import XCTest

@testable import Jingxu

final class InterfaceTests: XCTestCase {
  @MainActor func testPanelAndSettings() throws {
    _ = NSApplication.shared
    let id = UUID().uuidString
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(id)
    let defaults = try XCTUnwrap(UserDefaults(suiteName: id))
    defer {
      defaults.removePersistentDomain(forName: id)
      try? FileManager.default.removeItem(at: root)
    }
    let model = AppModel(
      defaults: defaults, root: root,
      displays: [Display(id: "one", name: "内建", width: 1920, height: 1080)])
    let second = Display(id: "two", name: "外接显示器", width: 2560, height: 1600)
    let displays = model.screens + [second]
    let first = Photo(
      id: "1", source: .local, title: "山间晨光与海岸线的长标题测试.jpg", width: 3000, height: 2000)
    let other = Photo(id: "2", source: .local, title: "林间暮色.jpg", width: 3000, height: 2000)
    let entry = Entry(
      photo: first, trigger: "手动", displays: displays, results: ["one": .updated, "two": .updated],
      byDisplay: ["one": first, "two": other])
    let library = LibraryStore(root: root)
    try library.save(entry, key: "current")
    try library.saveMonth([entry], date: entry.date)
    try library.save([Favorite(photo: first)], key: "favorites")
    let running = AppModel(defaults: defaults, root: root, displays: displays)
    running.frequency(.m15)
    running.message = "内建视网膜显示器：已提交，系统回读延迟"
    for mode in [ColorScheme.light, .dark] {
      try render(
        Panel(model: running), name: "Running", size: NSSize(width: 344, height: 560), mode: mode)
      try render(
        Panel(model: model), name: "Panel", size: NSSize(width: 344, height: 504), mode: mode)
      let size = NSSize(width: 344, height: 560)
      for page in PanelPage.allCases {
        try render(
          Panel(model: model, settingsEntry: SettingsNavigation(page: page)),
          name: page.rawValue, size: size, mode: mode)
      }
      let asset = Asset(id: "sample", size: 1024, url: root.appendingPathComponent("sample.jpg"))
      running.assets = [asset]
      for page in GalleryPage.allCases {
        var navigation = SettingsNavigation(page: .gallery, gallery: page)
        try render(
          Panel(model: running, settingsEntry: navigation), name: page.rawValue, size: size,
          mode: mode)
        navigation.selection = page == .originals ? .original(asset, nil) : .photo(first)
        try render(
          Panel(model: running, settingsEntry: navigation), name: page.rawValue + "详情", size: size,
          mode: mode)
      }
    }
    XCTAssertNil(model.scheduler.next)
    XCTAssertTrue(model.history.isEmpty)
    model.toggleFavorite(first)
    try checkGalleryBack(model: model)
  }

  @MainActor private func checkGalleryBack(model: AppModel) throws {
    let navigation = SettingsNavigation(page: .gallery, gallery: .favorites)
    let view = NSHostingView(rootView: Panel(model: model, settingsEntry: navigation).jingxuStyle())
    let home = NSHostingView(rootView: Panel(model: model).jingxuStyle())
    let size = view.fittingSize
    let window = NSWindow(
      contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered,
      defer: false)
    window.contentView = view
    window.alphaValue = 0
    window.orderBack(nil)
    defer { window.orderOut(nil) }
    RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    view.layoutSubtreeIfNeeded()
    func click(x: CGFloat, y: CGFloat) throws {
      for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
        let event = try XCTUnwrap(
          NSEvent.mouseEvent(
            with: type, location: NSPoint(x: x, y: size.height - y), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        window.sendEvent(event)
      }
      RunLoop.main.run(until: Date().addingTimeInterval(0.05))
      view.layoutSubtreeIfNeeded()
    }
    try click(x: 90, y: 200)  // 首张收藏
    try click(x: 40, y: 30)  // 返回列表
    XCTAssertEqual(view.fittingSize, size)
    try click(x: 40, y: 30)  // 返回首页
    XCTAssertEqual(view.fittingSize, home.fittingSize)
    XCTAssertNil(model.current)
    XCTAssertNil(model.scheduler.next)
  }
  @MainActor private func render<V: View>(
    _ content: V, name: String, size: NSSize, mode: ColorScheme
  ) throws {
    let view = NSHostingView(
      rootView: content.frame(width: size.width, height: size.height).jingxuStyle().environment(
        \.colorScheme, mode))
    view.appearance = NSAppearance(named: mode == .dark ? .darkAqua : .aqua)
    view.frame = NSRect(origin: .zero, size: size)
    view.layoutSubtreeIfNeeded()
    let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
    view.cacheDisplay(in: view.bounds, to: bitmap)
    XCTAssertGreaterThanOrEqual(bitmap.pixelsWide, Int(size.width))
    if name == "Panel" {
      let pixel = try XCTUnwrap(
        bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 4)?.usingColorSpace(.sRGB))
      XCTAssertGreaterThan(pixel.alphaComponent, 0.95)
      XCTAssertGreaterThan(pixel.redComponent, 0.1)
      if mode == .light {
        XCTAssertGreaterThan(pixel.redComponent, pixel.blueComponent)
      } else {
        XCTAssertGreaterThan(pixel.blueComponent, pixel.redComponent)
      }
    }
    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
    XCTAssertGreaterThan(data.count, 2000)
    if let folder = ProcessInfo.processInfo.environment["JINGXU_SNAPSHOTS"] {
      try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(mode).png"))
    }
  }
}
