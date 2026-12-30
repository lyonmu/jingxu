import Foundation
import Testing

@testable import Jingxu

@Test func slotsAndWake() throws {
  let t = Date(timeIntervalSince1970: 1_700_000_000)
  var s = RotationScheduler()
  s.reset(now: t, ready: true)
  #expect(s.next == nil)
  s.started = true
  for (frequency, count) in zip(Frequency.allCases, [96, 48, 24, 4, 1, 0]) {
    s.frequency = frequency
    s.reset(now: t, ready: true)
    var actual = 0
    for minute in 1...4320 {
      if s.consume(now: t.addingTimeInterval(Double(minute * 60))) { actual += 1 }
    }
    #expect(actual == count * 3)
  }
  s.frequency = .m15
  s.reset(now: t, ready: true)
  let wake = t.addingTimeInterval(68 * 60)
  let wakeHandled = s.consume(now: wake)
  #expect(wakeHandled)
  let duplicateIgnored = !s.consume(now: wake)
  #expect(duplicateIgnored)
  #expect(s.next == t.addingTimeInterval(75 * 60))
  s.paused = true
  s.reset(now: wake, ready: true)
  let restored = try JSONDecoder().decode(RotationScheduler.self, from: JSONEncoder().encode(s))
  #expect(restored.paused && restored.next == nil)
  s.paused = false
  s.reset(now: wake, ready: false)
  #expect(s.next == nil)
  s.reset(now: wake, ready: true)
  #expect(s.next == wake.addingTimeInterval(900))
}

@Test func dailyDST() throws {
  var calendar = Calendar(identifier: .gregorian)
  calendar.timeZone = try #require(TimeZone(identifier: "America/New_York"))
  let spring = try #require(ISO8601DateFormatter().date(from: "2026-03-07T02:30:00-05:00"))
  var s = RotationScheduler()
  s.started = true
  s.frequency = .daily
  s.reset(now: spring, ready: true, calendar: calendar)
  let due = try #require(s.next)
  #expect(calendar.component(.hour, from: due) == 3)
  let handledSpring = s.consume(now: due, calendar: calendar)
  #expect(handledSpring)
  let tomorrow = try #require(s.next)
  #expect(calendar.component(.hour, from: tomorrow) == 2)
  let fall = try #require(ISO8601DateFormatter().date(from: "2026-10-31T01:30:00-04:00"))
  s.reset(now: fall, ready: true, calendar: calendar)
  let firstHour = s.consume(now: fall.addingTimeInterval(86400), calendar: calendar)
  #expect(firstHour)
  let secondIgnored = !s.consume(now: fall.addingTimeInterval(90000), calendar: calendar)
  #expect(secondIgnored)
}
