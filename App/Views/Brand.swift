import SwiftUI

extension Color {
    // Explicit pairs keep secondary text and initials readable on tinted rows.
    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(uiColor:UIColor { traits in
            let rgb = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(red:CGFloat(rgb >> 16) / 255,green:CGFloat((rgb >> 8) & 255) / 255,
                           blue:CGFloat(rgb & 255) / 255,alpha:1)
        })
    }

    static let pine = pair(0x086B57,0x086B57)
    static let brand = pair(0x076451,0x67E1BD)
    static let mist = pair(0xF1FAF6,0x0F1E1C)
    static let detail = pair(0x53615F,0xC0CDC9)
    static let warning = pair(0xAE2428,0xFFA698)
    static let favorite = pair(0x905000,0xFFD269)
    static let initials = [
        pair(0x23518C,0xA8CBFF), pair(0x403C86,0xC1BCFF), pair(0x783B18,0xFFC19E),
        pair(0x0B5362,0x81DFE9), pair(0x72316F,0xEEAFF1)
    ]
}

struct Wordmark: View {
    var large = false
    var body: some View {
        HStack(spacing:large ? 10 : 8) {
            Image("mark").resizable().frame(width:large ? 38 : 26,height:large ? 38 : 26).accessibilityHidden(true)
            Text(verbatim:"solidMailer").font(large ? .title.bold() : .headline)
                .tracking(-0.7).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

enum MailStyle {
    static let inset: CGFloat = 16
    static let cardRadius: CGFloat = 16
    static let avatar: CGFloat = 40
    // Give neighboring accounts distinct colors even if their email addresses
    // would hash to the same sender color.
    static func accountColor(_ account: Account, in accounts: [Account]) -> Color {
        let slot = accounts.firstIndex { $0.id == account.id } ?? 0
        return Color.initials[(slot * 2) % Color.initials.count]
    }

    static func color(for key: String) -> Color {
        let code = key.lowercased().utf8.reduce(0) { ($0 * 31 + Int($1)) % 65521 }
        return Color.initials[code % Color.initials.count]
    }
}

struct Avatar: View {
    let title: String
    var seed: String? = nil
    var color: Color? = nil
    var size = MailStyle.avatar
    @Environment(\.dynamicTypeSize) private var type
    var body: some View {
        let initials = title.split(whereSeparator:\.isWhitespace).prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        let tint = color ?? MailStyle.color(for:seed ?? title)
        if !type.isAccessibilitySize {
            Text(verbatim:initials).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.65)
                .foregroundStyle(tint).frame(width:size,height:size)
                .background(tint.opacity(0.12),in:Circle()).accessibilityHidden(true)
        }
    }
}

struct MailPlaceholder: View {
    let title: String
    var body: some View {
        VStack(spacing:14) {
            Image("flight").resizable().scaledToFit().frame(width:100).accessibilityHidden(true)
            Text(verbatim:title).font(.headline).multilineTextAlignment(.center)
        }
        .frame(maxWidth:.infinity)
        .padding(.top,40)
    }
}

struct MailSkeleton: View {
    var reader = false
    var body: some View {
        HStack(alignment:.top,spacing:12) {
            if !reader { Circle().frame(width:MailStyle.avatar,height:MailStyle.avatar) }
            VStack(alignment:.leading,spacing:9) {
                Capsule().frame(maxWidth:reader ? 240 : 124).frame(height:14)
                Capsule().frame(height:11)
                Capsule().frame(maxWidth:reader ? 390 : 188).frame(height:11)
                if reader {
                    Capsule().frame(height:11)
                    Capsule().frame(maxWidth:195).frame(height:11)
                }
            }
        }
        .foregroundStyle(Color.detail.opacity(0.14))
        .padding(.vertical,8).accessibilityHidden(true)
    }
}

struct Feedback: View {
    @Environment(\.locale) private var locale
    let issue: MailIssue
    var body: some View {
        Label(issue.message(in:locale),systemImage:"exclamationmark.circle").font(.callout).foregroundStyle(Color.warning)
            .accessibilityIdentifier("feedback")
    }
}

extension View {
    func addressInput() -> some View {
        keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
    }
}
