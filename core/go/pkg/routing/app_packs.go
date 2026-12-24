package routing

import "strings"

// AppRulePack maps a popular app category to its curated domain suffixes for
// split tunneling across desktop and mobile platforms.
type AppRulePack struct {
	ID       string   `json:"id"`
	Name     string   `json:"name"`
	Subtitle string   `json:"subtitle"`
	Domains  []string `json:"domains"`
}

var curatedAppPacks = []AppRulePack{
	{
		ID:       "wechat",
		Name:     "WeChat",
		Subtitle: "14 domains",
		Domains:  []string{"weixin.qq.com", "wechat.com", "qq.com", "qpic.cn", "wx.qq.com"},
	},
	{
		ID:       "alipay",
		Name:     "Alipay",
		Subtitle: "11 domains",
		Domains:  []string{"alipay.com", "alipayobjects.com", "alicdn.com", "antgroup.com"},
	},
	{
		ID:       "taobao",
		Name:     "Taobao",
		Subtitle: "9 domains",
		Domains:  []string{"taobao.com", "tmall.com", "tbcache.com", "alicdn.com"},
	},
	{
		ID:       "baidu",
		Name:     "Baidu Maps",
		Subtitle: "6 domains",
		Domains:  []string{"baidu.com", "baidustatic.com", "bdstatic.com"},
	},
	{
		ID:       "bank",
		Name:     "Local Banking",
		Subtitle: "Custom pack",
		Domains:  []string{"icbc.com.cn", "cmbchina.com", "ccb.com", "boc.cn", "abchina.com", "unionpay.com"},
	},
	{
		ID:       "youtube",
		Name:     "YouTube",
		Subtitle: "8 domains",
		Domains:  []string{"youtube.com", "googlevideo.com", "ytimg.com", "youtu.be"},
	},
	{
		ID:       "whatsapp",
		Name:     "WhatsApp",
		Subtitle: "6 domains",
		Domains:  []string{"whatsapp.com", "whatsapp.net"},
	},
	{
		ID:       "telegram",
		Name:     "Telegram",
		Subtitle: "5 IP ranges",
		Domains:  []string{"telegram.org", "t.me", "telegram.me", "tdesktop.com"},
	},
	{
		ID:       "instagram",
		Name:     "Instagram",
		Subtitle: "7 domains",
		Domains:  []string{"instagram.com", "cdninstagram.com"},
	},
	{
		ID:       "safari",
		Name:     "Safari",
		Subtitle: "System browser",
		Domains:  []string{"apple.com", "icloud.com"},
	},
}

// domainToAppIDs pre-indexes every curated app-pack domain to its owning pack IDs
// so MatchesAppPacks runs in O(labels) with zero per-lookup allocations.
var domainToAppIDs map[string][]string

func init() {
	domainToAppIDs = make(map[string][]string, 48)
	for _, pack := range curatedAppPacks {
		for _, d := range pack.Domains {
			norm := Normalize(d)
			if norm != "" {
				domainToAppIDs[norm] = append(domainToAppIDs[norm], pack.ID)
			}
		}
	}
}

// AllAppPacks returns a copy of all curated app rule packs.
func AllAppPacks() []AppRulePack {
	out := make([]AppRulePack, len(curatedAppPacks))
	for i, pack := range curatedAppPacks {
		cp := pack
		cp.Domains = append([]string(nil), pack.Domains...)
		out[i] = cp
	}
	return out
}

// DefaultExcludedAppIDs returns the default split-tunnel app exclusions matching iOS/Android.
func DefaultExcludedAppIDs() []string {
	return []string{"wechat", "alipay", "taobao"}
}

// DomainsForAppIDs returns the normalized union of domain suffixes for the given app pack IDs.
func DomainsForAppIDs(ids []string) map[string]struct{} {
	if len(ids) == 0 {
		return nil
	}
	selected := make(map[string]struct{}, len(ids))
	for _, id := range ids {
		selected[strings.ToLower(strings.TrimSpace(id))] = struct{}{}
	}
	out := make(map[string]struct{})
	for _, pack := range curatedAppPacks {
		if _, ok := selected[pack.ID]; ok {
			for _, d := range pack.Domains {
				if norm := Normalize(d); norm != "" {
					out[norm] = struct{}{}
				}
			}
		}
	}
	return out
}

// matchesSelectedApps walks dot-separated labels of normalizedHost in O(labels)
// without heap allocations to check whether any selected app pack owns the host.
func matchesSelectedApps(normalizedHost string, selectedAppIDs []string) bool {
	if normalizedHost == "" || len(selectedAppIDs) == 0 {
		return false
	}
	candidate := normalizedHost
	for {
		if owners, ok := domainToAppIDs[candidate]; ok {
			for _, owner := range owners {
				for _, sel := range selectedAppIDs {
					if owner == sel {
						return true
					}
				}
			}
		}
		dot := strings.IndexByte(candidate, '.')
		if dot < 0 || dot == len(candidate)-1 {
			return false
		}
		candidate = candidate[dot+1:]
	}
}
