import Foundation

/// `=` results (3.10): a line that ends in `=` and whose left side is only arithmetic
/// (`12 * 3.5 =`, `(4 + 6) / 4 =`, `200 + 15% =`) or a unit conversion (`5 mi in km =`,
/// `30 C in F =`) shows its result after the `=` as ghost text. Nothing here is stored: the
/// editor asks again on every change, so a result never goes stale.
///
/// The parser is bit's own, small and deterministic: numbers, `+ - * / × ÷ ^ %` and
/// parentheses. Never `NSExpression` (its format strings run code).
public enum QuickMath {

    /// What the editor shows after the caret, and what accepting it inserts.
    public struct Suggestion: Sendable, Equatable {
        /// The line up to its `=`: two ignores of the same one mute it.
        public var key: String
        /// The result as shown ("8.05 km").
        public var result: String
        /// What goes in at the caret: the result, with a space first after a bare `=`.
        public var insertion: String
    }

    // MARK: - In the editor

    /// The result to offer with the caret at `caret`: only at the end of a prose line (a
    /// paragraph, list item, task or quote) that ends in `=` or `= ` and whose left side, from
    /// the line start or after its marker, parses whole. Never in code, math, a table, a link,
    /// a URL, a heading, or a line with any word that isn't part of the expression.
    public static func suggestion(text: NSString, document doc: MarkdownDocument, caret: Int,
                                  locale: Locale = .autoupdatingCurrent) -> Suggestion? {
        guard !doc.lines.isEmpty, caret >= 0, caret <= text.length else { return nil }
        let line = doc.lines[doc.lineIndex(containing: caret)]
        guard caret == line.end, !line.style.isTitle else { return nil }
        switch line.style.block {
        case .paragraph, .bullet, .ordered, .task, .quote: break
        default: return nil
        }
        let start = line.start + line.style.contentStart
        guard start < caret else { return nil }
        // Cheap first: this runs on every keystroke.
        let last = text.character(at: caret - 1)
        guard last == 0x3D || last == 0x20 && caret - 2 >= start && text.character(at: caret - 2) == 0x3D else { return nil }
        var content = text.substring(with: NSRange(location: start, length: caret - start))
        let spaced = content.hasSuffix("= ")
        if spaced { content.removeLast() }
        guard content.hasSuffix("=") else { return nil }
        content.removeLast()
        // `a == b`, `x = 1 =`: not a sum.
        guard !content.contains("=") else { return nil }
        guard TypingRules.context(text: text, document: doc, at: caret) == .prose else { return nil }
        // Nothing in it is code, math, a link, a date or a tag (`2*3*4` reads as emphasis: fine,
        // every character still has to parse).
        let left = line.style.contentStart..<(caret - line.start)
        let arithmetic: InlineStyle = [.strong, .emphasis]
        guard !line.style.runs.contains(where: { !$0.style.isSubset(of: arithmetic) && $0.range.overlaps(left) }) else { return nil }
        let expression = content.trimmingCharacters(in: .whitespaces)
        guard !expression.isEmpty, let result = result(of: expression, locale: locale) else { return nil }
        return Suggestion(key: text.substring(with: NSRange(location: line.start, length: caret - line.start)).trimmingCharacters(in: .whitespaces),
                          result: result, insertion: (spaced ? "" : " ") + result)
    }

    // MARK: - Evaluating

    /// The formatted result of `expression` (no `=`), or nil unless all of it parses and it
    /// does something (a bare number has no result).
    public static func result(of expression: String, locale: Locale = .autoupdatingCurrent) -> String? {
        if let (value, unit) = convert(expression, locale: locale) { return format(value, unit: unit, locale: locale) }
        guard let value = evaluate(expression, locale: locale) else { return nil }
        return format(value, unit: nil, locale: locale)
    }

    /// The value of a plain arithmetic expression, or nil (it doesn't parse, divides by zero,
    /// overflows, or has no operator at all).
    public static func evaluate(_ expression: String, locale: Locale = .autoupdatingCurrent) -> Double? {
        guard let tokens = tokenize(expression, locale: locale), !tokens.isEmpty else { return nil }
        var parser = Parser(tokens: tokens)
        guard let value = parser.parse(), parser.operations > 0, value.isFinite else { return nil }
        return value
    }

