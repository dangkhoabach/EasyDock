import Foundation

/// What a code holds, read the way the app it was made for reads it, so the
/// result can offer the right action: open a link, join a Wi-Fi network,
/// copy an account number to transfer to.
public enum CodeContent: Equatable, Sendable {
    case link(WebLink)
    case wifi(WiFiNetwork)
    case payment(Payment)
    case oneTimePassword(OneTimePassword)
    case contact(Contact)
    case email(Email)
    case phone(String)
    case message(TextMessage)
    case location(Location)
    case event(CalendarEvent)
    case text(String)

    public init(_ payload: String) {
        let text = payload.trimmingCharacters(in: .whitespacesAndNewlines)
        if let link = WebLink(text) {
            self = .link(link)
        } else if let wifi = WiFiNetwork(text) {
            self = .wifi(wifi)
        } else if let payment = Payment(text) {
            self = .payment(payment)
        } else if let password = OneTimePassword(text) {
            self = .oneTimePassword(password)
        } else if let contact = Contact(text) {
            self = .contact(contact)
        } else if let email = Email(text) {
            self = .email(email)
        } else if text.lowercased().hasPrefix("tel:"), text.count > 4 {
            self = .phone(String(text.dropFirst(4)).removingPercentEncoding ?? String(text.dropFirst(4)))
        } else if let message = TextMessage(text) {
            self = .message(message)
        } else if let location = Location(text) {
            self = .location(location)
        } else if let event = CalendarEvent(text) {
            self = .event(event)
        } else {
            self = .text(payload)
        }
    }

    /// A password or a key: copied as concealed, so clipboard managers,
    /// EasyDock's own history included, leave it out.
    public var isSecret: Bool {
        switch self {
        case .wifi(let network): network.password != nil
        case .oneTimePassword: true
        default: false
        }
    }
}

// MARK: - Links

public struct WebLink: Equatable, Sendable {
    public enum Warning: String, Sendable, CaseIterable {
        /// http: what is sent can be read or changed on the way.
        case notEncrypted
        /// A bare IP address instead of a name.
        case ipAddress
        /// Letters from other alphabets, which can make a name look like a
        /// well-known one (а Cyrillic "а" in "аpple.com").
        case foreignLetters
        /// A link shortener: where it leads can't be seen.
        case shortened
        /// "https://bank.com@other.site": everything before @ is a user
        /// name, the site is what comes after.
        case misleadingName
    }

    public var url: URL
    /// The site, as the address names it.
    public var host: String
    public var warnings: [Warning]

    static let shorteners: Set<String> = [
        "bit.ly", "tinyurl.com", "t.co", "goo.gl", "is.gd", "ow.ly", "buff.ly", "rebrand.ly", "cutt.ly",
        "shorturl.at", "tiny.cc", "rb.gy", "s.id", "t.ly", "v.gd", "short.io", "bitly.com",
    ]

    init?(_ text: String) {
        guard !text.contains(where: \.isWhitespace) else { return nil }
        let address = text.lowercased().hasPrefix("www.") ? "https://" + text : text
        guard let components = URLComponents(string: address),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = components.host, !host.isEmpty, let url = components.url
        else { return nil }
        self.url = url
        self.host = host
        let name = host.lowercased()
        var warnings: [Warning] = []
        if scheme == "http" { warnings.append(.notEncrypted) }
        if name.contains(":") || name.split(separator: ".").count == 4 && name.split(separator: ".").allSatisfy({ UInt8($0) != nil }) {
            warnings.append(.ipAddress)
        }
        if name.contains("xn--") || name.unicodeScalars.contains(where: { !$0.isASCII }) { warnings.append(.foreignLetters) }
        if Self.shorteners.contains(name.hasPrefix("www.") ? String(name.dropFirst(4)) : name) { warnings.append(.shortened) }
        if components.user != nil || components.password != nil { warnings.append(.misleadingName) }
        self.warnings = warnings
    }
}

