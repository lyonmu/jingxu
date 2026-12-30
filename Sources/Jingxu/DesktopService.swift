import AppKit

struct Display: Codable, Identifiable, Equatable, Sendable {
  let id: String
  let name: String
  let width, height: Int
}

enum DisplayMode: String, Codable, CaseIterable, Sendable {
  case independent, shared
  var label: String { self == .independent ? "多屏壁纸独立" : "多屏壁纸一致" }

  init(from decoder: Decoder) throws {
    let value = try decoder.singleValueContainer().decode(String.self)
    // 旧版保存的是主屏、全部或 UUID，升级后统一采用新的独立模式。
    self = Self(rawValue: value) ?? .independent
  }
}

enum Outcome: String, Codable, Sendable {
  case updated = "已更新"
  case unchanged = "已相同"
  case offline = "已断开"
  case failed = "未更新"
  case pending = "待确认"  // 兼容旧版历史记录
  case submitted = "已提交，系统回读延迟"

  var accepted: Bool { self == .updated || self == .submitted || self == .unchanged }
}

@MainActor
struct DesktopService {
  var matches: (URL, Display) -> Bool?
  var write: (URL, Display) throws -> Void

  var readbackDelays: [Duration] = [
    .milliseconds(200), .milliseconds(500), .seconds(1), .seconds(2),
  ]

  static func describe(_ screen: NSScreen) -> Display? {
    guard
      let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
      let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue()
    else { return nil }
    let size = screen.convertRectToBacking(screen.frame).size
    return Display(
      id: CFUUIDCreateString(nil, uuid) as String, name: screen.localizedName,
      width: Int(size.width), height: Int(size.height))
  }

  static var displays: [Display] { NSScreen.screens.compactMap(describe) }
  static func screen(_ display: Display) -> NSScreen? {
    NSScreen.screens.first { describe($0) == display }
  }
  static let live = DesktopService(
    matches: { url, display in
      guard let screen = screen(display) else { return nil }
      let workspace = NSWorkspace.shared
      let settings = workspace.desktopImageOptions(for: screen)
      return workspace.desktopImageURL(for: screen)?.resolvingSymlinksInPath().path
        == url.resolvingSymlinksInPath().path
        && (settings?[.imageScaling] as? NSNumber)?.uintValue
          == NSImageScaling.scaleProportionallyUpOrDown.rawValue
        && settings?[.allowClipping] as? Bool == true
    },
    write: { url, display in
      guard let screen = screen(display) else { throw CocoaError(.fileNoSuchFile) }
      try NSWorkspace.shared.setDesktopImageURL(
        url, for: screen,
        options: [
          .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue, .allowClipping: true,
        ])
    })

  func apply(_ files: [String: URL], to displays: [Display]) async -> [String: Outcome] {
    var results: [String: Outcome] = [:]
    for display in displays {
      guard let file = files[display.id] else {
        results[display.id] = .failed
        continue
      }
      guard let same = matches(file, display) else {
        results[display.id] = .offline
        continue
      }
      if same {
        results[display.id] = .unchanged
        continue
      }
      do {
        try write(file, display)
        results[display.id] = matches(file, display) == true ? .updated : .submitted
      } catch { results[display.id] = .failed }
    }
    // NSWorkspace 可能在桌面已切换后仍返回旧值。只复查，不重复写入。
    for delay in readbackDelays {
      guard results.values.contains(.submitted) else { break }
      try? await Task.sleep(for: delay)
      for display in displays
      where results[display.id] == .submitted {
        guard let file = files[display.id], matches(file, display) == true else { continue }
        results[display.id] = .updated
      }
    }
    return results
  }
}
