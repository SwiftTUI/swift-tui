#if canImport(Darwin)
  import Darwin
#elseif canImport(Glibc)
  import Glibc
#elseif canImport(Android)
  import Android
#elseif canImport(Musl)
  import Musl
#elseif canImport(WASILibc)
  import WASILibc
#elseif canImport(ucrt)
  import CRT
#endif

/// A point in calendar time, for the text of logs and the names of files.
///
/// Nothing measures a duration with it: the wall clock can move backwards.
/// ``MonotonicInstant`` is the clock for that.
package struct WallClockInstant: Equatable, Sendable {
  /// Seconds since 1970-01-01T00:00:00Z.
  package var seconds: Int64
  package var milliseconds: Int

  package init(seconds: Int64, milliseconds: Int = 0) {
    self.seconds = seconds
    self.milliseconds = milliseconds
  }

  package static func now() -> WallClockInstant {
    #if canImport(ucrt)
      return WallClockInstant(seconds: Int64(unsafe _time64(nil)))
    #else
      var now = timespec()
      #if canImport(WASILibc)
        // Swift cannot import this libc's macro `CLOCK_REALTIME`.
        let isRead = unsafe timespec_get(&now, TIME_UTC) == TIME_UTC
      #else
        let isRead = unsafe clock_gettime(CLOCK_REALTIME, &now) == 0
      #endif
      guard isRead else { return WallClockInstant(seconds: 0) }
      return WallClockInstant(
        seconds: Int64(now.tv_sec), milliseconds: Int(now.tv_nsec) / 1_000_000)
    #endif
  }

  /// `2026-12-11T19:36:42.007Z`.
  package var timestamp: String {
    let parts = components
    return "\(Self.pad(parts.year, 4))-\(Self.pad(parts.month, 2))-\(Self.pad(parts.day, 2))"
      + "T\(Self.pad(parts.hour, 2)):\(Self.pad(parts.minute, 2)):\(Self.pad(parts.second, 2))"
      + ".\(Self.pad(milliseconds, 3))Z"
  }

  /// `20261211T193642Z`: the ISO 8601 form that holds no character a file
  /// name cannot. Names in this form sort by time.
  package var fileNameStamp: String {
    let parts = components
    return Self.pad(parts.year, 4) + Self.pad(parts.month, 2) + Self.pad(parts.day, 2)
      + "T" + Self.pad(parts.hour, 2) + Self.pad(parts.minute, 2) + Self.pad(parts.second, 2) + "Z"
  }

  private var components: (year: Int, month: Int, day: Int, hour: Int, minute: Int, second: Int) {
    let secondsPerDay: Int64 = 86_400
    let dayNumber = Int((Double(seconds) / Double(secondsPerDay)).rounded(.down))
    let secondOfDay = Int(seconds - Int64(dayNumber) * secondsPerDay)
    // Howard Hinnant's `civil_from_days`: eras of 400 years, and years that
    // begin on the first of March so that the leap day comes last.
    let shifted = dayNumber + 719_468
    let era = (shifted >= 0 ? shifted : shifted - 146_096) / 146_097
    let dayOfEra = shifted - era * 146_097
    let yearOfEra =
      (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
    let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
    let shiftedMonth = (5 * dayOfYear + 2) / 153
    let day = dayOfYear - (153 * shiftedMonth + 2) / 5 + 1
    let month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9
    let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
    return (
      year, month, day, secondOfDay / 3_600, secondOfDay / 60 % 60, secondOfDay % 60
    )
  }

  private static func pad(_ value: Int, _ width: Int) -> String {
    let digits = String(value)
    return String(repeating: "0", count: max(0, width - digits.utf8.count)) + digits
  }
}
