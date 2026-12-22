import SwiftUI

/// Reusable alert description so a screen can show different dialogs from one modifier.
struct AppAlert: Identifiable {
    let id = UUID()
    var title: String
    var message: String
    var primaryTitle: String = L10n.t("ok")
    var primaryDestructive = false
    var primaryAction: (() -> Void)?
    var secondaryTitle: String?
    var secondaryAction: (() -> Void)?
}

extension View {
    func appAlert(_ alert: Binding<AppAlert?>) -> some View {
        return self.alert(item: alert) { item in
            if let secondary = item.secondaryTitle {
                let primary: Alert.Button = item.primaryDestructive
                    ? .destructive(Text(item.primaryTitle), action: { item.primaryAction?() })
                    : .default(Text(item.primaryTitle), action: { item.primaryAction?() })
                return Alert(title: Text(item.title),
                             message: Text(item.message),
                             primaryButton: primary,
                             secondaryButton: .cancel(Text(secondary), action: {
                                 item.secondaryAction?()
                             }))
            }
            let button: Alert.Button = item.primaryDestructive
                ? .destructive(Text(item.primaryTitle), action: { item.primaryAction?() })
                : .default(Text(item.primaryTitle), action: { item.primaryAction?() })
            return Alert(title: Text(item.title), message: Text(item.message), dismissButton: button)
        }
    }
}

/// Small floating toast used for copy/save confirmations.
struct ToastPill: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundColor(.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(
                Capsule(style: .continuous)
                    .fill(Color.black.opacity(0.82))
            )
            .overlay(
                Capsule(style: .continuous)
                    .stroke(Theme.mint.opacity(0.35), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.35), radius: 12, y: 4)
            .padding(.horizontal, 20)
    }
}
