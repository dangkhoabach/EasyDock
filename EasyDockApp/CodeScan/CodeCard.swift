import AppKit
import EasyDockCore
import SwiftUI

/// How a code's content is named in lists and notifications.
enum CodeText {
    static func symbol(of content: CodeContent, symbology: String) -> String {
        switch content {
        case .link: "link"
        case .wifi: "wifi"
        case .payment: "banknote"
        case .oneTimePassword: "key"
        case .contact: "person.crop.rectangle"
        case .email: "envelope"
        case .phone: "phone"
        case .message: "message"
        case .location: "mappin.and.ellipse"
        case .event: "calendar"
        case .text: ["QR", "Micro QR", "Aztec", "Data Matrix", "PDF417", "MicroPDF417"].contains(symbology) ? "qrcode" : "barcode"
        }
    }

    static func title(of content: CodeContent) -> LocalizedStringKey {
        switch content {
        case .link: "Link"
        case .wifi: "Wi-Fi Network"
        case .payment(let payment): payment.isTransfer ? "Bank Transfer" : "Payment"
        case .oneTimePassword: "Two-Factor Key"
        case .contact: "Contact"
        case .email: "Email"
        case .phone: "Phone Number"
        case .message: "Text Message"
        case .location: "Place"
        case .event: "Event"
        case .text: "Text"
        }
    }

    /// One line, without the secret a code may hold: for the recent list and
    /// notifications.
    static func summary(of result: ScanResult) -> String {
        let bundle = AppLocale.bundle
        switch result.content {
        case .link(let link): return link.host
        case .wifi(let network): return String(localized: "Wi-Fi: \(network.ssid)", bundle: bundle)
        case .payment(let payment):
            let amount = amount(of: payment, locale: AppLocale.selected.locale)
            if payment.isTransfer {
                return [payment.bankName ?? payment.bankBIN, payment.account, amount].compactMap { $0 }.joined(separator: " · ")
            }
            return [payment.receiver ?? String(localized: "Payment", bundle: bundle), amount].compactMap { $0 }.joined(separator: " · ")
        case .oneTimePassword(let key):
            return String(localized: "Two-factor key: \(key.issuer ?? key.account ?? "")", bundle: bundle)
        case .contact(let contact): return contact.name ?? contact.organization ?? contact.phones.first ?? contact.emails.first ?? ""
        case .email(let email): return email.address
        case .phone(let number): return number
        case .message(let message): return message.number
        case .location(let place): return place.query ?? "\(place.latitude), \(place.longitude)"
        case .event(let event): return event.title ?? event.start?.formatted(date: .abbreviated, time: .shortened) ?? ""
        case .text(let text):
            let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
            return line.count > 80 ? String(line.prefix(80)) + "…" : line
        }
    }

    /// "150.000 VND", grouped as the app's language writes numbers.
    static func amount(of payment: Payment, locale: Locale) -> String? {
        guard let amount = payment.amount else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = locale
        formatter.maximumFractionDigits = 2
        let number = Double(amount).flatMap { formatter.string(from: NSNumber(value: $0)) } ?? amount
        return [number, payment.currency].compactMap { $0 }.joined(separator: " ")
    }
}

/// What a code holds and what can be done with it. `onDone` closes what
/// shows the card, after an action that leaves it (Open, Add to Contacts…).
struct CodeCard: View {
    let result: ScanResult
    var framed = true
    var onDone: () -> Void = {}

    @Environment(\.locale) private var locale
    @State private var copied: String?
    @State private var showsSecret = false
    @State private var joining = false
    @State private var joinFailure: String?
    @State private var joined = false