// MARK: - Wi-Fi

/// `WIFI:T:WPA;S:Home;P:secret;H:false;;`, what phones and routers print.
public struct WiFiNetwork: Equatable, Sendable {
    public var ssid: String
    /// Nil for an open network.
    public var password: String?
    /// "WPA", "WEP", "SAE"… as the code names it; nil for an open network.
    public var security: String?
    public var isHidden: Bool

    init?(_ text: String) {
        guard text.uppercased().hasPrefix("WIFI:") else { return nil }
        let fields = Dictionary(fieldList(text.dropFirst(5)).map { ($0.key.uppercased(), $0.value) }) { first, _ in first }
        guard let ssid = fields["S"], !ssid.isEmpty else { return nil }
        self.ssid = ssid
        let isOpen = fields["T"]?.lowercased() == "nopass"
        security = fields["T"].flatMap { $0.isEmpty || isOpen ? nil : $0 }
        password = fields["P"].flatMap { $0.isEmpty || isOpen ? nil : $0 }
        isHidden = fields["H"]?.lowercased() == "true"
    }
}

/// The `KEY:value;KEY:value;;` lists of Wi-Fi codes, MECARD and MATMSG, in
/// order, with `\;`, `\:`, `\,` and `\\` unescaped. A colon inside a value
/// is kept, since some generators don't escape it.
func fieldList(_ body: Substring) -> [(key: String, value: String)] {
    var fields: [(key: String, value: String)] = []
    var key = "", value = "", inValue = false, escaped = false
    for character in body {
        if escaped {
            if inValue { value.append(character) } else { key.append(character) }
            escaped = false
            continue
        }
        switch character {
        case "\\": escaped = true
        case ":" where !inValue: inValue = true
        case ";":
            if inValue { fields.append((key, value)) }
            (key, value, inValue) = ("", "", false)
        default:
            if inValue { value.append(character) } else { key.append(character) }
        }
    }
    if inValue { fields.append((key, value)) }
    return fields
}

// MARK: - Payment (EMVCo, VietQR)

/// A payment code in the EMVCo format: VietQR bank transfers, and the
/// merchant codes of shops and wallets.
public struct Payment: Equatable, Sendable {
    /// A VietQR transfer to an account or a card.
    public var isTransfer: Bool
    public var bankBIN: String?
    /// The bank's short name, as banking apps show it.
    public var bankName: String?
    /// The account number, or the card number when `isCard`.
    public var account: String?
    public var isCard: Bool
    /// The shop or person paid, when the code names one.
    public var receiver: String?
    public var city: String?
    /// The amount as written in the code, "50000" or "12.50".
    public var amount: String?
    /// "VND", "USD"… or the number from the code.
    public var currency: String?
    /// The transfer's message.
    public var purpose: String?
    /// The code's own checksum matches: it was not cut or changed.
    public var checksumIsValid: Bool

    static let napasID = "A000000727"
    static let currencies = ["704": "VND", "840": "USD", "764": "THB", "702": "SGD", "458": "MYR", "360": "IDR",
                             "116": "KHR", "418": "LAK", "156": "CNY", "410": "KRW", "392": "JPY", "978": "EUR"]

    init?(_ text: String) {
        guard text.hasPrefix("000201"), let fields = Self.fields(text) else { return nil }
        let top = Dictionary(fields.map { ($0.id, $0.value) }) { first, _ in first }
        let transfer = top["38"].flatMap(Self.fields).map { Dictionary($0.map { ($0.id, $0.value) }) { first, _ in first } }
        isTransfer = transfer?["00"]?.uppercased() == Self.napasID
        if isTransfer, let beneficiary = transfer?["01"].flatMap(Self.fields) {
            let parts = Dictionary(beneficiary.map { ($0.id, $0.value) }) { first, _ in first }
            bankBIN = parts["00"]
            account = parts["01"]
        }
        bankName = bankBIN.flatMap { VietQRBanks.names[$0] }
        isCard = transfer?["02"]?.uppercased() == "QRIBFTTC"
        receiver = top["59"]
        city = top["60"]
        amount = top["54"]
        currency = top["53"].map { Self.currencies[$0] ?? $0 }
        purpose = top["62"].flatMap(Self.fields)?.first { $0.id == "08" }?.value
        checksumIsValid = Self.checksumMatches(text)
    }

