import UIKit
import XCTest
@testable import SolidMailer

final class MailTests: XCTestCase {
    func testPlainTextMIME() {
        let message = SMMail.parse(Data("Subject: Hello\r\n\r\nWelcome\r\n".utf8))
        XCTAssertEqual(message["subject"] as? String, "Hello")
        XCTAssertTrue((message["text"] as? String)?.contains("Welcome") == true)
    }
}

extension MailTests {
    @MainActor func testNativeLaunchScreen() throws {
        XCTAssertEqual(Bundle.main.object(forInfoDictionaryKey:"UILaunchStoryboardName") as? String,"LaunchScreen")
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        var captures = [String:Data]()
        for (name,size,dark) in [("launch",CGSize(width:393,height:852),false),
                                 ("launch-dark",CGSize(width:393,height:852),true),
                                 ("launch-wide",CGSize(width:1194,height:834),false),
                                 ("launch-landscape",CGSize(width:852,height:393),false)] {
            // A detached view can retain the host app's color scheme. Use a
            // separate, non-key window to resolve the actual storyboard assets.
            let window = UIWindow(windowScene:scene)
            let style: UIUserInterfaceStyle = dark ? .dark : .light
            window.overrideUserInterfaceStyle = style
            var loaded: UIViewController?
            UITraitCollection(userInterfaceStyle:style).performAsCurrent {
                loaded = UIStoryboard(name:"LaunchScreen",bundle:.main).instantiateInitialViewController()
                loaded?.loadViewIfNeeded()
            }
            let controller = try XCTUnwrap(loaded)
            let view = try XCTUnwrap(controller.view)
            window.addSubview(view)
            defer { view.removeFromSuperview(); window.isHidden = true }
            view.overrideUserInterfaceStyle = style
            view.frame = CGRect(origin:.zero,size:size)
            view.setNeedsLayout()
            view.layoutIfNeeded()
            let art = try XCTUnwrap(view.subviews.compactMap { $0 as? UIImageView }.first)
            XCTAssertNotNil(art.image)
            XCTAssertEqual(art.traitCollection.userInterfaceStyle,style)
            XCTAssertGreaterThanOrEqual(art.frame.width,size.width-1)
            XCTAssertEqual(art.frame.maxY,size.height,accuracy:1)
            let brand = try XCTUnwrap(view.subviews.compactMap { $0 as? UIStackView }.first)
            XCTAssertTrue(view.bounds.contains(brand.frame))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size:size,format:format).image { context in
                view.layer.render(in:context.cgContext)
            }
            let bytes = try XCTUnwrap(image.pngData())
            captures[name] = bytes
            let shot = XCTAttachment(data:bytes,uniformTypeIdentifier:"public.png")
            shot.name = name
            shot.lifetime = .keepAlways
            add(shot)
        }
        XCTAssertNotEqual(captures["launch"],captures["launch-dark"])
    }

    func testHTMLRenderingAndPrivacy() async throws {
        let mime = """
        Subject: Test
        MIME-Version: 1.0
        Content-Type: text/html; charset=utf-8

        <html><head><title>Hidden</title><style>body{background:url(https://tracking.example.test/pixel)}</style></head>
        <body><h2>Review</h2><p onclick="go()">Hello <b>Alex</b> &amp; team</p>
        <a href="https://example.test/plan">Plan</a>
        <a href="https://other@example.test/login">Unsafe</a>
        <img src="https://tracking.example.test/pixel" alt="Logo">
        <script>hiddenCode()</script><a href="javascript:go()">ignored</a>
        <table><tr><td>12:30</td></tr></table><blockquote>Reply</blockquote></body></html>
        """
        let data = Data(mime.replacingOccurrences(of:"\n",with:"\r\n").utf8)
        let content = try await MailService.parse(data)
        let html = try XCTUnwrap(content.formatted)
        XCTAssertTrue(html.fragment.contains("<b>Alex</b>"))
        XCTAssertTrue(html.fragment.contains("<td>12:30</td>"))
        XCTAssertTrue(html.fragment.contains("<blockquote>Reply</blockquote>"))
        for token in ["<img","https:","javascript:","onclick","<style","hiddenCode","<script","<title"] {
            XCTAssertFalse(html.fragment.contains(token))
        }
        let link = try XCTUnwrap(URL(string:"solidmailer-link://open/0"))
        XCTAssertEqual(html.destination(for:link)?.absoluteString,"https://example.test/plan")
        XCTAssertNil(html.destination(for:URL(string:"solidmailer-link://open/1")!))
        XCTAssertNil(html.destination(for:URL(string:"https://open/0")!))
        XCTAssertTrue(html.document(dark:true,pointSize:17).contains("default-src 'none'"))
        XCTAssertTrue(content.text.contains("Alex"))
    }

    func testAlternativeHTMLAndPlainFallback() async throws {
        func parse(_ type: String, _ body: String) async throws -> Content {
            let input = "Subject: Demo\nMIME-Version: 1.0\nContent-Type: \(type)\n\n\(body)\n"
            return try await MailService.parse(Data(input.replacingOccurrences(of:"\n",with:"\r\n").utf8))
        }
        let plain = try await parse("text/plain","No formatting")
        XCTAssertNil(plain.formatted)
        let parts = "--A\nContent-Type: text/plain\n\nWelcome\n--A\nContent-Type: text/html\n\n<p>Hi</p>\n--A--"
        let multi = try await parse("multipart/alternative; boundary=A",parts)
        XCTAssertTrue(multi.formatted?.fragment.contains("<p>Hi</p>") == true)
        let mixed = try await parse("multipart/mixed; boundary=A",parts)
        XCTAssertNil(mixed.formatted)
        let oversized = try await parse("text/html","<p>"+String(repeating:"hello ",count:90000)+"</p>")
        XCTAssertNil(oversized.formatted)
        XCTAssertFalse(oversized.text.isEmpty)
        let file = Attachment(name:"brief.pdf",type:"application/pdf",data:Data())
        XCTAssertEqual(file.symbol,"doc.richtext")
    }

    func testMailDiscoveryUsesSecureServicesAndChecksRecords() throws {
        func record(_ host: String, _ port: UInt16, priority: UInt8 = 0) -> Data {
            var bytes = Data([0,priority,0,1,UInt8(port >> 8),UInt8(port & 255)])
            for label in host.split(separator:".") {
                bytes.append(UInt8(label.utf8.count))
                bytes.append(contentsOf:label.utf8)
            }
            bytes.append(0)
            return bytes
        }
        XCTAssertEqual(ServerSuggestion.domain(for:" person@EXAMPLE.test "), "example.test")
        XCTAssertNil(ServerSuggestion.domain(for:"alex@127.0.0.1"))
        XCTAssertNil(MailServiceRecord(Data([0,0,0,0,0,1,192,1,0])))
        XCTAssertNil(MailServiceRecord(record("mail.local",443)))
        XCTAssertNil(MailServiceRecord(record(".",443)))
        XCTAssertNil(MailServiceRecord(record("host.example.test",0)))
        let jmap = record("mail.example.test",8443)
        let incoming = record("imap.example.test",993)
        let submission = record("smtp.example.test",587)
        let tls = record("send.example.test",465)
        let options = ServerSuggestion.options([
            "jmap":[record("backup.example.test",443,priority:5),jmap],"imaps":[incoming],
            "submission":[submission],"submissions":[tls],"pop3s":[record("pop.example.test",995)]
        ])
        XCTAssertEqual(options.map(\.kind),[.jmap,.imap,.pop])
        XCTAssertEqual(options.first?.incoming,Endpoint(host:"mail.example.test",port:8443))
        XCTAssertEqual(options.last?.smtp,Endpoint(host:"send.example.test",port:465))
        XCTAssertTrue(ServerSuggestion.options(["imaps":[incoming]]).isEmpty)
        let fallback = ServerSuggestion.options(["imaps":[incoming],"submission":[submission]])
        XCTAssertTrue(fallback.first?.smtp?.startTLS == true)
    }
}
