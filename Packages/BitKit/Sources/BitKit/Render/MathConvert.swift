import Foundation

/// LaTeX math (what you type between `$…$`, like KaTeX and SwiftMath read it)
/// to Typst math, for print. A practical subset: fractions, roots, scripts,
/// Greek, operators, big operators, accents, fonts (\mathbb…), `\text`,
/// `\left…\right`, matrices and `cases`. Anything unknown keeps its name
/// as text, so a formula never fails the whole document.
public enum MathConvert {

    public static func typst(_ latex: String) -> String {
        var p = Parser(Array(latex))
        return p.sequence(until: nil).replacingOccurrences(of: Parser.row, with: " \\ ")
            .replacingOccurrences(of: Parser.cell, with: " & ").trimmingCharacters(in: .whitespaces)
    }

    private static let symbols: [String: String] = [
        // Greek
        "alpha": "alpha", "beta": "beta", "gamma": "gamma", "delta": "delta", "epsilon": "epsilon.alt", "varepsilon": "epsilon",
        "zeta": "zeta", "eta": "eta", "theta": "theta", "vartheta": "theta.alt", "iota": "iota", "kappa": "kappa", "lambda": "lambda",
        "mu": "mu", "nu": "nu", "xi": "xi", "pi": "pi", "varpi": "pi.alt", "rho": "rho", "varrho": "rho.alt", "sigma": "sigma",
        "varsigma": "sigma.alt", "tau": "tau", "upsilon": "upsilon", "phi": "phi.alt", "varphi": "phi", "chi": "chi", "psi": "psi",
        "omega": "omega", "Gamma": "Gamma", "Delta": "Delta", "Theta": "Theta", "Lambda": "Lambda", "Xi": "Xi", "Pi": "Pi",
        "Sigma": "Sigma", "Upsilon": "Upsilon", "Phi": "Phi", "Psi": "Psi", "Omega": "Omega",
        // Operators and relations
        "cdot": "dot.op", "times": "times", "div": "div", "pm": "plus.minus", "mp": "minus.plus", "ast": "ast", "star": "star",
        "circ": "compose", "bullet": "bullet", "le": "<=", "leq": "<=", "ge": ">=", "geq": ">=", "ne": "!=", "neq": "!=",
        "approx": "approx", "sim": "tilde.op", "simeq": "tilde.eq", "cong": "tilde.equiv", "equiv": "equiv", "propto": "prop",
        "ll": "<<", "gg": ">>", "in": "in", "notin": "in.not", "ni": "in.rev", "subset": "subset", "subseteq": "subset.eq",
        "supset": "supset", "supseteq": "supset.eq", "cup": "union", "cap": "sect", "setminus": "without", "emptyset": "emptyset",
        "varnothing": "emptyset", "forall": "forall", "exists": "exists", "nexists": "exists.not", "neg": "not", "lnot": "not",
        "land": "and", "wedge": "and", "lor": "or", "vee": "or", "to": "->", "rightarrow": "->", "leftarrow": "<-",
        "Rightarrow": "=>", "Leftarrow": "arrow.l.double", "leftrightarrow": "<->", "Leftrightarrow": "<=>", "iff": "<=>",
        "implies": "=>", "mapsto": "|->", "infty": "infinity", "partial": "diff", "nabla": "nabla", "prime": "prime",
        "ldots": "dots.h", "cdots": "dots.c", "vdots": "dots.v", "ddots": "dots.down", "dots": "dots.h",
        "angle": "angle", "perp": "perp", "parallel": "parallel", "mid": "divides", "hbar": "planck.reduce", "ell": "ell",
        "Re": "Re", "Im": "Im", "aleph": "aleph", "degree": "degree", "quad": "quad", "qquad": "wide",
        ",": "thin", ";": "med", ":": "med", "!": "", " ": "space", "{": "{", "}": "}", "|": "||", "%": "%", "$": "\\$", "#": "\\#",
        "langle": "angle.l", "rangle": "angle.r", "lfloor": "floor.l", "rfloor": "floor.r", "lceil": "ceil.l", "rceil": "ceil.r",
        "lvert": "|", "rvert": "|", "lVert": "||", "rVert": "||",
        // Big operators
        "sum": "sum", "prod": "product", "coprod": "product.co", "int": "integral", "iint": "integral.double",
        "iiint": "integral.triple", "oint": "integral.cont", "bigcup": "union.big", "bigcap": "sect.big",
        // Functions (upright)
        "sin": "sin", "cos": "cos", "tan": "tan", "cot": "cot", "sec": "sec", "csc": "csc", "arcsin": "arcsin", "arccos": "arccos",
        "arctan": "arctan", "sinh": "sinh", "cosh": "cosh", "tanh": "tanh", "log": "log", "ln": "ln", "exp": "exp", "lim": "lim",
        "limsup": "limsup", "liminf": "liminf", "max": "max", "min": "min", "sup": "sup", "inf": "inf", "det": "det", "gcd": "gcd",
        "deg": "deg", "dim": "dim", "ker": "ker", "arg": "arg", "Pr": "Pr", "mod": "mod", "bmod": "mod",
    ]

