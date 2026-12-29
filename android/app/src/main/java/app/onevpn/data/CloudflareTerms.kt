package app.onevpn.data

/**
 * Registering a device with Cloudflare accepts Cloudflare's terms, so the user
 * must read and accept them before the first connection that needs it.
 */
object CloudflareTerms {
    /**
     * Date on Cloudflare's terms. Change it when they change, and every app asks again.
     * Keep in step with `CloudflareTerms.swift`.
     */
    const val VERSION = "2024-10-18"
    const val TERMS_URL = "https://www.cloudflare.com/application/terms/"
    const val PRIVACY_URL = "https://www.cloudflare.com/application/privacypolicy/"
}