    /// ID, two-digit length, value, one after the other; nil when the text
    /// doesn't divide exactly into such fields.
    static func fields(_ text: String) -> [(id: String, value: String)]? {
        let characters = Array(text)
        var fields: [(id: String, value: String)] = []
        var index = 0
        while index < characters.count {
            guard index + 4 <= characters.count, let length = Int(String(characters[index + 2..<index + 4])),
                  index + 4 + length <= characters.count
            else { return nil }
            fields.append((String(characters[index..<index + 2]), String(characters[index + 4..<index + 4 + length])))
            index += 4 + length
        }
        return fields.isEmpty ? nil : fields
    }

    /// Field 63 closes the code with the CRC-16/CCITT-FALSE of everything
    /// before its four hex digits.
    static func checksumMatches(_ text: String) -> Bool {
        guard text.count >= 8, text.dropLast(4).hasSuffix("6304") else { return false }
        var crc: UInt16 = 0xFFFF
        for byte in text.dropLast(4).utf8 {
            crc ^= UInt16(byte) << 8
            for _ in 0..<8 { crc = crc & 0x8000 != 0 ? (crc << 1) ^ 0x1021 : crc << 1 }
        }
        return String(format: "%04X", crc) == text.suffix(4).uppercased()
    }
}

// MARK: - One-time passwords

/// `otpauth://totp/Issuer:account?secret=…`, the key of a two-factor
/// account as an authenticator app adds it.
public struct OneTimePassword: Equatable, Sendable {
    public var issuer: String?
    public var account: String?
    public var secret: String

    init?(_ text: String) {
        guard text.lowercased().hasPrefix("otpauth://"), let components = URLComponents(string: text),
              let secret = components.queryItems?.first(where: { $0.name.lowercased() == "secret" })?.value, !secret.isEmpty
        else { return nil }
        self.secret = secret
        let label = String(components.path.dropFirst())
        let parts = label.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        let named = components.queryItems?.first { $0.name.lowercased() == "issuer" }?.value
        issuer = named ?? (parts.count == 2 ? parts[0] : nil)
        account = parts.last.flatMap { $0.isEmpty ? nil : $0 }
    }
}

// MARK: - Contacts

/// A vCard or a MECARD, with a vCard Contacts can add either way.
public struct Contact: Equatable, Sendable {
    public var name: String?
    public var organization: String?
    public var phones: [String] = []
    public var emails: [String] = []
    public var urls: [String] = []
    public var address: String?
    public var vCard: String