    private static let accents: [String: String] = [
        "hat": "hat", "widehat": "hat", "bar": "overline", "overline": "overline", "underline": "underline", "vec": "arrow",
        "dot": "dot", "ddot": "dot.double", "tilde": "tilde", "widetilde": "tilde", "acute": "acute", "grave": "grave",
        "breve": "breve", "check": "caron",
    ]

    private static let fonts: [String: String] = [
        "mathbb": "bb", "mathbf": "bold", "boldsymbol": "bold", "mathit": "italic", "mathrm": "upright", "mathsf": "sans",
        "mathcal": "cal", "mathscr": "scr", "mathfrak": "frak", "mathtt": "mono", "operatorname": "op",
    ]

    private struct Parser {
        /// Row and cell separators inside environments (resolved at the end).
        static let row = "\u{1}", cell = "\u{2}"
        let c: [Character]
        var i = 0
        init(_ c: [Character]) { self.c = c }

        var atEnd: Bool { i >= c.count }

        mutating func sequence(until end: Character?) -> String {
            var out = ""
            while !atEnd {
                let ch = c[i]
                if let end, ch == end { i += 1; return out }
                if ch == "}" && end == nil { i += 1; continue }
                out = Self.join(out, atom())
            }
            return out
        }

        /// Two tokens side by side: a space where Typst would otherwise read
        /// one name (`a b`, `alpha x`), none before scripts.
        static func join(_ a: String, _ b: String) -> String {
            guard let l = a.last, let f = b.first else { return a + b }
            if (l.isLetter || l == ")" || l == "\"") && (f.isLetter || f == "\"") { return a + " " + b }
            return a + b
        }

        /// One unit: a group, a command, a script, or a character.
        mutating func atom() -> String {
            let ch = c[i]
            switch ch {
            case "{":
                i += 1
                return "(" + sequence(until: "}") + ")"
            case "\\":
                return command()
            case "^", "_":
                i += 1
                let arg = argument()
                return "\(ch)" + wrap(arg)
            case "&":
                i += 1
                return Parser.cell
            case " ", "\n", "\t":
                i += 1
                return " "
            case "\"":
                i += 1
                return "\\\""
            case "/":
                i += 1
                return "slash"     // a literal slash; `/` in Typst makes a fraction
            default:
                i += 1
                return String(ch)
            }
        }

        /// A `{…}` group or a single token, as Typst.
        mutating func argument() -> String {
            skipSpaces()
            guard !atEnd else { return "" }
            if c[i] == "{" { i += 1; return sequence(until: "}") }
            return atom()
        }

        /// The raw text of a `{…}` group (for \text, \begin).
        mutating func rawGroup() -> String {
            skipSpaces()
            guard !atEnd, c[i] == "{" else { return "" }
            i += 1
            var depth = 1, out = ""
            while !atEnd {
                let ch = c[i]; i += 1
                if ch == "{" { depth += 1 } else if ch == "}" { depth -= 1; if depth == 0 { break } }
                out.append(ch)
            }
            return out
        }

