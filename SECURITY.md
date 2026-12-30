# Security Policy

## Supported versions

| Version | Supported |
| --- | --- |
| `main` | Yes |
| Latest `v0.x` release | Yes |
| Older releases | No |

## Reporting a vulnerability

Please do not report security vulnerabilities in public issues.

Report them privately through [GitHub Security Advisories](https://github.com/ralphbibera/tla-swift/security/advisories/new), or email `git@ralphbibera.com` if you cannot use advisories.

Include:

- A description of the issue and its impact
- Minimal reproduction steps (input file, command, platform, and Swift version)
- Any suggested fix or mitigation if known

## Scope

In scope:

- The `tla` CLI binary and `TLA` Swift library (including command/process execution for solver backends)
- `install.sh` and SHA-256 checksum verification of release archives
- Release packaging and checksum files in `.github/workflows/release.yml`
- The composite GitHub Action in `action.yml`

Out of scope:

- Bugs in external prover binaries (Z3, Zenon, Isabelle, LS4) — report those upstream
- Soundness bugs or model-checking mismatches that do not cross a security boundary — file a normal bug report
