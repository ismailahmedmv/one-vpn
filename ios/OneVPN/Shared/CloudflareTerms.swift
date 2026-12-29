import SwiftUI

/// Registering a device with Cloudflare accepts Cloudflare's terms, so the user
/// must read and accept them before the first connection that needs it.
enum CloudflareTerms {
    /// Date on Cloudflare's terms. Change it when they change, and every app asks again.
    /// Keep in step with `CloudflareTerms.kt`.
    static let version = "2024-10-18"
    static let termsURL = URL(string: "https://www.cloudflare.com/application/terms/")!
    static let privacyURL = URL(string: "https://www.cloudflare.com/application/privacypolicy/")!
}

struct CloudflareTermsView: View {
    let onAccept: () -> Void
    let onDecline: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(OnePalette.teal(for: colorScheme))
                    .accessibilityHidden(true)
                Text("Cloudflare's terms")
                    .font(.title2.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("""
                This connection uses Cloudflare's network. When you agree, One VPN registers this device \
                with Cloudflare, and Cloudflare's terms and privacy policy apply.

                You can use Safe DNS without agreeing.
                """)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 0) {
                    link("Read the terms", to: CloudflareTerms.termsURL)
                    link("Read the privacy policy", to: CloudflareTerms.privacyURL)
                }
                .font(.subheadline.weight(.medium))

                VStack(spacing: 10) {
                    Button(action: onAccept) {
                        Text("Agree and connect")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(OnePalette.tealLight) // dark enough for white text in both themes
                    .accessibilityIdentifier("cloudflare_terms_agree")
                    Button("Not now", role: .cancel, action: onDecline)
                        .accessibilityIdentifier("cloudflare_terms_decline")
                }
                .controlSize(.large)
            }
            .tint(OnePalette.teal(for: colorScheme))
            .padding(28)
            .frame(maxWidth: 440)
            .frame(maxWidth: .infinity)
        }
        #if os(macOS)
        .frame(width: 440, height: 400)
        #else
        .presentationDetents([.medium, .large])
        #endif
    }

    private func link(_ title: String, to url: URL) -> some View {
        Link(destination: url) {
            Text(title)
                #if os(iOS)
                .frame(minHeight: 44)
                #else
                .frame(minHeight: 24)
                #endif
                .contentShape(Rectangle())
        }
    }
}
