package onevpncore

import (
	"reflect"
	"testing"
)

func TestParseDNSServers(t *testing.T) {
	cases := []struct {
		name string
		in   string
		want []string
	}{
		{"empty fallback", "", []string{"1.1.1.1", "1.0.0.1", "8.8.8.8"}},
		{"whitespace and invalid", " , not-an-ip , 999.1.1.1 ", []string{"1.1.1.1", "1.0.0.1", "8.8.8.8"}},
		{"dedup and trim", " 114.5.5.77 , 114.5.5.5,114.5.5.77 ", []string{"114.5.5.77", "114.5.5.5"}},
		{"ipv6 literal", "2606:4700:4700::1111, 1.1.1.1", []string{"2606:4700:4700::1111", "1.1.1.1"}},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got := parseDNSServers(tc.in)
			if !reflect.DeepEqual(got, tc.want) {
				t.Fatalf("parseDNSServers(%q) = %v, want %v", tc.in, got, tc.want)
			}
		})
	}
}
