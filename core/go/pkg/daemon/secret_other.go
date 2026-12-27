//go:build !windows

package daemon

import (
	"errors"
	"strings"
)

// sealSecret relies on the state file being readable by its owner only (0600),
// as WireGuard's own configuration files do.
func sealSecret(secret string) (string, error) {
	return plainPrefix + secret, nil
}

func openSecret(sealed string) (string, error) {
	secret, ok := strings.CutPrefix(sealed, plainPrefix)
	if !ok {
		return "", errors.New("profile was saved on another system")
	}
	return secret, nil
}
