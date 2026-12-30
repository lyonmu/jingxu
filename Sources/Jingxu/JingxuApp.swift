import SwiftUI

@main
struct JingxuApp: App {
  var body: some Scene {
    MenuBarExtra("景序", systemImage: "photo") {
      VStack {
        Text("景序").font(.headline)
        ForEach(DesktopService.displays) { screen in
          Text("\(screen.name) · \(screen.width) × \(screen.height)")
        }
        Button("退出") { NSApp.terminate(nil) }
      }.padding().frame(width: 344)
    }.menuBarExtraStyle(.window)
  }
}