    init?(_ text: String) {
        if text.uppercased().hasPrefix("BEGIN:VCARD") {
            vCard = text
            var structuredName: String?
            for line in Self.unfolded(text) {
                guard let colon = line.firstIndex(of: ":") else { continue }
                // "item1.TEL;TYPE=CELL" is a TEL.
                let head = line[..<colon].split(separator: ";").first ?? ""
                let property = (head.split(separator: ".").last ?? head).uppercased()
                let value = Self.unescaped(String(line[line.index(after: colon)...]))
                guard !value.isEmpty else { continue }
                switch property {
                case "FN": name = value
                case "N":
                    // Family;Given;Middle;Prefix;Suffix
                    let parts = value.components(separatedBy: ";")
                    structuredName = [parts.count > 3 ? parts[3] : "", parts.count > 1 ? parts[1] : "", parts.count > 2 ? parts[2] : "", parts[0]]
                        .filter { !$0.isEmpty }.joined(separator: " ")
                case "ORG": organization = value.replacingOccurrences(of: ";", with: ", ")
                case "TEL": phones.append(value)
                case "EMAIL": emails.append(value)
                case "URL": urls.append(value)
                case "ADR": address = value.components(separatedBy: ";").map { $0.trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }.joined(separator: ", ")
                default: break
                }
            }
            if name == nil, let structuredName, !structuredName.isEmpty { name = structuredName }
        } else if text.uppercased().hasPrefix("MECARD:") {
            for (key, value) in fieldList(text.dropFirst(7)) where !value.isEmpty {
                switch key.uppercased() {
                case "N":
                    // "Family,Given"
                    let parts = value.split(separator: ",", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    name = parts.reversed().joined(separator: " ")
                case "ORG": organization = value
                case "TEL": phones.append(value)
                case "EMAIL": emails.append(value)
                case "URL": urls.append(value)
                case "ADR": address = value
                default: break
                }
            }
            var lines = ["BEGIN:VCARD", "VERSION:3.0", "FN:\(Self.escaped(name ?? ""))"]
            if let organization { lines.append("ORG:\(Self.escaped(organization))") }
            lines += phones.map { "TEL:\(Self.escaped($0))" } + emails.map { "EMAIL:\(Self.escaped($0))" }
                + urls.map { "URL:\(Self.escaped($0))" }
            if let address { lines.append("ADR:;;\(Self.escaped(address));;;;") }
            vCard = (lines + ["END:VCARD"]).joined(separator: "\r\n")
        } else {
            return nil
        }
        guard name != nil || organization != nil || !phones.isEmpty || !emails.isEmpty else { return nil }
    }

    /// A long line goes on in the next one that starts with a space or a tab.
    static func unfolded(_ text: String) -> [String] {
        var lines: [String] = []
        for line in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            if (line.hasPrefix(" ") || line.hasPrefix("\t")), !lines.isEmpty {
                lines[lines.count - 1] += line.dropFirst()
            } else {
                lines.append(line)
            }
        }
        return lines
    }

    static func unescaped(_ value: String) -> String {
        value.replacingOccurrences(of: "\\n", with: "\n").replacingOccurrences(of: "\\N", with: "\n")
            .replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\;", with: ";")
            .replacingOccurrences(of: "\\\\", with: "\\").trimmingCharacters(in: .whitespaces)
    }

    static func escaped(_ value: String) -> String {
        value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: ",", with: "\\,").replacingOccurrences(of: "\n", with: "\\n")
    }
}

// MARK: - Mail, messages, places

public struct Email: Equatable, Sendable {
    public var address: String
    public var subject: String?
    public var body: String?

    init?(_ text: String) {
        if text.lowercased().hasPrefix("mailto:"), let components = URLComponents(string: text) {
            address = components.path
            subject = components.queryItems?.first { $0.name.lowercased() == "subject" }?.value
            body = components.queryItems?.first { $0.name.lowercased() == "body" }?.value
        } else if text.uppercased().hasPrefix("MATMSG:") {
            let fields = Dictionary(fieldList(text.dropFirst(7)).map { ($0.key.uppercased(), $0.value) }) { first, _ in first }
            address = fields["TO"] ?? ""
            subject = fields["SUB"]
            body = fields["BODY"]
        } else {
            return nil
        }
        guard !address.isEmpty else { return nil }
    }

    /// For Mail, with the subject and the text filled in.
    public var mailtoURL: URL? {
        var components = URLComponents()
        components.scheme = "mailto"
        components.path = address
        let items = [subject.map { URLQueryItem(name: "subject", value: $0) }, body.map { URLQueryItem(name: "body", value: $0) }].compactMap { $0 }
        components.queryItems = items.isEmpty ? nil : items
        return components.url
    }
}

public struct TextMessage: Equatable, Sendable {
    public var number: String
    public var body: String?

