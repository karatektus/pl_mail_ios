import Foundation

/// Web addresses a mail only wrote out, "Unsubscribe (https://…)" with no
/// link around it (#34).
///
/// The rules are the web's (`TextLinkifier`, `BareAddressLinker`): the body
/// arrives as it was sent, so the app links it when it shows it, and both have
/// to find the same addresses. HTML is linked inside the web view and plain
/// text natively. The pattern below serves both, written so that ICU and
/// JavaScript read it alike.
public enum BareAddresses {
    public struct Match: Hashable, Sendable {
        /// Where in the text, in UTF-16 units.
        public var range: NSRange
        public var url: URL
    }

    /// What no address holds unencoded, so it ends there: typographic quotes,
    /// an ellipsis, the full-width punctuation Chinese and Japanese put
    /// straight after an address, and the invisible characters that would let
    /// a link read differently from where it goes.
    private static let ends =
        #"“”„‘’«»…。、，．；：！？（）「」『』【】《》\u200B\u202A-\u202E\u2066-\u2069"#

    /// Only http, https and a bare `www.`: `example.org` on its own stays
    /// text, because so would `report.md` have to be a link.
    static let pattern =
        #"(?:(?<![\p{L}\p{N}_])https?://(?=[\p{L}\p{N}\[])|(?<![\p{L}\p{N}_.@/\-])www\.(?=[\p{L}\p{N}]))"#
        + #"[^\s<>"'"# + ends + "]+"

    /// What ends a sentence after an address and is not part of it.
    static let trailing = ".,;:!?*"

    private static let expression = try? NSRegularExpression(
        pattern: pattern, options: .caseInsensitive)

    /// The addresses in a text, in order.
    public static func find(in text: String) -> [Match] {
        // Most mail has none, and this runs whenever a message is drawn.
        guard text.contains("://") || text.range(of: "www.", options: .caseInsensitive) != nil,
            let expression
        else { return [] }

        let whole = text as NSString

        return expression.matches(in: text, range: NSRange(location: 0, length: whole.length))
            .compactMap { match in
                let address = trimmed(whole.substring(with: match.range))
                let isBare = address.lowercased().hasPrefix("www.")

                // An address no URL can be made of stays the text it was.
                guard let url = URL(string: isBare ? "https://" + address : address) else {
                    return nil
                }

                return Match(
                    range: NSRange(location: match.range.location, length: address.utf16.count),
                    url: url)
            }
    }

    /// Takes sentence punctuation off the end, and a closing bracket with no
    /// opening one in the address: "(see https://example.org)", while
    /// Wikipedia's "Foo_(bar)" keeps its own.
    private static func trimmed(_ address: String) -> String {
        let units = Array(address.utf16)
        let punctuation = Set(trailing.utf16)
        // Counted once, not again for every bracket taken off: a stranger's
        // mail can end an address in a hundred thousand of them.
        var unopened: [UInt16: Int] = [:]
        for (closing, opening) in [(")", "("), ("]", "["), ("}", "{")] {
            let close = closing.utf16.first ?? 0
            let open = opening.utf16.first ?? 0
            unopened[close] = units.reduce(0) { $0 + ($1 == close ? 1 : $1 == open ? -1 : 0) }
        }

        var end = units.count
        while end > 0 {
            let last = units[end - 1]

            if let spare = unopened[last], spare > 0 {
                unopened[last] = spare - 1
            } else if punctuation.contains(last) == false {
                break
            }
            end -= 1
        }

        return String(decoding: units[..<end], as: UTF16.self)
    }

    /// The same for a message's DOM, run once when the page has loaded.
    ///
    /// Text nodes are split and wrapped, never changed, so the flat text that
    /// find in conversation counts its positions in stays what it was. An
    /// address that runs on in the next element is left alone: half of it
    /// would open the wrong page.
    public static let script = #"""
        (function () {
          var ADDRESS = new RegExp(\#(literal(pattern)), 'giu');
          var TRAILING = \#(literal(trailing));
          var LEFT_ALONE = 'a, button, select, textarea, script, style, title';
          var INLINE = ['b', 'em', 'font', 'i', 'mark', 's', 'small', 'span', 'strong', 'u', 'wbr'];

          function trimmed(address) {
            var unopened = { ')': 0, ']': 0, '}': 0 };
            var opens = { '(': ')', '[': ']', '{': '}' };
            for (var i = 0; i < address.length; i++) {
              if (address[i] in unopened) unopened[address[i]]++;
              else if (address[i] in opens) unopened[opens[address[i]]]--;
            }
            var end = address.length;
            for (; end > 0; end--) {
              var last = address[end - 1];
              if (unopened[last] > 0) unopened[last]--;
              else if (TRAILING.indexOf(last) === -1) break;
            }
            return address.slice(0, end);
          }

          function addresses(text) {
            var found = [], match;
            ADDRESS.lastIndex = 0;
            while ((match = ADDRESS.exec(text))) {
              var address = trimmed(match[0]);
              found.push({
                text: address, offset: match.index,
                href: /^www\./i.test(address) ? 'https://' + address : address
              });
            }
            return found;
          }

          function isInline(node) {
            return node.nodeType === 1 && INLINE.indexOf(node.localName.toLowerCase()) !== -1;
          }

          function continuesAfter(node) {
            while (true) {
              while (!node.nextSibling) {
                node = node.parentNode;
                if (!node || !isInline(node)) return false;
              }
              node = node.nextSibling;
              if (node.nodeType !== 3 && !isInline(node)) return false;
              if (node.textContent) return /^[\p{L}\p{N}\/_%=&?#+\-]/u.test(node.textContent);
            }
          }

          function linkIn(node) {
            var text = node.data, found = addresses(text);
            if (!found.length || node.parentElement.closest(LEFT_ALONE)) return;
            var last = found[found.length - 1];
            if (last.offset + last.text.length === text.length && continuesAfter(node)) found.pop();
            if (!found.length) return;

            var pieces = document.createDocumentFragment(), offset = 0;
            found.forEach(function (address) {
              var anchor = document.createElement('a');
              anchor.setAttribute('href', address.href);
              anchor.textContent = address.text;
              pieces.append(text.slice(offset, address.offset), anchor);
              offset = address.offset + address.text.length;
            });
            pieces.append(text.slice(offset));
            node.replaceWith(pieces);
          }

          if (typeof document === 'undefined') return addresses;

          var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
          var nodes = [], node;
          while ((node = walker.nextNode())) {
            if (/https?:\/\/|www\./i.test(node.data)) nodes.push(node);
          }
          nodes.forEach(linkIn);
        })()
        """#

    /// A string as JavaScript source.
    private static func literal(_ text: String) -> String {
        let data = (try? JSONEncoder().encode(text)) ?? Data("\"\"".utf8)

        return String(decoding: data, as: UTF8.self)
    }
}
