// Add-ons/ActionUIChat/Sources/Core/ChatDates+GLib.swift
/*
 The dates in a chat on Linux: GLib's, in the user's language and time zone, as ActionUI writes every other date there
 (ActionUIAdwaita/Sources/Formatting/DateFormatting+GLib.swift). Without a host's dates ChatView writes them in UTC.
*/

#if os(Linux)

import CAdwaita
import ChatView
import FoundationEssentials

extension ChatDateHost {
    /// ChatSearch asks on the thread it is called from. GLib's date functions may be called from any.
    static let gLib = ChatDateHost(
        text: { date, showsDate, showsTime in
            let format = [showsDate ? "%x" : nil, showsTime ? "%R" : nil].compactMap { $0 }.joined(separator: " ")
            return withLocalTime(of: date) { local in
                guard let text = g_date_time_format(local, format) else {
                    return ""
                }
                defer { g_free(text) }
                return String(cString: text)
            } ?? ""
        },
        secondsFromGMT: { date in
            withLocalTime(of: date) { Int(g_date_time_get_utc_offset($0) / 1_000_000) } ?? 0
        }
    )

    /// None for a date that GLib does not have, after the year 9999.
    private static func withLocalTime<Result>(of date: Date, _ use: (OpaquePointer) -> Result) -> Result? {
        guard let seconds = gint64(exactly: date.timeIntervalSince1970.rounded(.down)),
              let local = g_date_time_new_from_unix_local(seconds) else {
            return nil
        }
        defer { g_date_time_unref(local) }
        return use(local)
    }
}

#endif
