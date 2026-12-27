// ActionUI - SwiftUI component library
// Copyright (c) 2025-2026 Tomasz Kukielka
//
// Licensed under the PolyForm Small Business License 1.0.0
// https://polyformproject.org/licenses/small-business/1.0.0

// DelimitedText.swift - reads CSV and TSV as a table.

public enum DelimitedText {
    /// At most this many columns make a table.
    public static let maxColumns = 200

    /// `text` as CSV or TSV (RFC 4180 quoting: a quoted field may hold the delimiter, line breaks
    /// and doubled quotes): the first record is the header. nil when it is not a table to show:
    /// an unclosed quote, no records, a record wider than the header, more than `maxRows` rows or
    /// `maxColumns` columns. Shorter records are padded with empty cells.
    public static func table(_ text: String, delimiter: UInt8, maxRows: Int) -> (columns: [String], rows: [[String]])? {
        let quote = UInt8(ascii: "\""), newline = UInt8(ascii: "\n"), carriageReturn = UInt8(ascii: "\r")
        var records: [[String]] = []
        var record: [String] = []
        var field: [UInt8] = []
        var inQuotes = false
        var fieldStarted = false
        var bytes = Array(text.utf8)
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes.removeFirst(3) }
        var index = 0
        func endField() {
            record.append(String(decoding: field, as: UTF8.self))
            field.removeAll(keepingCapacity: true)
            fieldStarted = false
        }
        func endRecord() -> Bool {
            endField()
            // A line with nothing on it is not a record.
            if !(record.count == 1 && record[0].isEmpty) { records.append(record) }
            record.removeAll(keepingCapacity: true)
            return records.count <= maxRows + 1
        }
        while index < bytes.count {
            let byte = bytes[index]
            if inQuotes {
                if byte == quote {
                    if index + 1 < bytes.count, bytes[index + 1] == quote {
                        field.append(quote)
                        index += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(byte)
                }
            } else if byte == quote, !fieldStarted, field.isEmpty {
                inQuotes = true
                fieldStarted = true
            } else if byte == delimiter {
                endField()
            } else if byte == newline || byte == carriageReturn {
                if byte == carriageReturn, index + 1 < bytes.count, bytes[index + 1] == newline { index += 1 }
                guard endRecord() else { return nil }
            } else {
                field.append(byte)
                fieldStarted = true
            }
            index += 1
        }
        guard !inQuotes else { return nil }
        if fieldStarted || !field.isEmpty || !record.isEmpty {
            guard endRecord() else { return nil }
        }
        guard let header = records.first, header.count <= maxColumns else { return nil }
        var rows: [[String]] = []
        rows.reserveCapacity(records.count - 1)
        for record in records.dropFirst() {
            guard record.count <= header.count else { return nil }
            rows.append(record + Array(repeating: "", count: header.count - record.count))
        }
        let columns = header.enumerated().map { $1.isEmpty ? "Column \($0 + 1)" : $1 }
        return (columns, rows)
    }
}
