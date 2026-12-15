import Foundation

public struct QName: Hashable, Sendable {
    public let namespace: String
    public let name: String

    public init(_ namespace: String, _ name: String) {
        self.namespace = namespace
        self.name = name
    }

    public static func dav(_ name: String) -> QName { QName("DAV:", name) }
}

enum PropfindRequest: Equatable {
    case allprop
    case propname
    case props([QName])
}

enum DAVXML {
    static func escape(_ s: String) -> String {
        var out = ""
        out.reserveCapacity(s.count)
        for ch in s {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&apos;"
            default: out.append(ch)
            }
        }
        return out
    }

    /// Parse body PROPFIND. Body kosong = allprop.
    static func parsePropfind(_ data: Data) -> PropfindRequest? {
        if data.allSatisfy({ $0 == 32 || $0 == 9 || $0 == 10 || $0 == 13 }) { return .allprop }
        let p = ElementCollector(data: data)
        guard p.parse() else { return nil }
        if p.elements.contains(where: { $0.qname == .dav("propname") && $0.depth == 1 }) { return .propname }
        if p.elements.contains(where: { $0.qname == .dav("allprop") && $0.depth == 1 }) { return .allprop }
        // Anak langsung dari <prop> (depth 2).
        let props = p.elements.filter { $0.depth == 2 && $0.parent == .dav("prop") }.map(\.qname)
        return props.isEmpty ? .allprop : .props(props)
    }

    /// Nama properti di PROPPATCH (anak dari set/prop atau remove/prop).
    static func parseProppatch(_ data: Data) -> [QName] {
        let p = ElementCollector(data: data)
        guard p.parse() else { return [] }
        return p.elements.filter { $0.depth == 3 && $0.parent == .dav("prop") }.map(\.qname)
    }

    /// Href pemilik di body LOCK (Finder: `<owner><href>…</href></owner>`), atau teks owner.
    static func parseLockOwner(_ data: Data) -> String? {
        let p = ElementCollector(data: data)
        guard p.parse() else { return nil }
        return p.ownerText?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Elemen XML untuk satu properti dengan nilainya (`value` sudah berupa XML).
    static func element(_ q: QName, value: String?) -> String {
        let (open, close, decl) = tag(q)
        if let value, !value.isEmpty {
            return "<\(open)\(decl)>\(value)</\(close)>"
        }
        return "<\(open)\(decl)/>"
    }

    private static func tag(_ q: QName) -> (String, String, String) {
        if q.namespace == "DAV:" { return ("D:" + q.name, "D:" + q.name, "") }
        if q.namespace.isEmpty { return (q.name, q.name, " xmlns=\"\"") }
        return ("X:" + q.name, "X:" + q.name, " xmlns:X=\"\(escape(q.namespace))\"")
    }
}

/// Mengumpulkan elemen (nama, kedalaman, induk) dari dokumen XML kecil.
private final class ElementCollector: NSObject, XMLParserDelegate {
    struct Element {
        let qname: QName
        let depth: Int
        let parent: QName?
    }

    private let parser: XMLParser
    var elements: [Element] = []
    private var stack: [QName] = []
    private var inOwner = false
    private var ownerBuffer = ""
    var ownerText: String?

    init(data: Data) {
        parser = XMLParser(data: data)
        super.init()
        parser.shouldProcessNamespaces = true
        parser.delegate = self
    }

    func parse() -> Bool { parser.parse() }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let q = QName(namespaceURI ?? "", elementName)
        elements.append(Element(qname: q, depth: stack.count, parent: stack.last))
        stack.append(q)
        if q == .dav("owner") { inOwner = true }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?) {
        let q = stack.popLast()
        if q == .dav("owner") {
            inOwner = false
            ownerText = ownerBuffer
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inOwner { ownerBuffer += string }
    }
}
