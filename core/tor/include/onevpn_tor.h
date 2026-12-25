#ifndef ONEVPN_TOR_H
#define ONEVPN_TOR_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/**
 * Starts an embedded Arti Tor SOCKS5 proxy bound strictly to 127.0.0.1.
 *
 * @param state_dir    Persistent state directory (must be non-null UTF-8).
 * @param cache_dir    Cache directory (must be non-null UTF-8).
 * @param exit_country Optional ISO 3166-1 alpha-2 country code (e.g. "US", "DE").
 *                     Pass NULL or "" to allow any exit country.
 * @param out_port     Receives the bound loopback TCP port on success.
 * @param err_buf      Optional buffer receiving a NUL-terminated error message.
 * @param err_len      Length of err_buf in bytes.
 * @return Opaque handle on success, or NULL on failure.
 */
void *onevpn_tor_start(
    const char *state_dir,
    const char *cache_dir,
    const char *exit_country,
    uint16_t *out_port,
    char *err_buf,
    size_t err_len
);

bool onevpn_tor_is_running(const void *handle);

void onevpn_tor_stop(void *handle);

const char *onevpn_tor_version(void);

#ifdef __cplusplus
}
#endif

#endif /* ONEVPN_TOR_H */