    /// `5 mi in km`: the value converted and its unit. `in` or `to` between two units of the same
    /// kind; the amount before the first unit may be an expression (`(2 + 3) km in mi`).
    static func convert(_ expression: String, locale: Locale) -> (Double, Dimension)? {
        let words = expression.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\u{A0}" }).map(String.init)
        guard words.count >= 3 else { return nil }
        // The last `in`/`to` with a unit after it (`5 in in cm`: the second `in`).
        guard let k = words.lastIndex(where: { ["in", "to"].contains($0.lowercased()) }), k > 0, k < words.count - 1,
              let target = unit(named: words[(k + 1)...].joined(separator: " ")) else { return nil }
        let left = words[..<k].joined(separator: " ")
        // The amount ends at its last digit, `)` or `%`; the unit is what follows.
        guard let end = left.lastIndex(where: { isDigit($0) || $0 == ")" || $0 == "%" }) else { return nil }
        let amount = String(left[...end])
        let unitName = left[left.index(after: end)...].trimmingCharacters(in: .whitespaces)
        guard !unitName.isEmpty, let source = unit(named: unitName), type(of: source) == type(of: target) else { return nil }
        let value: Double
        if let v = evaluate(amount, locale: locale) {
            value = v
        } else if let tokens = tokenize(amount, locale: locale), tokens.count == 1, case .number(let n) = tokens[0] {
            value = n
        } else if let tokens = tokenize(amount, locale: locale), tokens.count == 2, tokens[0] == .op("-"), case .number(let n) = tokens[1] {
            value = -n   // `-40 C in F`
        } else {
            return nil
        }
        let converted = Measurement(value: value, unit: source).converted(to: target).value
        guard converted.isFinite else { return nil }
        return (converted, target)
    }

    // MARK: - Formatting

    /// Up to 10 significant digits, trailing zeros trimmed, grouped as the locale groups; a
    /// converted amount to 2 decimals (3 significant digits under 1) with its unit's short symbol.
    public static func format(_ value: Double, unit: Dimension?, locale: Locale) -> String {
        let f = NumberFormatter()
        f.locale = locale
        let v = value == 0 ? 0 : value   // no "-0"
        let magnitude = abs(v)
        if magnitude != 0, magnitude >= 1e15 || magnitude < 1e-9 {
            f.numberStyle = .scientific
            f.usesSignificantDigits = true
            f.maximumSignificantDigits = 10
        } else {
            f.numberStyle = .decimal
            f.usesGroupingSeparator = true
            if unit != nil, magnitude >= 1 {
                f.maximumFractionDigits = 2
            } else {
                f.usesSignificantDigits = true
                f.minimumSignificantDigits = 1
                f.maximumSignificantDigits = unit != nil ? 3 : 10
            }
        }
        let number = f.string(from: NSNumber(value: v)) ?? String(v)
        guard let unit else { return number }
        let symbol = unit.symbol
        return symbol.hasPrefix("°") ? number + symbol : number + " " + symbol
    }

    // MARK: - Units

