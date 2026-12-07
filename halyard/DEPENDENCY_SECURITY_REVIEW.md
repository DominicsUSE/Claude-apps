# Dependency security review (round 3)

Date: 2026-12-07. Reviewed by the project's maintainer tooling (no
independent auditor). Nothing here is a claim that the dependencies are
free of vulnerabilities, only a record of what was checked, how, and with
what result.

## What "109 vulnerabilities" refers to

When this branch is pushed, GitHub prints *"GitHub found 109
vulnerabilities on DominicsUSE/Claude-apps's default branch (41 high, 48
moderate, 20 low)"*. The Dependabot alerts API answers 403 to the token
this work runs with, so the alert list itself could not be read. What
could be checked:

- The default branch (`claude/teen-social-app-ui-vy3p32`) **contains no
  Halyard code**. It holds other projects: `money-charted`, `pulse`,
  `realestate-globe`, `siteless`.
- Its lockfiles, audited with `npm audit` against the npm advisory
  database on 2026-12-07:

  | Project on the default branch | critical | high | moderate | low |
  |---|---|---|---|---|
  | `money-charted/package-lock.json` | 1 | 12 | 2 | 0 |
  | `realestate-globe/mac/package-lock.json` | 1 | 3 | 3 | 0 |
  | `siteless/desktop/package-lock.json` | 1 | 4 | 12 | 0 |

  These 39 npm findings are a subset of the 109 alerts (Dependabot counts
  per manifest and per advisory, and may cover ecosystems `npm audit`
  does not). **They are open on the default branch and are not Halyard's.**
  This work may only push to its own branch, so it did not change them.
  Fixing them belongs to the owners of those projects.
- **Not resolved by this work, not claimed resolved.**

## Halyard's own dependencies (this branch)

### Go (client service, CLI, control plane, node, root tool)

- `govulncheck v1.10.0` runs in CI on every push, for the Linux build and
  again with `GOOS=windows` (the service, WFP guard and pipe code exist
  only there). Result on the latest run of this branch: **"No
  vulnerabilities found"** for both (CI job "Tests, end-to-end and
  security scans (Linux)").
- govulncheck reports only vulnerabilities in code paths the program can
  reach, from the Go vulnerability database. It does not find unknown
  bugs.
- Toolchain: Go 1.26.11 (`go.mod`), current patch release at the time of
  writing.
- Module checksums are verified by `go.sum` and the Go checksum database.

### Desktop app (Electron)

`desktop/package.json` has **no runtime dependencies**: every package is a
`devDependency`. Electron's own runtime is bundled into the installer; the
other packages are build tools, fonts, flag images and map data copied in
at build time.

- Electron **45.6.1**, which is `npm view electron version` (the newest
  stable release) on 2026-12-07. Electron security fixes arrive with
  Chromium updates; staying on the newest stable line is the mitigation.
- `npm audit` (2026-12-07): **0 critical, 0 high, 11 moderate, 0 low**.
  CI fails on any high or critical (`npm audit --audit-level=high`).

The 11 moderate findings are three advisories, all inside
`electron-builder` 26.18.1 (the installer builder, the newest `latest`
release; 27 exists only as alpha):

| Advisory | Package (as installed) | Where it runs | Exposure in Halyard | Decision |
|---|---|---|---|---|
| GHSA-c6wh-w8c3-cv3g: an absolute `ignore` pattern is bypassed when the root path contains braces | `glob` 7.2.3 via `@electron/asar`, `rimraf`, `temp` | Build machine only, while packing the app | Halyard's build paths contain no braces and the ignore patterns are the project's own. Not reachable by a user or attacker of the installed app. | **Open, accepted.** The fixed `glob` lines (>14.0.5) are different major versions with a different API; forcing them under `@electron/asar` 3.x would break packing. |
| GHSA-g3hv-75wg-m249: ReDoS through brace/glob amplification | `minimatch` 9.0.9 via `@electron/universal` | Build machine only; `@electron/universal` merges macOS x64/arm64 builds | Halyard builds no macOS universal app. Patterns are the project's own. | **Open, accepted.** |
| GHSA-c859-jr93-m5j4: `minimatch.escape()` output matches more or less than the literal | `minimatch` 9.0.9 (same path) | Same | `escape()` is not called on untrusted input during the build. | **Open, accepted.** |

`npm audit fix --force` would "fix" all three by **downgrading**
`electron-builder` to 24.13.3, an older major line. That was not done:
the brief forbids blind or incompatible changes, and an older installer
builder is a worse trade than build-time-only moderate findings. The
advisories will be resolved by a stable `electron-builder` release that
updates `@electron/asar`/`@electron/universal`; re-run `npm audit` when it
ships.

### CI actions and downloaded tools

Pinned by full commit SHA (actions) or by SHA-256 (gitleaks,
wireguard-nt), as recorded in `.github/workflows/halyard.yml`. Dependabot
cannot watch them from this branch: a `dependabot.yml` only takes effect
on the default branch, which this work does not change.

## Summary

| Item | Status |
|---|---|
| Alerts on the default branch (other projects) | **Open on the default branch; not Halyard code; not changed by this work** |
| Go dependencies (Linux and Windows builds) | No known reachable vulnerabilities (govulncheck, CI) |
| Electron runtime | Newest stable (45.6.1) |
| electron-builder build-time moderate advisories (3 advisories, 11 package entries) | Open; accepted with the exposure analysis above; no downgrade |
| High or critical npm advisories in Halyard | None (enforced by CI) |
