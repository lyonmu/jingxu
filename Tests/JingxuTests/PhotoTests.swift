import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import Jingxu

func sampleJPEG(shade: CGFloat = 0) throws -> Data {
  let buffer = NSMutableData()
  let context = try #require(
    CGContext(
      data: nil, width: 48, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
  context.setFillColor(gray: shade, alpha: 1)
  context.fill(CGRect(x: 0, y: 0, width: 48, height: 32))
  let dest = try #require(
    CGImageDestinationCreateWithData(buffer, UTType.jpeg.identifier as CFString, 1, nil))
  CGImageDestinationAddImage(dest, try #require(context.makeImage()), nil)
  #expect(CGImageDestinationFinalize(dest))
  return buffer as Data
}
@Test func localFiles() throws {
  let fm = FileManager.default
  let dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
  try fm.createDirectory(at: dir, withIntermediateDirectories: true)
  defer { try? fm.removeItem(at: dir) }
  let file = dir.appendingPathComponent("a.JPG")
  let data = try sampleJPEG()
  try data.write(to: file)
  try data.write(to: dir.appendingPathComponent(".hidden.jpg"))
  try fm.createSymbolicLink(at: dir.appendingPathComponent("b.jpg"), withDestinationURL: file)
  try fm.createDirectory(
    at: dir.appendingPathComponent("fake.jpg"), withIntermediateDirectories: false)
  #expect(try LocalPhotoSource.files(dir).map(\.lastPathComponent) == ["a.JPG"])
  let jpeg = try JPEG(JPEG.read(file))
  #expect(jpeg.width == 48 && jpeg.height == 32)
  #expect(throws: Problem.invalid) { try JPEG(data.dropLast(2)) }
  #expect(throws: Problem.invalid) { try JPEG(JPEG.read(dir.appendingPathComponent("b.jpg"))) }
}
@Test func sourceSwitches() throws {
  for mask in 0..<8 {
    var p = Preferences()
    p.sources = Set(
      Source.allCases.enumerated().compactMap { mask & (1 << $0.offset) != 0 ? $0.element : nil })
    let saved = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(p))
    #expect(saved.sources == p.sources)
    #expect(Set(saved.ready) == p.sources.subtracting([.local]))
  }
}