    /// The units a conversion understands, by symbol or name (Foundation's `Dimension`s).
    static func unit(named raw: String) -> Dimension? {
        switch raw {
        // Case matters for these.
        case "C", "°C": return UnitTemperature.celsius
        case "F", "°F": return UnitTemperature.fahrenheit
        case "K": return UnitTemperature.kelvin
        case "B": return UnitInformationStorage.bytes
        case "KB", "kB": return UnitInformationStorage.kilobytes
        case "MB": return UnitInformationStorage.megabytes
        case "GB": return UnitInformationStorage.gigabytes
        case "TB": return UnitInformationStorage.terabytes
        case "L": return UnitVolume.liters
        case "mL": return UnitVolume.milliliters
        default: break
        }
        switch raw.lowercased() {
        case "mm", "millimeter", "millimeters", "millimetre", "millimetres": return UnitLength.millimeters
        case "cm", "centimeter", "centimeters", "centimetre", "centimetres": return UnitLength.centimeters
        case "m", "meter", "meters", "metre", "metres": return UnitLength.meters
        case "km", "kilometer", "kilometers", "kilometre", "kilometres": return UnitLength.kilometers
        case "in", "inch", "inches", "\"": return UnitLength.inches
        case "ft", "foot", "feet", "'": return UnitLength.feet
        case "yd", "yard", "yards": return UnitLength.yards
        case "mi", "mile", "miles": return UnitLength.miles
        case "nmi": return UnitLength.nauticalMiles
        case "mg", "milligram", "milligrams": return UnitMass.milligrams
        case "g", "gram", "grams": return UnitMass.grams
        case "kg", "kilogram", "kilograms", "kilo", "kilos": return UnitMass.kilograms
        case "t", "tonne", "tonnes": return UnitMass.metricTons
        case "lb", "lbs", "pound", "pounds": return UnitMass.pounds
        case "oz", "ounce", "ounces": return UnitMass.ounces
        case "st", "stone", "stones": return UnitMass.stones
        case "c", "°c", "celsius": return UnitTemperature.celsius
        case "f", "°f", "fahrenheit": return UnitTemperature.fahrenheit
        case "kelvin": return UnitTemperature.kelvin
        case "ml", "milliliter", "milliliters", "millilitre", "millilitres": return UnitVolume.milliliters
        case "l", "liter", "liters", "litre", "litres": return UnitVolume.liters
        case "gal", "gallon", "gallons": return UnitVolume.gallons
        case "qt", "quart", "quarts": return UnitVolume.quarts
        case "pt", "pint", "pints": return UnitVolume.pints
        case "cup", "cups": return UnitVolume.cups
        case "tbsp", "tablespoon", "tablespoons": return UnitVolume.tablespoons
        case "tsp", "teaspoon", "teaspoons": return UnitVolume.teaspoons
        case "fl oz", "floz": return UnitVolume.fluidOunces
        case "km/h", "kmh", "kph": return UnitSpeed.kilometersPerHour
        case "mph": return UnitSpeed.milesPerHour
        case "m/s": return UnitSpeed.metersPerSecond
        case "kn", "knot", "knots": return UnitSpeed.knots
        case "m²", "sqm": return UnitArea.squareMeters
        case "km²": return UnitArea.squareKilometers
        case "ft²", "sqft", "sq ft": return UnitArea.squareFeet
        case "acre", "acres": return UnitArea.acres
        case "ha", "hectare", "hectares": return UnitArea.hectares
        case "ms", "millisecond", "milliseconds": return UnitDuration.milliseconds
        case "s", "sec", "secs", "second", "seconds": return UnitDuration.seconds
        case "min", "mins", "minute", "minutes": return UnitDuration.minutes
        case "h", "hr", "hrs", "hour", "hours": return UnitDuration.hours
        case "kb", "kilobyte", "kilobytes": return UnitInformationStorage.kilobytes
        case "mb", "megabyte", "megabytes": return UnitInformationStorage.megabytes
        case "gb", "gigabyte", "gigabytes": return UnitInformationStorage.gigabytes
        case "tb", "terabyte", "terabytes": return UnitInformationStorage.terabytes
        case "byte", "bytes": return UnitInformationStorage.bytes
        case "cal", "calorie", "calories": return UnitEnergy.calories
        case "kcal", "kilocalorie", "kilocalories": return UnitEnergy.kilocalories
        case "j", "joule", "joules": return UnitEnergy.joules
        case "kj", "kilojoule", "kilojoules": return UnitEnergy.kilojoules
        case "kwh": return UnitEnergy.kilowattHours
        default: return nil
        }
    }

    // MARK: - Tokens

    enum Token: Equatable {
        case number(Double)
        /// `+ - * / ^ %` (`×`, `÷` and `−` arrive as `*`, `/` and `-`).
        case op(Character)
        case open, close
    }

    /// The expression's tokens, or nil at the first character that can't be in one (a letter,
    /// `=`, `$`, a backtick: anything else makes the line prose).
    static func tokenize(_ s: String, locale: Locale) -> [Token]? {
        let chars = Array(s)
        var out: [Token] = []
        var i = 0
        while i < chars.count {
            let c = chars[i]
            switch c {
            case " ", "\t", "\u{A0}", "\u{202F}":
                i += 1
            case "+", "-", "*", "/", "^", "%":
                out.append(.op(c)); i += 1
            case "×", "·": out.append(.op("*")); i += 1
            case "÷": out.append(.op("/")); i += 1
            case "−": out.append(.op("-")); i += 1
            case "(": out.append(.open); i += 1
            case ")": out.append(.close); i += 1
            default:
                guard isDigit(c) || (c == "." || c == ",") && i + 1 < chars.count && isDigit(chars[i + 1]) else { return nil }
                var j = i
                // Digits, and a `.` or `,` only between digits (or before the first ones: `.5`).
                while j < chars.count, isDigit(chars[j]) || (chars[j] == "." || chars[j] == ",") && j + 1 < chars.count && isDigit(chars[j + 1]) { j += 1 }
                guard let n = number(String(chars[i..<j]), locale: locale) else { return nil }
                out.append(.number(n))
                i = j
            }
        }
        return out
    }

    private static func isDigit(_ c: Character) -> Bool { c.isASCII && c.isNumber }

