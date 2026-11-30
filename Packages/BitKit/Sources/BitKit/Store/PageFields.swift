import Foundation

/// One synced page field: its name in ops, its op value, how a remote value
/// lands, and the server feature it needs (M3-14; nil = the M2 protocol).
/// A new field also needs a column (`Schema`) and the server's whitelist
/// (Server/src/validate.ts).
struct PageField: Sendable {
    let name: String
    let feature: String?
    let value: @Sendable (Page) -> JSONValue
    let set: @Sendable (inout Page, JSONValue) -> Void

    init(_ name: String, feature: String? = nil, _ value: @escaping @Sendable (Page) -> JSONValue,
         _ set: @escaping @Sendable (inout Page, JSONValue) -> Void) {
        self.name = name
        self.feature = feature
        self.value = value
        self.set = set
    }
}

extension Page {
    /// The fields that sync, besides properties. `title` is derived,
    /// `updatedAt`, `clocks` and `syncedBody` are local, so they don't travel.
    static let syncedFields: [PageField] = [
        PageField("parentId", { .orNull($0.parentId) }, { $0.parentId = $1.stringValue }),
        PageField("sortKey", { .string($0.sortKey) }, { $0.sortKey = $1.stringValue ?? $0.sortKey }),
        PageField("kind", { .string($0.kind.rawValue) }, { $0.kind = $1.stringValue.flatMap(PageKind.init(rawValue:)) ?? $0.kind }),
        PageField("body", { .string($0.body) }, { $0.body = $1.stringValue ?? $0.body }),
        PageField("icon", { .orNull($0.icon) }, { $0.icon = $1.stringValue }),
        PageField("iconColor", { .orNull($0.iconColor) }, { $0.iconColor = $1.stringValue }),
        PageField("font", { .orNull($0.font) }, { $0.font = $1.stringValue }),
        PageField("width", { .orNull($0.width) }, { $0.width = $1.stringValue }),
        PageField("printTemplate", feature: "printTemplate", { .orNull($0.printTemplate) }, { $0.printTemplate = $1.stringValue }),
        PageField("pinned", { .bool($0.pinned) }, { if case .bool(let b) = $1 { $0.pinned = b } }),
        PageField("createdAt", { .time($0.createdAt) }, { $0.createdAt = $1.dateValue ?? $0.createdAt }),
        PageField("trashedAt", { .time($0.trashedAt) }, { $0.trashedAt = $1.dateValue }),
        PageField("dailyDate", { .orNull($0.dailyDate) }, { $0.dailyDate = $1.stringValue }),
        PageField("schema", feature: "collections", { .encoding($0.schema) }, { $0.schema = $1.decodedOrNil() }),
        PageField("views", feature: "collections", { .encoding($0.views) }, { $0.views = $1.decodedOrNil() }),
        PageField("share", feature: "shares", { .orNull($0.share) }, { $0.share = $1.stringValue }),
        PageField("propOrder", feature: "propOrder", { .encoding($0.propOrder) }, { $0.propOrder = $1.decodedOrNil() }),
        PageField("query", feature: "searches", { .orNull($0.query) }, { $0.query = $1.stringValue }),
    ]

    private static let syncedFieldsByName = Dictionary(uniqueKeysWithValues: syncedFields.map { ($0.name, $0) })

    /// Not a page field: a body op's base, the clock of the body the edit
    /// started from (M9, feature `bodyBase`). The receiver merges from that
    /// body when it has it.
    static let bodyBaseField = "bodyBase"

    /// Properties travel one field per key, `props.<key>`, each with its own clock (M4).
    static let propsPrefix = "props."
    static let propsFeature = "props"

    /// The synced fields as op values.
    func syncFields() -> [String: JSONValue] {
        var fields = Dictionary(uniqueKeysWithValues: Self.syncedFields.map { ($0.name, $0.value(self)) })
        for (key, value) in props { fields[Self.propsPrefix + key] = value.json }
        return fields
    }

    /// Sets one synced field from its op value (`syncFields()` in reverse).
    mutating func set(_ key: String, _ value: JSONValue) {
        if let field = Self.syncedFieldsByName[key] {
            field.set(&self, value)
        } else if key.hasPrefix(Self.propsPrefix) {
            let k = String(key.dropFirst(Self.propsPrefix.count))
            if let v = PropValue(json: value) { props[k] = v } else { props.removeValue(forKey: k) }
        }
    }
}

/// A synced revision's op fields (entity `revision`, M3): a conflict's losing version.
enum RevisionFields {
    static func encode(_ r: RevisionRow) -> [String: JSONValue] {
        ["pageId": .string(r.pageId), "body": .string(r.body), "at": .time(r.at), "reason": .string(r.reason), "device": .string(r.device)]
    }

    /// The revision an op carries; nil without its page or body.
    static func decode(_ op: SyncOp) -> RevisionRow? {
        guard let pageId = op.fields["pageId"]?.stringValue, let body = op.fields["body"]?.stringValue else { return nil }
        return RevisionRow(id: nil, pageId: pageId, body: body, at: op.fields["at"]?.dateValue ?? Date(),
                           device: op.fields["device"]?.stringValue ?? op.device,
                           reason: op.fields["reason"]?.stringValue ?? Revision.Reason.sync.rawValue, uid: op.id)
    }
}

private extension JSONValue {
    static func orNull(_ s: String?) -> JSONValue { s.map(JSONValue.string) ?? .null }
    /// Dates travel as milliseconds since 1970.
    static func time(_ d: Date?) -> JSONValue { d.map { .number(($0.timeIntervalSince1970 * 1000).rounded()) } ?? .null }
    /// Schema, views and the property order travel as JSON arrays.
    static func encoding<T: Encodable>(_ v: T?) -> JSONValue { v.map(JSONValue.init(encoding:)) ?? .null }

    var stringValue: String? { if case .string(let s) = self { return s }; return nil }
    var dateValue: Date? { if case .number(let n) = self { return Date(timeIntervalSince1970: n / 1000) }; return nil }
    func decodedOrNil<T: Decodable>() -> T? { self == .null ? nil : decode(T.self) }
}