    private let controller = CodeScanController.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            details
            actions
        }
        .padding(14)
        .frame(width: 340, alignment: .leading)
        .background {
            if framed {
                RoundedRectangle(cornerRadius: 12).fill(.regularMaterial)
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.separator))
                    .shadow(color: .black.opacity(0.3), radius: 16, y: 6)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: CodeText.symbol(of: result.content, symbology: result.code.symbology))
                .font(.title3)
                .foregroundStyle(Theme.accent)
                .frame(width: 24)
            Text(CodeText.title(of: result.content)).font(.headline)
            Spacer()
            Text(verbatim: result.code.symbology).font(.caption).foregroundStyle(.secondary)
        }
    }

    // MARK: Details

    @ViewBuilder
    private var details: some View {
        switch result.content {
        case .link(let link):
            Text(verbatim: link.host).font(.title3.weight(.semibold)).textSelection(.enabled)
            Text(verbatim: link.url.absoluteString).font(.caption).foregroundStyle(.secondary).lineLimit(3).textSelection(.enabled)
            ForEach(link.warnings, id: \.self) { warning(linkWarning($0, host: link.host)) }
        case .wifi(let network):
            row("Network", network.ssid)
            if let password = network.password { row("Password", password, secret: true) }
            if let security = network.security { row("Security", security, copyable: false) }
            if network.isHidden { note("A hidden network: it doesn't announce its name, so joining may fail.") }
            if let joinFailure { warning(Text("Couldn't join: \(joinFailure)")) }
            if joined { Label("Joined \(network.ssid)", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.good).font(.callout) }
        case .payment(let payment):
            paymentDetails(payment)
        case .oneTimePassword(let key):
            if let issuer = key.issuer { row("Service", issuer, copyable: false) }
            if let account = key.account { row("Account", account, copyable: false) }
            row("Key", key.secret, secret: true)
            warning(Text("Anyone with this key can make your sign-in codes. Add it to your authenticator app, then forget it."))
        case .contact(let contact):
            if let name = contact.name { row("Name", name) }
            if let organization = contact.organization { row("Company", organization) }
            ForEach(Array(contact.phones.enumerated()), id: \.offset) { row("Phone", $0.element) }
            ForEach(Array(contact.emails.enumerated()), id: \.offset) { row("Email", $0.element) }
            ForEach(Array(contact.urls.enumerated()), id: \.offset) { row("Website", $0.element) }
            if let address = contact.address { row("Address", address) }
        case .email(let email):
            row("To", email.address)
            if let subject = email.subject { row("Subject", subject) }
            if let body = email.body { row("Message", body) }
        case .phone(let number):
            row("Number", number)
        case .message(let message):
            row("To", message.number)
            if let body = message.body { row("Message", body) }
        case .location(let place):
            if let query = place.query { row("Name", query) }
            row("Coordinates", "\(place.latitude), \(place.longitude)")
        case .event(let event):
            if let title = event.title { row("Title", title) }
            if let when = when(event) { row("When", when, copyable: false) }
            if let location = event.location { row("Where", location) }
        case .text(let text):
            ScrollView {
                Text(verbatim: text).font(.body.monospaced()).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 160)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private func paymentDetails(_ payment: Payment) -> some View {
        if payment.isTransfer {
            row("Bank", payment.bankName ?? String(localized: "Bank code \(payment.bankBIN ?? "?")", bundle: AppLocale.bundle), copyable: false)
            if let account = payment.account { row(payment.isCard ? "Card Number" : "Account Number", account, large: true) }
        }
        if let receiver = payment.receiver { row(payment.isTransfer ? "Name" : "Paid To", receiver) }
        if let city = payment.city { row("City", city, copyable: false) }
        if let amount = CodeText.amount(of: payment, locale: locale), let raw = payment.amount {
            row("Amount", amount, copying: raw)
        }
        if let purpose = payment.purpose { row("Message", purpose) }
        if !payment.isTransfer { note("Pay by scanning this code with your banking or wallet app.") }
        if !payment.checksumIsValid {
            warning(Text("This code's checksum doesn't match: it may have been cut or changed. Check the details before you pay."))
        }
    }

    private func when(_ event: CalendarEvent) -> String? {
        guard let start = event.start else { return nil }
        let style = Date.FormatStyle(date: .abbreviated, time: event.isAllDay ? .omitted : .shortened).locale(locale)
        guard let end = event.end, end > start else { return start.formatted(style) }
        return "\(start.formatted(style)) – \(end.formatted(style))"
    }

    private func linkWarning(_ warning: WebLink.Warning, host: String) -> Text {
        switch warning {
        case .notEncrypted: Text("Not encrypted (http): what you send can be read on the way.")
        case .ipAddress: Text("Goes to a bare IP address, not a named site.")
        case .foreignLetters: Text("The name uses letters of another alphabet and may imitate a well-known site.")
        case .shortened: Text("A shortened link: where it leads shows only once it opens.")
        case .misleadingName: Text("The part before @ is not the site: this link goes to \(host).")
        }
    }

    // MARK: Rows

    /// A label and a value, with a button that copies the value (or
    /// `copying`). A secret shows as dots until the eye is clicked.
    private func row(_ label: LocalizedStringKey, _ value: String, copying: String? = nil, secret: Bool = false,
                     copyable: Bool = true, large: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.caption).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
            Group {
                if secret, !showsSecret {
                    Text(verbatim: String(repeating: "•", count: min(value.count, 12)))
                } else {
                    Text(verbatim: value).textSelection(.enabled)
                }
            }
            .font(large ? .title3.monospacedDigit().weight(.semibold) : .callout)
            .frame(maxWidth: .infinity, alignment: .leading)
            if secret {
                Button { showsSecret.toggle() } label: { Image(systemName: showsSecret ? "eye.slash" : "eye") }
                    .buttonStyle(.borderless)
                    .help(showsSecret ? "Hide" : "Show")
            }
            if copyable {
                let key = "\(label)\(value)"
                Button {
                    controller.copy(copying ?? value, secret: secret)
                    copied = key
                } label: {
                    Image(systemName: copied == key ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("Copy")
            }
        }
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func warning(_ text: Text) -> some View {
        Label { text.fixedSize(horizontal: false, vertical: true) } icon: { Image(systemName: "exclamationmark.triangle.fill") }
            .font(.caption)
            .foregroundStyle(Theme.warning)
    }

    // MARK: Actions

    @ViewBuilder
    private var actions: some View {
        HStack {
            switch result.content {
            case .link(let link):
                primary("Open") { controller.open(link.url) }
            case .wifi(let network):
                Button {
                    join(network)
                } label: {
                    if joining { ProgressView().controlSize(.small) } else { Text("Join Network") }
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.control)
                .disabled(joining || joined)
            case .contact(let contact):
                primary("Add to Contacts") {
                    controller.importInto(contact.vCard, fileName: contact.name ?? "Contact", extension: "vcf")
                }
            case .email(let email):
                if let url = email.mailtoURL { primary("Write Email") { controller.open(url) } }
            case .phone(let number):
                if let url = URL(string: "tel:" + number.filter { !$0.isWhitespace }) { primary("Call") { controller.open(url) } }
            case .message(let message):
                if let url = smsURL(message) { primary("Send Message") { controller.open(url) } }
            case .location(let place):
                if let url = place.mapsURL { primary("Open in Maps") { controller.open(url) } }
            case .event(let event):
                primary("Add to Calendar") { controller.importInto(event.iCalendar, fileName: event.title ?? "Event", extension: "ics") }
            case .payment, .oneTimePassword, .text:
                EmptyView()
            }
            Spacer()
            Button {
                controller.copy(result.code.payload, secret: result.content.isSecret)
                copied = "all"
            } label: {
                Label(copied == "all" ? "Copied" : "Copy All", systemImage: copied == "all" ? "checkmark" : "doc.on.doc")
            }
        }
        .controlSize(.regular)
    }

    private func primary(_ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(title) {
            action()
            onDone()
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.control)
    }

    private func smsURL(_ message: TextMessage) -> URL? {
        var components = URLComponents()
        components.scheme = "sms"
        components.path = message.number.filter { !$0.isWhitespace }
        if let body = message.body { components.queryItems = [URLQueryItem(name: "body", value: body)] }
        return components.url
    }

    private func join(_ network: WiFiNetwork) {
        joining = true
        joinFailure = nil
        Task {
            let failure = await CodeScanController.join(network)
            joining = false
            joinFailure = failure
            joined = failure == nil
        }
    }
}

/// The results of a picture, a PDF, the clipboard or a notification, in a
/// panel near the pointer that closes like a menu.
@MainActor
final class CodeResultPanel: NSObject, NSWindowDelegate {
    static let shared = CodeResultPanel()
    private var panel: MenuBarPanel?

    func show(_ results: [ScanResult], emptyText: String = "") {
        close()
        let root = CodeResultsRoot(results: results, emptyText: emptyText) { [weak self] in self?.close() }
        let measured = NSHostingController(rootView: root.content).sizeThatFits(in: CGSize(width: 340, height: 10_000))
        let size = CGSize(width: 340, height: min(max(measured.height, 60), 640))
        let panel = MenuBarPanel(size: size, rootView: root)
        panel.delegate = self
        panel.onClose = { [weak self] in self?.close() }
        let mouse = NSEvent.mouseLocation
        let visible = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let x = min(max(mouse.x - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        let y = min(max(mouse.y - size.height - 12, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    func close() {
        panel?.orderOut(nil)
        panel = nil
    }

    /// A click anywhere else closes it.
    func windowDidResignKey(_ notification: Notification) {
        close()
    }
}

private struct CodeResultsRoot: View {
    let results: [ScanResult]
    let emptyText: String
    let onDone: () -> Void
    @AppStorage("languagePreference") private var languageRaw = AppLocale.systemDefault.rawValue

    var body: some View {
        ScrollView { content }
            .environment(\.locale, (AppLocale(rawValue: languageRaw) ?? .systemDefault).locale)
    }

    var content: some View {
        VStack(spacing: 0) {
            if results.isEmpty {
                Label { Text(verbatim: emptyText) } icon: { Image(systemName: "qrcode.viewfinder") }
                    .foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(Array(results.enumerated()), id: \.element.id) { index, result in
                if index > 0 { Divider() }
                CodeCard(result: result, framed: false, onDone: onDone)
            }
        }
        .environment(\.locale, (AppLocale(rawValue: languageRaw) ?? .systemDefault).locale)
    }
}
