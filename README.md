<div align="center">

# Vasl Wizard

**Standalone Cross-Platform Interactive CLI Installer & Updater for Vasl Panel on Cloudflare Workers & Pages**

**[English](README.md)** · **[فارسی (Persian)](README.fa.md)**

</div>

---

**Vasl Wizard** is a completely self-contained, zero-dependency CLI toolkit for deploying and updating [Vasl Panel](https://github.com/MadCoder42/VaslPanel) on **Cloudflare Workers** or **Cloudflare Pages** directly from GitHub Releases — without cloning or building the main repository.

- **Windows (PowerShell 5.1 & PowerShell 7+):** `install.ps1`
- **Linux / macOS (Bash):** `install.sh`

---

## Key Features

- **Cloudflare Login Auto-Detection:** Automatically reuses an existing `wrangler whoami` session (with a numbered multi-account picker that sets `CLOUDFLARE_ACCOUNT_ID`), or guides you through browser OAuth (`wrangler login`) or headless API Token login (`CLOUDFLARE_API_TOKEN`).
- **Full Install & Update Flows:**
  1. **Install** → **Worker** / **Pages**
  2. **Update** → **Worker** *(preserves existing `PANEL_KV` binding and environment variables via `--keep-vars`)* / **Pages** *(preserves Dashboard KV and variable bindings)*
  3. **Switch/Re-login **
- **Automatic Provisioning:** Automatically creates or reuses a KV namespace bound as `PANEL_KV`, sets `compatibility_date = "2025-01-15"`, and enables `nodejs_compat`.
- **OpSec-Safe Neutral Naming:** Press **Enter** on the subdomain/project prompt to auto-generate an innocent 3-part name (e.g., `amber-brook-4821`) and a neutral KV namespace title (`<project>-store`) — strictly free of `vasl`, `panel`, `proxy`, `vpn`, `tunnel`, or `xray` tokens.
- **Custom Panel Path:** Optionally configure `PANEL_PATH` during install (or press **Enter** for default `panel`). When deployment completes, the wizard prints your direct live URL (`https://<host>/<panelPath>`).
- **Verified Downloads & Guaranteed Cleanup:** Downloads `worker.js` or `pages.zip` from GitHub Releases, verifies integrity against `SHA256SUMS.txt` (aborting immediately on mismatch), extracts inside a randomized OS temp folder, and **guarantees deletion of temporary files** (`try/finally` in PowerShell, `trap EXIT INT TERM` in Bash) even on errors or `Ctrl+C`.

---

## Prerequisites

- **Node.js 18+** (includes `npm` and `npx`). If `wrangler` is not installed globally, the wizard automatically uses `npx --yes wrangler`.
- **Windows:** Windows PowerShell 5.1 (built into Windows 10/11) or PowerShell 7+.
- **Linux / macOS:** `bash`, `curl` (or `wget`), `unzip` (or `python3`), and `sha256sum` (Linux) / `shasum` (macOS). **Zero `jq` dependency** — JSON parsing uses `node`.

---

## Usage

### Windows (PowerShell)

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1
```

With a specific release tag:

```powershell
powershell -ExecutionPolicy Bypass -File .\install.ps1 -Version "v1.0.0"
```

### Linux / macOS (Terminal)

```bash
chmod +x ./install.sh
./install.sh
```

With a specific release tag:

```bash
./install.sh --version "v1.0.0"
```

> **Line-Ending Note:** `.gitattributes` enforces Unix LF (`\n`) endings on `*.sh` files so Windows checkouts never corrupt Bash shebangs.

---

## CLI Flags

| Purpose | PowerShell (`install.ps1`) | Bash (`install.sh`) | Default |
| --- | --- | --- | --- |
| Release tag to deploy (`latest` or e.g. `v1.1.0`) | `-Version <tag>` | `--version <tag>` | `latest` |
| Skip startup banner animation | `-NoAnimation` | `--no-animation` | Off (animated in interactive TTY) |
| Print usage and exit | `-Help` | `-h`, `--help` | — |

---

## Cloudflare Authentication Options

On startup, Vasl Wizard runs `wrangler whoami`:

1. **Existing Session (Recommended):** Automatically detects an already signed-in Wrangler session. If multiple Cloudflare accounts are present, a numbered picker lets you select one and exports `CLOUDFLARE_ACCOUNT_ID`.
2. **Browser OAuth (`wrangler login`):** Opens Cloudflare's OAuth authorization flow in your default browser.
3. **API Token (`CLOUDFLARE_API_TOKEN`):** Ideal for headless servers or SSH sessions. Provide a Cloudflare API Token with Workers Scripts, Workers KV Storage, and Cloudflare Pages permissions (plus an optional Account ID).

---

## Security & Cleanup Guarantees

- **SHA-256 Verification:** When `SHA256SUMS.txt` is attached to the release, the wizard hashes the downloaded artifact locally (`Get-FileHash -Algorithm SHA256` on Windows; `sha256sum` / `shasum -a 256` on Linux/macOS) and aborts on any mismatch.
- **Isolated Temp Workspace:** Downloaded artifacts and generated `wrangler.toml` files live exclusively in a randomized OS temp folder (`%TEMP%\vw-*` on Windows, `${TMPDIR:-/tmp}/vw.*` on Linux/macOS) and are always deleted on exit, error, or `Ctrl+C`.
- **Non-Destructive Updates:** Worker updates pass `--keep-vars` and preserve existing `PANEL_KV` bindings; Pages updates deploy directly without overwriting Dashboard KV/var bindings.

---

## Running Tests

This project has **zero npm dependencies** and uses Node.js's built-in test runner (`node --test`). No `npm install` is required:

```bash
npm test
```

The test suite (`tests/wizard-scripts.test.mjs`) validates:
- Zero PowerShell AST syntax errors (`Parser::ParseFile`) and `-Help -NoAnimation` smoke execution on Windows
- Unix LF line endings (zero `\r` bytes), `#!/usr/bin/env bash` shebang, `set -euo pipefail`, and `bash -n` syntax validation
- Shared security, OpSec wordlist cleanliness, `SHA256SUMS.txt` verification, `PANEL_KV` + `nodejs_compat` + `2025-01-15`, `--keep-vars`, and guaranteed temp cleanup invariants across both scripts
