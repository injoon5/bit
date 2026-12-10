import Foundation
import Testing
@testable import BitKit

/// `=` results (3.10): the parser, the formatting, units, and where the editor offers one.
@Suite struct QuickMathTests {
    let en = Locale(identifier: "en_US")
    let de = Locale(identifier: "de_DE")
    let ko = Locale(identifier: "ko_KR")

    private func value(_ s: String, _ locale: Locale? = nil) -> Double? { QuickMath.evaluate(s, locale: locale ?? en) }
    private func result(_ s: String, _ locale: Locale? = nil) -> String? { QuickMath.result(of: s, locale: locale ?? en) }

    @Test func arithmetic() {
        #expect(value("1 + 2") == 3)
        #expect(value("2 + 3 * 4") == 14)
        #expect(value("(2 + 3) * 4") == 20)
        #expect(value("10 - 4 - 3") == 3)
        #expect(value("100 / 8 / 5") == 2.5)
        #expect(value("2 ^ 3 ^ 2") == 512)        // right to left
        #expect(value("-2^2") == -4)
        #expect(value("2^-1") == 0.5)
        #expect(value("-3 + 5") == 2)
        #expect(value("3 × 4 ÷ 2") == 6)
        #expect(value("7 − 2") == 5)
        #expect(value("((1+1))*(2)") == 4)
        #expect(value("2*3*4") == 24)
    }

    @Test func percent() {
        #expect(value("200 + 15%") == 230)
        #expect(value("200 - 10%") == 180)
        #expect(value("200 * 15%") == 30)
        #expect(value("50 / 50%") == 100)
    }

    @Test func nothingToWorkOut() {
        #expect(value("5") == nil)
        #expect(value("-5") == nil)
        #expect(value("(5)") == nil)
        #expect(value("50%") == nil)
        #expect(value("") == nil)
    }

    @Test func rejectsWhatIsNotArithmetic() {
        #expect(value("a + b") == nil)
        #expect(value("x = 2") == nil)
        #expect(value("1 +") == nil)
        #expect(value("* 2") == nil)
        #expect(value("(1 + 2") == nil)
        #expect(value("1 + 2)") == nil)
        #expect(value("2(3)") == nil)
        #expect(value("1 / 0") == nil)
        #expect(value("10 % 3") == nil)
        #expect(value("1.2.3 + 1") == nil)       // a version, not a number
        #expect(value("$1 + 2$") == nil)
        #expect(value("`1 + 2`") == nil)
        #expect(value("1e3 + 1") == nil)
        #expect(value("9^999") == nil)            // overflows
        #expect(value("total 5 + 3") == nil)
    }

    @Test func decimalsAndGrouping() {
        #expect(value("1.5 + 1") == 2.5)
        #expect(value("1,5 + 1") == 2.5)          // one comma, not three digits after: a decimal
        #expect(value("1,000 + 1") == 1001)       // English groups with commas
        #expect(value("1,000 + 1", de) == 2)      // German: a decimal comma
        #expect(value("1.000 + 1", de) == 1001)
        #expect(value("1.000 + 1") == 2)
        #expect(value("1,234,567.5 + 0.5") == 1_234_568)
        #expect(value("1.234.567,5 + 0,5", de) == 1_234_568)
        #expect(value("1,23,4 + 1") == nil)
        #expect(value(".5 + .25") == 0.75)
    }

    @Test func formatting() {
        #expect(result("0.1 + 0.2") == "0.3")
        #expect(result("1 / 3") == "0.3333333333")
        #expect(result("2 ^ 0.5") == "1.414213562")
        #expect(result("1000 * 1000") == "1,000,000")
        #expect(result("1000 * 1000", de) == "1.000.000")
        #expect(result("1,5 * 2", de) == "3")
        #expect(result("10 / 4", de) == "2,5")
        #expect(result("1000 * 1000", ko) == "1,000,000")
        #expect(result("5 - 5") == "0")
        #expect(result("0 * -1") == "0")
        #expect(result("10 ^ 20") == "1E20")
        #expect(result("10 - 15") == "-5")
    }

