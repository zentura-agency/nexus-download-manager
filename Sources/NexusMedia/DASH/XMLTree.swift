import Foundation
import NexusCore

/// Minimal immutable XML element tree used by ``DASHParser``.
struct XMLElementNode: Sendable, Hashable {
    /// Local name (namespace prefix removed).
    var name: String
    var attributes: [String: String]
    var children: [XMLElementNode]
    var text: String

    func child(_ name: String) -> XMLElementNode? { children.first { $0.name == name } }
    func children(_ name: String) -> [XMLElementNode] { children.filter { $0.name == name } }

    /// True if this element or any descendant has local name `name`.
    func containsDescendant(named name: String) -> Bool {
        if self.name == name { return true }
        return children.contains { $0.containsDescendant(named: name) }
    }

    /// Attribute lookup ignoring namespace prefixes on the attribute name.
    subscript(attribute key: String) -> String? {
        if let v = attributes[key] { return v }
        return attributes.first { localName($0.key) == key }?.value
    }
}

private func localName(_ qualified: String) -> String {
    guard let colon = qualified.lastIndex(of: ":") else { return qualified }
    return String(qualified[qualified.index(after: colon)...])
}

/// Builds an ``XMLElementNode`` tree with Foundation's `XMLParser`.
/// External entities are never resolved and the element count is bounded.
enum XMLTreeBuilder {
    static func parse(_ data: Data, maxElements: Int = MediaLimits.maxXMLElements) throws -> XMLElementNode {
        let delegate = Delegate(maxElements: maxElements)
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.shouldProcessNamespaces = false
        parser.shouldReportNamespacePrefixes = false
        parser.delegate = delegate
        let ok = parser.parse()
        if delegate.exceededLimit {
            throw NexusError.unsupported("manifest has more than \(maxElements) XML elements")
        }
        guard ok, let root = delegate.root else {
            let reason = parser.parserError?.localizedDescription ?? "malformed XML"
            throw NexusError.invalidArgument("invalid DASH manifest: \(reason)")
        }
        return root
    }

    private final class Builder {
        var name: String
        var attributes: [String: String]
        var children: [XMLElementNode] = []
        var text = ""
        init(name: String, attributes: [String: String]) {
            self.name = name
            self.attributes = attributes
        }
        func build() -> XMLElementNode {
            XMLElementNode(name: name, attributes: attributes, children: children,
                           text: text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        let maxElements: Int
        var stack: [Builder] = []
        var root: XMLElementNode?
        var count = 0
        var exceededLimit = false

        init(maxElements: Int) { self.maxElements = maxElements }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
            count += 1
            if count > maxElements {
                exceededLimit = true
                parser.abortParsing()
                return
            }
            stack.append(Builder(name: localName(elementName), attributes: attributeDict))
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
                    qualifiedName qName: String?) {
            guard let done = stack.popLast() else { return }
            let node = done.build()
            if let parent = stack.last {
                parent.children.append(node)
            } else {
                root = node
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            guard let current = stack.last, current.text.utf8.count < 64 * 1024 else { return }
            current.text += string
        }

        func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
            guard let current = stack.last, let s = String(data: CDATABlock, encoding: .utf8) else { return }
            current.text += s
        }
    }
}
