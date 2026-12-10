import Foundation
import Testing
@testable import EasyDockCore

@Suite struct CodeContentTests {
    /// Built outside Swift, lengths and checksum included, so the parser is
    /// checked against the format rather than against itself.
    static let vietQR = "00020101021238540010A00000072701240006970436011000112233440208QRIBFTTA530370454061500005802VN62200816Tra tien an trua6304268C"

    @Test func aVietQRTransferNamesTheBankAccountAmountAndMessage() throws {
        guard case .payment(let payment) = CodeContent(Self.vietQR) else { Issue.record("not a payment"); return }
        #expect(payment.isTransfer)
        #expect(payment.bankBIN == "970436")
        #expect(payment.bankName == "Vietcombank")
        #expect(payment.account == "0011223344")
        #expect(!payment.isCard)
        #expect(payment.amount == "150000")
        #expect(payment.currency == "VND")
        #expect(payment.purpose == "Tra tien an trua")
        #expect(payment.checksumIsValid)
    }

    @Test func aChangedPaymentCodeFailsItsChecksum() {
        let changed = Self.vietQR.replacingOccurrences(of: "150000", with: "950000")
        guard case .payment(let payment) = CodeContent(changed) else { Issue.record("not a payment"); return }
        #expect(!payment.checksumIsValid)
    }

    @Test func aCardTransferToAnUnknownBankKeepsItsNumbers() {
        let code = "00020101021138600010A00000072701300006970999011697043612345678900208QRIBFTTC53037045802VN6304EEFA"
        guard case .payment(let payment) = CodeContent(code) else { Issue.record("not a payment"); return }
        #expect(payment.isCard)
        #expect(payment.bankBIN == "970999")
        #expect(payment.bankName == nil)
        #expect(payment.account == "9704361234567890")
        #expect(payment.amount == nil)
        #expect(payment.checksumIsValid)
    }

    @Test func aShopsPaymentCodeNamesTheShop() {
        let code = "00020101021126270015com.example.pay0104M123520458125303840540512.505802US5911Corner Cafe6006Austin630454A2"
        guard case .payment(let payment) = CodeContent(code) else { Issue.record("not a payment"); return }
        #expect(!payment.isTransfer)
        #expect(payment.receiver == "Corner Cafe")
        #expect(payment.city == "Austin")
        #expect(payment.amount == "12.50")
        #expect(payment.currency == "USD")
        #expect(payment.checksumIsValid)
    }

    @Test func textThatOnlyStartsLikeAPaymentIsText() {
        #expect(CodeContent("000201 hello") == .text("000201 hello"))
    }

    @Test func linksAndWhatLooksWrongAboutThem() throws {
        guard case .link(let safe) = CodeContent("https://example.com/menu?table=4") else { Issue.record("not a link"); return }
        #expect(safe.host == "example.com")
        #expect(safe.warnings.isEmpty)

        guard case .link(let www) = CodeContent("www.example.com") else { Issue.record("not a link"); return }
        #expect(www.url.absoluteString == "https://www.example.com")

        func warnings(_ text: String) -> [WebLink.Warning] {
            if case .link(let link) = CodeContent(text) { link.warnings } else { [] }
        }
        #expect(warnings("http://example.com") == [.notEncrypted])
        #expect(warnings("https://192.168.1.10/login") == [.ipAddress])
        #expect(warnings("https://xn--pple-43d.com") == [.foreignLetters])
        #expect(warnings("https://bit.ly/3abc") == [.shortened])
        #expect(warnings("https://mybank.com@example.net/") == [.misleadingName])
        #expect(CodeContent("example.com is nice") == .text("example.com is nice"))
        #expect(CodeContent("ftp://example.com") == .text("ftp://example.com"))
    }