    @Test func units() {
        #expect(result("5 mi in km") == "8.05 km")
        #expect(result("180 cm in ft") == "5.91 ft")
        #expect(result("30 C in F") == "86°F")
        #expect(result("-40 C to F") == "-40°F")
        #expect(result("100 km to miles") == "62.14 mi")
        #expect(result("12 in in cm") == "30.48 cm")
        #expect(result("(2 + 3) kg in lb") == "11.02 lb")
        #expect(result("1 m in mi") == "0.000621 mi")
        #expect(result("2 h in min") == "120 min")
        #expect(result("1 GB in MB") == "1,000 MB")
        #expect(result("5km in m") == "5,000 m")
        #expect(result("5 mi in kg") == nil)        // not the same kind
        #expect(result("5 mi in parsecs") == nil)
        #expect(result("five mi in km") == nil)
        #expect(result("ran 5 mi in km") == nil)
        #expect(result("5 in km") == nil)            // no unit to convert from
        #expect(result("8,5 km in m", de) == "8.500 m")
    }

    // MARK: - In the editor

    /// The suggestion with `|` as the caret.
    private func suggest(_ marked: String, _ locale: Locale? = nil) -> QuickMath.Suggestion? {
        let c = (marked as NSString).range(of: "|").location
        let text = (marked as NSString).replacingCharacters(in: NSRange(location: c, length: 1), with: "") as NSString
        return QuickMath.suggestion(text: text, document: MarkdownDocument(text: text), caret: c, locale: locale ?? en)
    }

    @Test func offersAtTheEndOfALine() {
        #expect(suggest("# T\n12 * 3 =|")?.insertion == " 36")
        #expect(suggest("# T\n12 * 3 = |")?.insertion == "36")
        #expect(suggest("# T\n12 * 3 =|")?.result == "36")
        #expect(suggest("# T\n12*3=|")?.insertion == " 36")
        #expect(suggest("# T\n- 5 mi in km =|")?.insertion == " 8.05 km")
        #expect(suggest("# T\n1. 2 + 2 =|")?.result == "4")
        #expect(suggest("# T\n- [ ] 2 + 2 =|")?.result == "4")
        #expect(suggest("# T\n> 2 + 2 =|")?.result == "4")
        #expect(suggest("# T\n2*3*4 =|")?.result == "24")
        #expect(suggest("# T\n12 * 3 =|\nnext")?.result == "36")
        #expect(suggest("# T\n12 * 3 =|")?.key == "12 * 3 =")
    }

    @Test func staysQuietElsewhere() {
        #expect(suggest("# T\n12 * 3| =") == nil)              // not at the line's end
        #expect(suggest("# T\nx = 2 + 3 =|") == nil)           // a = b prose
        #expect(suggest("# T\na = b|") == nil)
        #expect(suggest("# T\nThe total is 5 + 3 =|") == nil)  // words
        #expect(suggest("# T\n5 + 3 == 8 =|") == nil)
        #expect(suggest("# T\n5 + 3|") == nil)
        #expect(suggest("# T\n5 =|") == nil)
        #expect(suggest("# 5 + 3 =|") == nil)                   // the title
        #expect(suggest("# T\n## 5 + 3 =|") == nil)             // a heading
        #expect(suggest("# T\n```\n5 + 3 =|\n```") == nil)      // code
        #expect(suggest("# T\n`5 + 3 =|") == nil)               // an open code span
        #expect(suggest("# T\n$5 + 3$ =|") == nil)              // math
        #expect(suggest("# T\n$$\n5 + 3 =|\n$$") == nil)
        #expect(suggest("# T\n| 5 + 3 =|") == nil)              // a table row
        #expect(suggest("# T\nhttps://x.com/5+3 =|") == nil)    // a URL
        #expect(suggest("# T\n[5 + 3](https://x.com) =|") == nil)
        #expect(suggest("# T\n=|") == nil)
        #expect(suggest("# T\n- =|") == nil)
    }
}
