import SwiftUI

extension Color {
    static let pine = Color(red:0.03,green:0.43,blue:0.35)
    static let brand = Color(uiColor:UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red:0.4,green:0.87,blue:0.72,alpha:1) :
                                             UIColor(red:0.03,green:0.43,blue:0.35,alpha:1)
    })
    static let mist = Color(uiColor:UIColor { traits in
        traits.userInterfaceStyle == .dark ? UIColor(red:0.06,green:0.12,blue:0.11,alpha:1) :
                                             UIColor(red:0.94,green:0.98,blue:0.96,alpha:1)
    })
}

struct Wordmark: View {
    var body: some View {
        HStack(spacing:8) {
            Image("mark").resizable().frame(width:30,height:30).accessibilityHidden(true)
            Text(verbatim:"solidMailer").font(.title3.bold()).tracking(-0.7)
        }
    }
}

struct Avatar: View {
    var title: String
    var small = false
    var body: some View {
        let initials = title.split(separator:" ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        let colors: [Color] = [.brand,.indigo,.brown,.teal,.purple]
        let tint = colors[(title.utf8.first.map(Int.init) ?? 0) % colors.count]
        Text(verbatim:initials).font(small ? .caption2.bold() : .subheadline.weight(.semibold))
            .foregroundStyle(tint).frame(width:small ? 28 : 42,height:small ? 28 : 42)
            .background(tint.opacity(0.12),in:Circle()).accessibilityHidden(true)
    }
}

struct Feedback: View {
    let text: String
    var body: some View {
        Label(text,systemImage:"exclamationmark.circle").font(.callout).foregroundStyle(.red)
            .accessibilityIdentifier("feedback")
    }
}

extension View {
    func addressInput() -> some View {
        keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
    }
}
