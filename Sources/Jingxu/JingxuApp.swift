import SwiftUI

@main
struct JingxuApp: App {
  @StateObject private var model = AppModel()
  var body: some Scene {
    MenuBarExtra {
      Panel(model: model).jingxuStyle()
    } label: {
      Label(
        "景序，" + model.nextText, systemImage: model.scheduler.paused ? "pause.rectangle" : "photo"
      )
      .help("景序，" + model.nextText)
    }.menuBarExtraStyle(.window)
  }
}

enum Palette {
  static func color(_ light: Int, _ dark: Int) -> Color {
    Color(
      nsColor: NSColor(name: nil) { appearance in
        let rgb = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        return NSColor(
          srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat((rgb >> 8) & 255) / 255,
          blue: CGFloat(rgb & 255) / 255, alpha: 1)
      })
  }
  static let surface = color(0xFFFDFB, 0x251F35)
  static let text = color(0x362936, 0xF3EDFF)
  static let muted = color(0x715766, 0xC5B9D8)
  static let accent = color(0xA43E59, 0xC5A6FF)
  static let onAccent = color(0xFFFFFF, 0x28163F)
  static let soft = color(0xF8EBE8, 0x39304E)
}

extension View {
  func jingxuStyle() -> some View {
    self.font(.system(size: 13)).foregroundStyle(Palette.text).tint(Palette.accent)
      .background(Palette.surface).controlSize(.regular)
  }
}

struct ActionStyle: ButtonStyle {
  var primary = false
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.fontWeight(primary ? .semibold : .regular)
      .padding(.horizontal, 10).frame(minHeight: 30)
      .foregroundStyle(primary ? Palette.onAccent : Palette.text)
      .background(primary ? Palette.accent : Palette.soft, in: RoundedRectangle(cornerRadius: 8))
      .opacity(enabled ? configuration.isPressed ? 0.68 : 1 : 0.45)
      .contentShape(Rectangle())
  }
}

struct Scenery: View {
  var index = 0
  var body: some View {
    Canvas { ctx, size in
      let w = size.width
      let h = size.height
      let sky =
        index == 5 ? Color(red: 0.14, green: 0.10, blue: 0.27) : Palette.color(0xffece2, 0x342956)
      let glow =
        index == 5 ? Color(red: 0.39, green: 0.28, blue: 0.56) : Palette.color(0xffb5a5, 0x9871bb)
      ctx.fill(
        Path(CGRect(origin: .zero, size: size)),
        with: .linearGradient(
          Gradient(colors: [sky, glow, Palette.color(0xffdead, 0xefad9e)]), startPoint: .zero,
          endPoint: CGPoint(x: 0, y: h)))
      if index == 5 {
        for n in 1...28 {
          let point = CGRect(
            x: w * Double(n * 73 % 101) / 101, y: h * Double(n * 43 % 61) / 100, width: 1.3,
            height: 1.3)
          ctx.fill(Path(ellipseIn: point), with: .color(.white))
        }
      }
      let diameter = h * (index == 5 ? 0.12 : 0.29)
      ctx.fill(
        Path(
          ellipseIn: CGRect(
            x: w * (0.68 - Double(index % 3) * 0.16), y: h * 0.18, width: diameter, height: diameter
          )), with: .color(Palette.color(0xfffadd, 0xffddcc)))
      for (layer, color) in [
        Palette.color(0xe79692, 0x8663aa), Palette.color(0xc37484, 0x59447e),
        Palette.color(0x915574, 0x403166), Palette.color(0x653c5d, 0x2e2446),
      ].enumerated() {
        var ridge = Path()
        ridge.move(to: CGPoint(x: 0, y: h))
        for x in 0...12 {
          let offset =
            sin(Double(x * 13 + layer * 9 + index * 17)) * 0.095 + cos(Double(x + layer * 2)) * 0.07
          let y = h * (0.52 + 0.11 * Double(layer) + offset)
          ridge.addLine(to: CGPoint(x: w * Double(x) / 12, y: y))
        }
        ridge.addLine(to: CGPoint(x: w, y: h))
        ridge.closeSubpath()
        ctx.fill(ridge, with: .color(color))
        if index == 2 && layer > 1 {
          for n in 0...14 {
            let x = w * Double(n) / 14
            let y = h * (0.23 + 0.2 * Double(layer - 2) + Double(n * 17 % 7) * 0.045)
            var tree = Path()
            tree.move(to: CGPoint(x: x, y: y))
            tree.addLine(to: CGPoint(x: x - w * 0.1, y: h))
            tree.addLine(to: CGPoint(x: x + w * 0.1, y: h))
            ctx.fill(tree, with: .color(color))
          }
        }
        if index == 4 && layer > 0 {
          for n in 0...8 {
            let height = h * (0.75 - Double(layer) * 0.12 - Double((n + layer) * 37 % 9) * 0.045)
            ctx.fill(
              Path(CGRect(x: w * Double(n) / 9, y: h - height, width: w * 0.108, height: height)),
              with: .color(color))
          }
        }
        if index == 3 && layer == 3 {
          ctx.fill(
            Path(CGRect(x: 0, y: h * 0.6, width: w, height: h * 0.4)),
            with: .color(Palette.color(0x917895, 0x574f86)))
          for n in 0...13 {
            let x = w * Double(n * 53 % 91) / 100
            ctx.fill(
              Path(CGRect(x: x, y: h * (0.63 + Double(n) * 0.025), width: w * 0.14, height: 0.8)),
              with: .color(.white.opacity(0.55)))
          }
        }
      }
    }
    .accessibilityHidden(true)
  }
}

struct Artwork: View {
  let data: Data?
  var display: Display?
  @Environment(\.accessibilityReduceMotion) var reduce
  var body: some View {
    GeometryReader { geo in
      ZStack {
        Palette.soft
        if let data, let image = NSImage(data: data) {
          let ratio =
            display.map { Double($0.width) / Double($0.height) }
            ?? Double(geo.size.width / geo.size.height)
          let width = min(geo.size.width, geo.size.height * ratio)
          Image(nsImage: image).resizable().scaledToFill()
            .frame(width: width, height: width / ratio).clipped().id(data).transition(.opacity)
        } else {
          Scenery()
        }
      }
    }.clipShape(RoundedRectangle(cornerRadius: 12))
      .animation(reduce ? nil : .easeInOut(duration: 0.18), value: data)
  }
}

@MainActor
final class Windows {
  static let shared = Windows()
  private var windows = [String: NSWindow]()
  func show<V: View>(_ title: String, size: NSSize, @ViewBuilder content: () -> V) {
    let window =
      windows[title]
      ?? NSWindow(
        contentRect: NSRect(origin: .zero, size: size),
        styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered,
        defer: false)
    window.title = title
    window.isReleasedWhenClosed = false
    window.contentViewController = NSHostingController(
      rootView: content().frame(minWidth: size.width, minHeight: size.height).jingxuStyle())
    if windows[title] == nil { window.center() }
    windows[title] = window
    NSApp.activate(ignoringOtherApps: true)
    window.makeKeyAndOrderFront(nil)
  }
  func close(_ title: String) { windows[title]?.close() }
}
