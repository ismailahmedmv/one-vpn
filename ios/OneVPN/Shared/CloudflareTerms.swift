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

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                Image(systemName: "doc.text.fill")
                    .font(.system(size: 40))
                    .foregroundStyle(.teal)
                    .accessibilityHidden(true)
                Text("Cloudflare's terms")
                    .font(.title2.weight(.semibold))
                Text("""
                This connection uses Cloudflare's network. When you agree, One VPN registers this device \
                with Cloudflare, and Cloudflare's terms and privacy policy apply.

                You can use Safe DNS without agreeing.
                """)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 10) {
                    Link("Read the terms", destination: CloudflareTerms.termsURL)
                    Link("Read the privacy policy", destination: CloudflareTerms.privacyURL)
                }
                .font(.subheadline.weight(.medium))

                VStack(spacing: 10) {
                    Button(action: onAccept) {
                        Text("Agree and connect")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("cloudflare_terms_agree")
                    Button("Not now", role: .cancel, action: onDecline)
                        .accessibilityIdentifier("cloudflare_terms_decline")
                }
                .controlSize(.large)
            }
            .tint(.teal)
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
}