        mutating func skipSpaces() { while !atEnd, c[i] == " " { i += 1 } }

        func wrap(_ s: String) -> String {
            let t = s.trimmingCharacters(in: .whitespaces)
            if t.count == 1 || (t.hasPrefix("(") && t.hasSuffix(")") && balanced(t)) { return t }
            return "(" + t + ")"
        }

        func balanced(_ t: String) -> Bool {
            var d = 0
            for (n, ch) in t.enumerated() {
                if ch == "(" { d += 1 } else if ch == ")" { d -= 1; if d == 0 && n < t.count - 1 { return false } }
            }
            return d == 0
        }

        mutating func command() -> String {
            i += 1   // backslash
            guard !atEnd else { return "" }
            var name = ""
            if c[i].isLetter {
                while !atEnd, c[i].isLetter { name.append(c[i]); i += 1 }
            } else {
                name = String(c[i]); i += 1
                if name == "\\" { return Parser.row }          // line break in matrices / aligned
            }
            switch name {
            case "frac", "dfrac", "tfrac":
                let a = argument(), b = argument()
                return "frac(\(a), \(b))"
            case "binom":
                let a = argument(), b = argument()
                return "binom(\(a), \(b))"
            case "sqrt":
                skipSpaces()
                if !atEnd, c[i] == "[" {
                    i += 1
                    var n = ""
                    while !atEnd, c[i] != "]" { n.append(c[i]); i += 1 }
                    i += 1
                    return "root(\(n), \(argument()))"
                }
                return "sqrt(\(argument()))"
            case "text", "textrm", "mbox", "textnormal", "textbf", "textit":
                let t = rawGroup().replacingOccurrences(of: "\"", with: "\\\"")
                let s = "\"\(t)\""
                return name == "textbf" ? "bold(\(s))" : name == "textit" ? "italic(\(s))" : s
            case "left", "right", "big", "Big", "bigg", "Bigg", "bigl", "bigr", "Bigl", "Bigr":
                skipSpaces()
                guard !atEnd else { return "" }
                if c[i] == "\\" {
                    let d = command()
                    return d == "{" ? "{" : d == "}" ? "}" : d
                }
                let d = c[i]; i += 1
                return d == "." ? "" : String(d)
            case "begin":
                let env = rawGroup()
                var body = ""
                // Read until \end{env}, converting the inside.
                var inner = ""
                let endMarker = "\\end{\(env)}"
                while !atEnd {
                    if String(c[i...].prefix(endMarker.count)) == endMarker { i += endMarker.count; break }
                    inner.append(c[i]); i += 1
                }
                var sub = Parser(Array(inner))
                body = sub.sequence(until: nil)
                let rows = body.components(separatedBy: Parser.row).map { r in
                    r.components(separatedBy: Parser.cell).map { $0.trimmingCharacters(in: .whitespaces) }
                }.filter { !($0.count == 1 && $0[0].isEmpty) }
                switch env {
                case "pmatrix", "bmatrix", "Bmatrix", "vmatrix", "Vmatrix", "matrix":
                    let delim = ["pmatrix": "\"(\"", "bmatrix": "\"[\"", "Bmatrix": "\"{\"", "vmatrix": "\"|\"", "Vmatrix": "\"||\"", "matrix": "#none"][env]!
                    return "mat(delim: \(delim), " + rows.map { $0.joined(separator: ", ") }.joined(separator: "; ") + ")"
                case "cases":
                    return "cases(" + rows.map { $0.joined(separator: " & ") }.joined(separator: ", ") + ")"
                default:   // aligned, align, gathered, …: lines with alignment points
                    return rows.map { $0.joined(separator: " & ") }.joined(separator: " \\ ")
                }
            default:
                if let s = MathConvert.symbols[name] { return s }
                if let a = MathConvert.accents[name] { return "\(a)(\(argument()))" }
                if let f = MathConvert.fonts[name] {
                    let arg = argument()
                    return f == "op" ? "op(\"\(arg.trimmingCharacters(in: .whitespaces))\")" : "\(f)(\(arg))"
                }
                return "\"\(name)\""   // unknown: its name, as text
            }
        }
    }
}
