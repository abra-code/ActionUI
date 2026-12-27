// Add-ons/ActionUIChat/Sources/Core/ChatDates+Windows.swift
/*
 The dates in a chat on Windows: Windows' short date and time in the user's formats and time zone (Settings, Time &
 language). Without a host's dates ChatView writes them in UTC.
*/

#if os(Windows)

import ChatView
import FoundationEssentials
import WinSDK

extension ChatDateHost {
    /// ChatSearch asks on the thread it is called from. These functions of Windows may be called from any.
    static let windows = ChatDateHost(
        text: { date, showsDate, showsTime in
            guard var local = localTime(of: date)?.time else {
                return ""
            }
            var parts: [String] = []
            if showsDate, let text = text({ GetDateFormatEx(nil, DWORD(DATE_SHORTDATE), &local, nil, $0, $1, nil) }) {
                parts.append(text)
            }
            if showsTime, let text = text({ GetTimeFormatEx(nil, DWORD(TIME_NOSECONDS), &local, nil, $0, $1) }) {
                parts.append(text)
            }
            return parts.joined(separator: " ")
        },
        secondsFromGMT: { localTime(of: $0)?.offset ?? 0 }
    )

    /// From 1601, where Windows' count of time begins, to 1970.
    private static let secondsTo1970 = 11_644_473_600.0

    /// The date on the user's clock, and how many seconds that is ahead of UTC, by the rules of that year. None for a date
    /// that Windows does not have, before 1601 or after the year 30827.
    private static func localTime(of date: Date) -> (time: SYSTEMTIME, offset: Int)? {
        let seconds = date.timeIntervalSince1970.rounded(.down) + secondsTo1970
        guard seconds >= 0, seconds < 922_000_000_000 else {   // not for NaN either
            return nil
        }
        let steps = UInt64(seconds) * 10_000_000
        var file = FILETIME(dwLowDateTime: DWORD(truncatingIfNeeded: steps), dwHighDateTime: DWORD(truncatingIfNeeded: steps >> 32))
        var utc = SYSTEMTIME()
        var local = SYSTEMTIME()
        var localFile = FILETIME()
        guard FileTimeToSystemTime(&file, &utc), SystemTimeToTzSpecificLocalTimeEx(nil, &utc, &local),
              SystemTimeToFileTime(&local, &localFile) else {
            return nil
        }
        let localSteps = UInt64(localFile.dwHighDateTime) << 32 | UInt64(localFile.dwLowDateTime)
        return (local, Int((Int64(localSteps) - Int64(steps)) / 10_000_000))
    }

    /// What one of Windows' format functions writes: asked for the length first, and then for the text.
    private static func text(_ format: (UnsafeMutablePointer<WCHAR>?, Int32) -> Int32) -> String? {
        let length = format(nil, 0)
        guard length > 0 else {
            return nil
        }
        var buffer = [WCHAR](repeating: 0, count: Int(length))
        guard format(&buffer, length) > 0 else {
            return nil
        }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
    }
}

#endif
