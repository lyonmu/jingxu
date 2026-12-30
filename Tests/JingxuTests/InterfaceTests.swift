import SwiftUI
import XCTest

@testable import Jingxu

final class InterfaceTests: XCTestCase {
  @MainActor func testPanelAndWindows() throws {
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
    try LibraryStore(root: root).save(entry, key: "current")
    let running = AppModel(defaults: defaults, root: root, displays: displays)
    running.frequency(.m15)
    running.message = "内建视网膜显示器：已提交，系统回读延迟"
    for mode in [ColorScheme.light, .dark] {
      try render(
        Panel(model: running), name: "Running", size: NSSize(width: 344, height: 560), mode: mode)
      try render(
        Panel(model: model), name: "Panel", size: NSSize(width: 344, height: 504), mode: mode)
      for page in PanelPage.allCases {
        try render(
          PreferencesView(model: model, page: page).buttonStyle(ActionStyle()).padding(16),
          name: page.rawValue, size: NSSize(width: 344, height: 500), mode: mode)
      }
      try render(
        TopicsView(model: model), name: "Topics", size: NSSize(width: 520, height: 440), mode: mode)
      try render(
        GalleryView(model: model, page: .history), name: "History",
        size: NSSize(width: 720, height: 510), mode: mode)
    }
    XCTAssertNil(model.scheduler.next)
    XCTAssertTrue(model.history.isEmpty)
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
