import Foundation
import Testing

@testable import Jingxu

@MainActor @Test func screenResults() async {
  let screens = ["a", "b", "c"].map { Display(id: $0, name: $0, width: 100, height: 90) }
  #expect(Display.targets("missing", in: screens).isEmpty)
  #expect(Display.targets("main", in: screens) == [screens[0]])
  var written = Set<String>()
  let desktop = DesktopService(
    matches: { _, d in d.id == "c" ? nil : written.contains(d.id) },
    write: { _, d in
      if d.id == "b" { throw CocoaError(.fileWriteUnknown) }
      written.insert(d.id)
    })
  let file = URL(fileURLWithPath: "/example.jpg")
  let result = await desktop.apply(file, to: screens)
  #expect(result == ["a": .updated, "b": .failed, "c": .offline])
  let repeated = await desktop.apply(file, to: screens)
  #expect(repeated["a"] == .unchanged)
  #expect(written == ["a"])
}

@MainActor @Test func readbackCanLagBehindWrite() async {
  let display = Display(id: "one", name: "screen", width: 100, height: 100)
  var reads = 0
  var writes = 0
  let service = DesktopService(
    matches: { _, _ in
      reads += 1
      return reads >= 5
    }, write: { _, _ in writes += 1 }, readbackDelays: [.zero, .zero, .zero])
  let outcome = await service.apply(URL(fileURLWithPath: "/example.jpg"), to: [display])
  #expect(outcome["one"] == .updated)
  #expect(writes == 1 && reads == 5)
}
