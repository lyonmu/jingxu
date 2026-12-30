import Foundation

enum Frequency: String, Codable, CaseIterable, Sendable {
  case m15 = "每 15 分钟"
  case m30 = "每 30 分钟"
  case h1 = "每小时"
  case h6 = "每 6 小时"
  case daily = "每天"
  case manual = "手动"
  var interval: TimeInterval? {
    switch self {
    case .m15: 900
    case .m30: 1800
    case .h1: 3600
    case .h6: 21600
    case .daily, .manual: nil
    }
  }
}

struct RotationScheduler: Codable, Sendable {
  var frequency: Frequency = .h1
  var paused = false
  var started = false
  private(set) var next: Date?
  private(set) var handled: Date?
  private var clock: DateComponents?
  private var zone: String?

  mutating func reset(now: Date, ready: Bool, calendar: Calendar = .current) {
    next = nil
    guard started, ready, !paused, frequency != .manual else { return }
    if let seconds = frequency.interval {
      next = now.addingTimeInterval(seconds)
    } else {
      clock = calendar.dateComponents([.hour, .minute, .second], from: now)
      zone = calendar.timeZone.identifier
      next = daily(after: now, calendar: calendar)
    }
  }
  private func daily(after time: Date, calendar: Calendar) -> Date? {
    guard let clock,
      let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: time))
    else { return nil }
    return calendar.nextDate(
      after: midnight.addingTimeInterval(-1), matching: clock, matchingPolicy: .nextTime,
      repeatedTimePolicy: .first)
  }
  mutating func timeZoneChanged(now: Date, calendar: Calendar = .current) {
    guard frequency == .daily, next != nil, let clock, zone != calendar.timeZone.identifier else {
      return
    }
    zone = calendar.timeZone.identifier
    next = calendar.nextDate(
      after: now, matching: clock, matchingPolicy: .nextTime, repeatedTimePolicy: .first)
  }
  mutating func consume(now: Date, calendar: Calendar = .current) -> Bool {
    guard let slot = next, slot <= now, !paused, started, frequency != .manual else { return false }
    handled = slot
    if let seconds = frequency.interval {
      next = slot.addingTimeInterval((floor(now.timeIntervalSince(slot) / seconds) + 1) * seconds)
    } else {
      next = daily(after: now, calendar: calendar)
    }
    return true
  }
}
