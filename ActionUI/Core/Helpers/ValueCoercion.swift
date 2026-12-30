// Core/Helpers/ValueCoercion.swift
/*
 Brings a value parsed from JSON text to the type an element stores. JSON has one kind of number,
 and JSONValue gives an integral one as an Int, so a Slider (Double) set to 5 receives an Int that
 a renderer's `as? Double` would refuse. Foundation's NSNumber used to hide this by bridging to
 every numeric type. A JSON array likewise arrives as [Any], whatever is in it.
*/

enum ValueCoercion {
    /// `value` as `valueType` when it is a number of another type, converted as Swift converts it
    /// (an Int beyond 2^53, or a Double to Float, rounds to the nearest value):
    /// - Double: from an Int or a Float.
    /// - Int: from a Double with no fractional part that fits.
    /// - Float: from an Int or a Double.
    /// - Bool: from the numbers 0 and 1 (Int or Double), as an NSNumber bridged to Bool, so a host
    ///   that turns a Toggle on with JSON 1 keeps working.
    /// - [Int], [Double], [String] and [[String]]: from an untyped array whose elements all have or
    ///   convert to the element type, so a host that sends JSON can set NavigationStack's
    ///   "navigationPath" ([Int]). An array with another element in it stays as it is.
    /// An optional `valueType` (ProgressView stores `Double?`) is treated as its wrapped type.
    /// Everything else, including a value that already has the type, comes back unchanged. The
    /// numeric types are tested exactly, so on Apple an NSNumber is left to bridge as before.
    static func coerce(_ value: Any, to valueType: Any.Type) -> Any {
        let kind = type(of: value)
        if valueType == Double.self || valueType == Double?.self {
            if kind == Int.self, let number = value as? Int {
                return Double(number)
            }
            if kind == Float.self, let number = value as? Float {
                return Double(number)
            }
        } else if valueType == Int.self || valueType == Int?.self {
            if kind == Double.self, let number = value as? Double, let exact = Int(exactly: number) {
                return exact
            }
        } else if valueType == Float.self || valueType == Float?.self {
            if kind == Int.self, let number = value as? Int {
                return Float(number)
            }
            if kind == Double.self, let number = value as? Double {
                return Float(number)
            }
        } else if valueType == Bool.self || valueType == Bool?.self {
            if kind == Int.self, let number = value as? Int, number == 0 || number == 1 {
                return number == 1
            }
            if kind == Double.self, let number = value as? Double, number == 0 || number == 1 {
                return number == 1
            }
        } else if valueType == [Int].self {
            return array(value, of: Int.self) ?? value
        } else if valueType == [Double].self {
            return array(value, of: Double.self) ?? value
        } else if valueType == [String].self {
            return array(value, of: String.self) ?? value
        } else if valueType == [[String]].self {
            return array(value, of: [String].self) ?? value
        }
        return value
    }

    /// `value` as an array of `Element`, or nil when it is no array or an element does not convert.
    /// The elements' types are tested exactly, as above: `as?` alone would read a bridged Bool as
    /// an Int.
    private static func array<Element>(_ value: Any, of elementType: Element.Type) -> [Element]? {
        guard let elements = value as? [Any] else { return nil }
        var converted: [Element] = []
        converted.reserveCapacity(elements.count)
        for element in elements {
            let candidate = coerce(element, to: elementType)
            guard type(of: candidate) == elementType, let typed = candidate as? Element else { return nil }
            converted.append(typed)
        }
        return converted
    }
}