    @Test func aWiFiCodeWithEscapesAndFieldsInAnyOrder() {
        guard case .wifi(let network) = CodeContent(#"WIFI:S:Cafe\;Tý;T:WPA;P:pa\:ss\\word;H:true;;"#) else { Issue.record("not Wi-Fi"); return }
        #expect(network.ssid == "Cafe;Tý")
        #expect(network.password == #"pa:ss\word"#)
        #expect(network.security == "WPA")
        #expect(network.isHidden)
        #expect(CodeContent("WIFI:S:Home;T:WPA;P:a:b;;") == CodeContent("WIFI:P:a:b;S:Home;T:WPA;;"))

        guard case .wifi(let open) = CodeContent("WIFI:T:nopass;S:Guest;P:;;") else { Issue.record("not Wi-Fi"); return }
        #expect(open.password == nil)
        #expect(open.security == nil)
        #expect(!CodeContent("WIFI:T:nopass;S:Guest;;").isSecret)
        #expect(CodeContent("WIFI:S:Home;T:WPA;P:secret;;").isSecret)
        #expect(CodeContent("WIFI:T:WPA;P:secret;;") == .text("WIFI:T:WPA;P:secret;;"))
    }

    @Test func anAuthenticatorKeyIsASecret() {
        let content = CodeContent("otpauth://totp/Example:me@example.com?secret=JBSWY3DPEHPK3PXP&issuer=Example")
        guard case .oneTimePassword(let key) = content else { Issue.record("not a key"); return }
        #expect(key.issuer == "Example")
        #expect(key.account == "me@example.com")
        #expect(key.secret == "JBSWY3DPEHPK3PXP")
        #expect(content.isSecret)
        guard case .oneTimePassword(let bare) = CodeContent("otpauth://totp/Acme:joe?secret=ABC") else { Issue.record("not a key"); return }
        #expect(bare.issuer == "Acme")
        #expect(CodeContent("otpauth://totp/Acme:joe") == .text("otpauth://totp/Acme:joe"))
    }

    @Test func aVCardWithFoldedLinesAndGroups() {
        let card = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Nguyen;An;Van;;\r\nORG:Acme;Sales\r\nitem1.TEL;TYPE=CELL:+84 90 000 0000\r\nEMAIL:an@exa\r\n mple.com\r\nADR:;;12 Le Loi;Hue;;;Viet Nam\r\nEND:VCARD"
        guard case .contact(let contact) = CodeContent(card) else { Issue.record("not a contact"); return }
        #expect(contact.name == "An Van Nguyen")
        #expect(contact.organization == "Acme, Sales")
        #expect(contact.phones == ["+84 90 000 0000"])
        #expect(contact.emails == ["an@example.com"])
        #expect(contact.address == "12 Le Loi, Hue, Viet Nam")
        #expect(contact.vCard == card)
    }

    @Test func aMECARDBecomesAVCardContactsCanAdd() {
        guard case .contact(let contact) = CodeContent(#"MECARD:N:Doe,John;TEL:0123;EMAIL:j@example.com;ORG:Acme\, Inc;;"#) else { Issue.record("not a contact"); return }
        #expect(contact.name == "John Doe")
        #expect(contact.organization == "Acme, Inc")
        #expect(contact.vCard.contains("FN:John Doe"))
        #expect(contact.vCard.contains(#"ORG:Acme\, Inc"#))
        #expect(contact.vCard.hasPrefix("BEGIN:VCARD") && contact.vCard.hasSuffix("END:VCARD"))
    }

    @Test func mailCallsMessagesAndPlaces() {
        #expect(CodeContent("mailto:a@example.com?subject=Hi%20there&body=Yes") == .email(Email("mailto:a@example.com?subject=Hi%20there&body=Yes")!))
        guard case .email(let mail) = CodeContent("MATMSG:TO:a@example.com;SUB:Hello;BODY:See you;;") else { Issue.record("not mail"); return }
        #expect(mail.address == "a@example.com")
        #expect(mail.subject == "Hello")
        #expect(mail.mailtoURL?.absoluteString == "mailto:a@example.com?subject=Hello&body=See%20you")

        #expect(CodeContent("tel:+84900000000") == .phone("+84900000000"))
        guard case .message(let sms) = CodeContent("SMSTO:+84900000000:On my way") else { Issue.record("not a message"); return }
        #expect(sms.number == "+84900000000")
        #expect(sms.body == "On my way")
        guard case .message(let sms2) = CodeContent("sms:0900?body=Hi") else { Issue.record("not a message"); return }
        #expect(sms2.body == "Hi")

        guard case .location(let place) = CodeContent("geo:10.7769,106.7009?q=Ben%20Thanh") else { Issue.record("not a place"); return }
        #expect(place.latitude == 10.7769 && place.longitude == 106.7009)
        #expect(place.query == "Ben Thanh")
        #expect(CodeContent("geo:200,10") == .text("geo:200,10"))
    }

    @Test func anEventGetsItsTimesAndACalendarFile() throws {
        let text = "BEGIN:VEVENT\nSUMMARY:Team dinner\nDTSTART:20261224T120000Z\nDTEND;TZID=Asia/Ho_Chi_Minh:20261224T210000\nLOCATION:Hue\nEND:VEVENT"
        guard case .event(let event) = CodeContent(text) else { Issue.record("not an event"); return }
        #expect(event.title == "Team dinner")
        #expect(event.location == "Hue")
        #expect(event.start == Date(timeIntervalSince1970: 1_798_113_600))
        // 21:00 in Viet Nam is 14:00 UTC.
        #expect(event.end == Date(timeIntervalSince1970: 1_798_113_600 + 2 * 3600))
        #expect(!event.isAllDay)
        #expect(event.iCalendar.hasPrefix("BEGIN:VCALENDAR") && event.iCalendar.hasSuffix("END:VCALENDAR"))
        guard case .event(let day) = CodeContent("BEGIN:VEVENT\nSUMMARY:Holiday\nDTSTART;VALUE=DATE:20270101\nEND:VEVENT") else { Issue.record("not an event"); return }
        #expect(day.isAllDay)
    }

    @Test func anythingElseIsKeptAsItIs() {
        #expect(CodeContent("8935049501145") == .text("8935049501145"))
        #expect(CodeContent("  padded  ") == .text("  padded  "))
    }
}
