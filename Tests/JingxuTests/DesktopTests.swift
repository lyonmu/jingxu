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
