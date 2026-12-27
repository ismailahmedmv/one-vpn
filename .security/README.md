# Security scan baselines

`.github/workflows/security-scan.yml` runs four scanners on every push and pull
request. Findings recorded in this directory are accepted. Anything else fails CI.

| Scanner | Version | Scope | Baseline |
| --- | --- | --- | --- |
| gitleaks | 8.24.2 | Full git history | `gitleaks-baseline.json` |
| govulncheck | v1.11.0 | `core/go`, `core/mobile` | `govulncheck-baseline.json` |
| cargo-audit | 0.22.0 | `core/tor/Cargo.lock` | `cargo-audit-baseline.json` |
| OSV-Scanner | v2.0.1 | All supported manifests and lockfiles | `osv-scanner.toml` |

## Handling a new finding

1. Fix it if possible: upgrade the dependency or remove the affected code.
2. Only baseline a finding after review, and explain why in the pull request.
3. Remove baseline entries once the underlying issue is fixed.

The same vulnerability may be reported by OSV-Scanner and a language-specific
scanner. If so, it needs an entry in both baselines.

## gitleaks

Revoke and rotate any real credential first. A baseline entry only silences the
report; the value remains in git history.

After reviewing every finding, regenerate the baseline from the repository root:

```sh
gitleaks git --redact --no-banner --exit-code 0 \
  --report-format json \
  --report-path .security/gitleaks-baseline.json
```

Always keep `--redact`, so that secret values are not written to the baseline.
This command accepts all current findings, so review the diff before committing.

## govulncheck

Add the Go vulnerability ID to `ignored_ids`:

```json
{
  "ignored_ids": ["GO-0000-0000"]
}
```

An ID applies to both Go modules. All finding levels block, including
vulnerabilities in required modules whose affected code is never called.

Standard library findings are normally fixed by raising the Go version in
the module's `go.mod`.

## cargo-audit

Add the RustSec ID to `ignored_ids`:

```json
{
  "ignored_ids": ["RUSTSEC-0000-0000"]
}
```

Only vulnerabilities block. Warnings, such as unmaintained or yanked crates, do not.

## OSV-Scanner

Add an `[[IgnoredVulns]]` entry to `osv-scanner.toml` using the template in that
file. Always set `reason`, and preferably `ignoreUntil`.

Exit codes: 0 is clean, 1 means new vulnerabilities, and 128 means no packages
were found (reported as a warning). Any other code fails the job.

## Updating scanner versions

Versions are pinned in the `env` block of the workflow. Update the table above
in the same change.
