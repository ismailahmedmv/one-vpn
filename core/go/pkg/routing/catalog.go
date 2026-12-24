package routing

import (
	"encoding/json"
	"fmt"
	"os"

	"github.com/ismailahmedmv/one-vpn/core/go/pkg/config"
)

// ServerNode describes a zero-server free route from free-bootstrap-catalog.json.
type ServerNode struct {
	ID                 string   `json:"id"`
	Name               string   `json:"name"`
	CountryCode        string   `json:"countryCode"`
	City               string   `json:"city"`
	EndpointHint       string   `json:"endpointHint"`
	Protocols          []string `json:"protocols"`
	StealthRecommended bool     `json:"stealthRecommended"`
	FreeTier           bool     `json:"freeTier"`
	ZeroServerCost     bool     `json:"zeroServerCost"`
}

// BootstrapTactics describes failover timing and protocol ordering from the catalog.
type BootstrapTactics struct {
	HandshakeTimeoutMs         int      `json:"handshakeTimeoutMs"`
	StaggerDelayMs             int      `json:"staggerDelayMs"`
	TLSFragment                bool     `json:"tlsFragment"`
	ReplayLastKnownGood        bool     `json:"replayLastKnownGood"`
	AutoHotSwapOnNetworkChange bool     `json:"autoHotSwapOnNetworkChange"`
	FullMaskFailoverOrder      []string `json:"fullMaskFailoverOrder"`
	FullSpeedFailoverOrder     []string `json:"fullSpeedFailoverOrder"`
}

// BootstrapCatalog mirrors tools/routing/free-bootstrap-catalog.json.
type BootstrapCatalog struct {
	SchemaVersion        int              `json:"schemaVersion"`
	ZeroServerCost       bool             `json:"zeroServerCost"`
	BootstrapPlaceholder bool             `json:"bootstrapPlaceholder"`
	SignatureNote        string           `json:"signatureNote,omitempty"`
	Tactics              BootstrapTactics `json:"tactics"`
	Servers              []ServerNode     `json:"servers"`
}

// LoadEmbeddedCatalog decodes the embedded zero-server free bootstrap catalog.
func LoadEmbeddedCatalog() (*BootstrapCatalog, error) {
	data, err := embeddedLists.ReadFile("lists/free-bootstrap-catalog.json")
	if err != nil {
		return nil, fmt.Errorf("read embedded catalog: %w", err)
	}
	return parseCatalog(data)
}

// LoadCatalogFromFile decodes a free-bootstrap-catalog.json file from disk.
func LoadCatalogFromFile(path string) (*BootstrapCatalog, error) {
	data, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("read catalog %q: %w", path, err)
	}
	return parseCatalog(data)
}

func parseCatalog(data []byte) (*BootstrapCatalog, error) {
	var cat BootstrapCatalog
	if err := json.Unmarshal(data, &cat); err != nil {
		return nil, fmt.Errorf("decode catalog: %w", err)
	}
	if cat.SchemaVersion != 1 || len(cat.Servers) == 0 {
		return nil, fmt.Errorf("invalid catalog schemaVersion=%d servers=%d", cat.SchemaVersion, len(cat.Servers))
	}
	return &cat, nil
}

// RouteByID returns the matching zero-server ServerNode or nil if not found.
func (c *BootstrapCatalog) RouteByID(id string) *ServerNode {
	if c == nil {
		return nil
	}
	for i := range c.Servers {
		if c.Servers[i].ID == id {
			cp := c.Servers[i]
			cp.Protocols = append([]string(nil), cp.Protocols...)
			return &cp
		}
	}
	return nil
}

// ProtocolsForNode converts a ServerNode's protocol strings into typed config.Protocols.
func ProtocolsForNode(node *ServerNode) []config.Protocol {
	if node == nil {
		return nil
	}
	out := make([]config.Protocol, 0, len(node.Protocols))
	for _, raw := range node.Protocols {
		p := config.Protocol(raw)
		if p.Valid() {
			out = append(out, p)
		}
	}
	return out
}