    /// A number written with `,` or `.` decimals and either as grouping (`1,234.5`, `1.234,5`):
    /// with both, the last one is the decimal point; one kind used more than once groups; one
    /// used once groups only where the locale groups with it and three digits follow (`1,000`
    /// is a thousand in English and one in German).
    static func number(_ raw: String, locale: Locale) -> Double? {
        let seps = raw.filter { $0 == "." || $0 == "," }
        if seps.isEmpty { return Double(raw) }
        let kinds = Set(seps)
        var decimal: Character?
        var grouping: Character?
        if kinds.count == 2 {
            decimal = seps.last
            grouping = decimal == "." ? "," : "."
            guard raw.filter({ $0 == decimal }).count == 1 else { return nil }
        } else if seps.count > 1 {
            grouping = seps.first
        } else {
            let c = seps.first!
            let parts = raw.split(separator: c, omittingEmptySubsequences: false)
            let groupsHere = locale.groupingSeparator == String(c)
            if groupsHere, parts.count == 2, parts[1].count == 3, (1...3).contains(parts[0].count) { grouping = c } else { decimal = c }
        }
        var whole = raw
        var fraction = ""
        if let decimal, let d = raw.lastIndex(of: decimal) {
            whole = String(raw[..<d])
            fraction = String(raw[raw.index(after: d)...])
            guard !fraction.isEmpty, !fraction.contains(where: { !isDigit($0) }) else { return nil }
        }
        if let grouping, whole.contains(grouping) {
            let groups = whole.split(separator: grouping, omittingEmptySubsequences: false)
            guard (1...3).contains(groups[0].count), groups.dropFirst().allSatisfy({ $0.count == 3 }) else { return nil }
            whole = groups.joined()
        }
        guard !whole.contains(where: { !isDigit($0) }) else { return nil }
        return Double((whole.isEmpty ? "0" : whole) + (fraction.isEmpty ? "" : "." + fraction))
    }

    // MARK: - Parser

    /// Recursive descent, lowest precedence first: `+ -`, `* /`, unary `-`, `^` (right to left),
    /// a postfix `%`. `a + b%` adds b percent of a (`200 + 15% = 230`); elsewhere `b%` is b/100.
    struct Parser {
        let tokens: [Token]
        var i = 0
        /// Binary operations applied (a bare number, or `-5`, is not a sum).
        var operations = 0

        init(tokens: [Token]) { self.tokens = tokens }

        mutating func parse() -> Double? {
            guard let v = sum(), i == tokens.count else { return nil }
            return v
        }

        private var next: Token? { i < tokens.count ? tokens[i] : nil }

        private mutating func sum() -> Double? {
            guard var a = product()?.value else { return nil }
            while let t = next, t == .op("+") || t == .op("-") {
                i += 1
                guard let b = product() else { return nil }
                let sign: Double = t == .op("+") ? 1 : -1
                a = b.percent ? a + sign * a * b.value : a + sign * b.value
                operations += 1
            }
            return a
        }

        /// A term, and whether it is a lone percentage (`15%`).
        private mutating func product() -> (value: Double, percent: Bool)? {
            guard var a = unary() else { return nil }
            while let t = next, t == .op("*") || t == .op("/") {
                i += 1
                guard let b = unary()?.value else { return nil }
                if t == .op("/") {
                    guard b != 0 else { return nil }
                    a = (a.value / b, false)
                } else {
                    a = (a.value * b, false)
                }
                operations += 1
            }
            return a
        }

        private mutating func unary() -> (value: Double, percent: Bool)? {
            if next == .op("-") || next == .op("+") {
                let negative = next == .op("-")
                i += 1
                guard let v = unary() else { return nil }
                return (negative ? -v.value : v.value, v.percent)
            }
            return power()
        }

        private mutating func power() -> (value: Double, percent: Bool)? {
            guard let base = postfix() else { return nil }
            guard next == .op("^") else { return base }
            i += 1
            guard let exponent = unary()?.value else { return nil }
            operations += 1
            let v = pow(base.value, exponent)
            return v.isFinite ? (v, false) : nil
        }

        private mutating func postfix() -> (value: Double, percent: Bool)? {
            guard let v = primary() else { return nil }
            if next == .op("%") {
                i += 1
                return (v / 100, true)
            }
            return (v, false)
        }

        private mutating func primary() -> Double? {
            switch next {
            case .number(let n)?:
                i += 1
                return n
            case .open?:
                i += 1
                guard let v = sum(), next == .close else { return nil }
                i += 1
                return v
            default:
                return nil
            }
        }
    }
}
