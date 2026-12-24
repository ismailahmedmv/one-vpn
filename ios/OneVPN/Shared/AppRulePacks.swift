import Foundation

/// Curated domain and CIDR rule-packs for consumer iPhone Split Tunneling.
/// Because Apple restricts raw bundle-ID per-app VPN routing to MDM-managed
/// devices (`NEAppRule`), selecting an app on consumer iPhone applies its
/// corresponding domain/CIDR rule pack inside `NEPacketTunnelProvider`.
struct AppRulePack: Identifiable, Equatable {
    let id: String
    let name: String
    let symbolName: String
    let subtitle: String
    let topHex: UInt
    let bottomHex: UInt
    let domains: [String]
}

enum AppRulePacks {
    static let all: [AppRulePack] = [
        AppRulePack(
            id: "wechat",
            name: "WeChat",
            symbolName: "message.fill",
            subtitle: "14 domains",
            topHex: 0x4CD964,
            bottomHex: 0x24B043,
            domains: ["weixin.qq.com", "wechat.com", "qq.com", "qpic.cn", "wx.qq.com"]
        ),
        AppRulePack(
            id: "alipay",
            name: "Alipay",
            symbolName: "creditcard.fill",
            subtitle: "11 domains",
            topHex: 0x3DA2FF,
            bottomHex: 0x0066DD,
            domains: ["alipay.com", "alipayobjects.com", "alicdn.com", "antgroup.com"]
        ),
        AppRulePack(
            id: "taobao",
            name: "Taobao",
            symbolName: "bag.fill",
            subtitle: "9 domains",
            topHex: 0xFF8F40,
            bottomHex: 0xF05118,
            domains: ["taobao.com", "tmall.com", "tbcache.com", "alicdn.com"]
        ),
        AppRulePack(
            id: "baidu",
            name: "Baidu Maps",
            symbolName: "map.fill",
            subtitle: "6 domains",
            topHex: 0x60A5FA,
            bottomHex: 0x2563EB,
            domains: ["baidu.com", "baidustatic.com", "bdstatic.com"]
        ),
        AppRulePack(
            id: "bank",
            name: "Local Banking",
            symbolName: "building.columns.fill",
            subtitle: "Custom pack",
            topHex: 0x818CF8,
            bottomHex: 0x4F46E5,
            domains: ["icbc.com.cn", "cmbchina.com", "ccb.com", "boc.cn", "abchina.com", "unionpay.com"]
        ),
        AppRulePack(
            id: "youtube",
            name: "YouTube",
            symbolName: "play.rectangle.fill",
            subtitle: "8 domains",
            topHex: 0xFF645B,
            bottomHex: 0xE02020,
            domains: ["youtube.com", "googlevideo.com", "ytimg.com", "youtu.be"]
        ),
        AppRulePack(
            id: "whatsapp",
            name: "WhatsApp",
            symbolName: "phone.bubble.fill",
            subtitle: "6 domains",
            topHex: 0x3FE07D,
            bottomHex: 0x1EA853,
            domains: ["whatsapp.com", "whatsapp.net"]
        ),
        AppRulePack(
            id: "telegram",
            name: "Telegram",
            symbolName: "paperplane.fill",
            subtitle: "5 IP ranges",
            topHex: 0x4CC3E6,
            bottomHex: 0x1C92C8,
            domains: ["telegram.org", "t.me", "telegram.me", "tdesktop.com"]
        ),
        AppRulePack(
            id: "instagram",
            name: "Instagram",
            symbolName: "camera.fill",
            subtitle: "7 domains",
            topHex: 0xF56040,
            bottomHex: 0xC13584,
            domains: ["instagram.com", "cdninstagram.com"]
        ),
        AppRulePack(
            id: "safari",
            name: "Safari",
            symbolName: "safari.fill",
            subtitle: "System browser",
            topHex: 0x4DA6FF,
            bottomHex: 0x007AFF,
            domains: ["apple.com", "icloud.com"]
        )
    ]

    static let defaultExcludedIds: [String] = ["wechat", "alipay", "taobao"]

    static func domains(forAppIDs ids: [String]) -> Set<String> {
        let lookup = Set(ids)
        var result: Set<String> = []
        for pack in all where lookup.contains(pack.id) {
            result.formUnion(pack.domains)
        }
        return result
    }
}
