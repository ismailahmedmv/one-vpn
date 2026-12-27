package daemon

import (
	"encoding/base64"
	"errors"
	"fmt"
	"runtime"
	"strings"
	"syscall"
	"unsafe"
)

const (
	dpapiPrefix = "dpapi:"

	// cryptProtectUIForbidden makes DPAPI fail instead of showing a prompt.
	cryptProtectUIForbidden = 0x1
)

var (
	crypt32                = syscall.NewLazyDLL("crypt32.dll")
	procCryptProtectData   = crypt32.NewProc("CryptProtectData")
	procCryptUnprotectData = crypt32.NewProc("CryptUnprotectData")
)

type dataBlob struct {
	size uint32
	data *byte
}

// sealSecret encrypts with Windows DPAPI: only this Windows account can decrypt it.
func sealSecret(secret string) (string, error) {
	out, err := callDPAPI(procCryptProtectData, []byte(secret))
	if err != nil {
		return "", err
	}
	return dpapiPrefix + base64.StdEncoding.EncodeToString(out), nil
}

func openSecret(sealed string) (string, error) {
	if secret, ok := strings.CutPrefix(sealed, plainPrefix); ok {
		return secret, nil
	}
	encoded, ok := strings.CutPrefix(sealed, dpapiPrefix)
	if !ok {
		return "", errors.New("unknown profile protection")
	}
	data, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil {
		return "", err
	}
	out, err := callDPAPI(procCryptUnprotectData, data)
	return string(out), err
}

func callDPAPI(proc *syscall.LazyProc, input []byte) ([]byte, error) {
	if len(input) == 0 {
		return nil, errors.New("nothing to protect")
	}
	if err := proc.Find(); err != nil {
		return nil, err
	}
	in := dataBlob{size: uint32(len(input)), data: &input[0]}
	var out dataBlob
	ok, _, err := proc.Call(
		uintptr(unsafe.Pointer(&in)), 0, 0, 0, 0,
		cryptProtectUIForbidden,
		uintptr(unsafe.Pointer(&out)),
	)
	runtime.KeepAlive(input)
	if ok == 0 {
		return nil, fmt.Errorf("%s: %w", proc.Name, err)
	}
	defer syscall.LocalFree(syscall.Handle(unsafe.Pointer(out.data)))
	return append([]byte(nil), unsafe.Slice(out.data, out.size)...), nil
}