    init?(_ text: String) {
        let lower = text.lowercased()
        if lower.hasPrefix("smsto:") {
            let parts = text.dropFirst(6).split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            number = String(parts[0])
            body = parts.count > 1 && !parts[1].isEmpty ? String(parts[1]) : nil
        } else if lower.hasPrefix("sms:") {
            let rest = text.dropFirst(4)
            let parts = rest.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
            number = String(parts[0])
            body = parts.count > 1 ? URLComponents(string: "x:?" + parts[1])?.queryItems?.first { $0.name.lowercased() == "body" }?.value : nil
        } else {
            return nil
        }
        guard !number.isEmpty else { return nil }
    }
}

/// `geo:10.7769,106.7009?q=…`.
public struct Location: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var query: String?

    init?(_ text: String) {
        guard text.lowercased().hasPrefix("geo:") else { return nil }
        let parts = text.dropFirst(4).split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let numbers = parts[0].split(separator: ";").first?.split(separator: ",").compactMap { Double($0) } ?? []
        guard numbers.count >= 2, (-90...90).contains(numbers[0]), (-180...180).contains(numbers[1]) else { return nil }
        latitude = numbers[0]
        longitude = numbers[1]
        query = parts.count > 1 ? URLComponents(string: "x:?" + parts[1])?.queryItems?.first { $0.name.lowercased() == "q" }?.value : nil
    }

    /// Apple Maps at the place.
    public var mapsURL: URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [URLQueryItem(name: "ll", value: "\(latitude),\(longitude)")]
            + (query.map { [URLQueryItem(name: "q", value: $0)] } ?? [])
        return components?.url
    }
}

// MARK: - Calendar

/// A `VEVENT`, alone or in a `VCALENDAR`.
public struct CalendarEvent: Equatable, Sendable {
    public var title: String?
    public var start: Date?
    public var end: Date?
    public var isAllDay: Bool
    public var location: String?
    /// A whole calendar file Calendar can add the event from.
    public var iCalendar: String

    init?(_ text: String) {
        guard text.uppercased().contains("BEGIN:VEVENT") else { return nil }
        var title: String?, start: Date?, end: Date?, location: String?, isAllDay = false
        for line in Contact.unfolded(text) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let head = line[..<colon].split(separator: ";")
            let property = head.first.map { String($0).uppercased() } ?? ""
            let zone = head.dropFirst().first { $0.uppercased().hasPrefix("TZID=") }.flatMap { TimeZone(identifier: String($0.dropFirst(5))) }
            let value = Contact.unescaped(String(line[line.index(after: colon)...]))
            switch property {
            case "SUMMARY": title = value
            case "LOCATION": location = value
            case "DTSTART":
                start = Self.date(value, zone: zone)
                isAllDay = value.count == 8
            case "DTEND": end = Self.date(value, zone: zone)
            default: break
            }
        }
        guard title != nil || start != nil else { return nil }
        (self.title, self.start, self.end, self.location, self.isAllDay) = (title, start, end, location, isAllDay)
        iCalendar = text.uppercased().contains("BEGIN:VCALENDAR") ? text
            : ["BEGIN:VCALENDAR", "VERSION:2.0", "PRODID:-//EasyDock//QR//EN", text, "END:VCALENDAR"].joined(separator: "\r\n")
    }

    /// `20261224T190000Z` in UTC, `20261224T190000` in `zone` or the Mac's
    /// own, `20261224` for a whole day.
    static func date(_ value: String, zone: TimeZone?) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = value.hasSuffix("Z") ? TimeZone(identifier: "UTC") : zone ?? .current
        formatter.dateFormat = switch value.count {
        case 8: "yyyyMMdd"
        case 16: "yyyyMMdd'T'HHmmss'Z'"
        default: "yyyyMMdd'T'HHmmss"
        }
        return formatter.date(from: value)
    }
}
