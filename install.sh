#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Vasl Wizard — Interactive Cloudflare Workers & Pages Installer / Updater
# Platform: Linux & macOS (Bash 3.2+, zero jq dependency)
# ==============================================================================

GITHUB_REPO="https://github.com/MadCoder42/VaslPanel"
RELEASE_VERSION="latest"
NO_ANIMATION=0

# Deployment defaults
COMPATIBILITY_DATE="2025-01-15"
COMPATIBILITY_FLAG="nodejs_compat"
KV_BINDING_NAME="PANEL_KV"
DEFAULT_PANEL_PATH="panel"

# Global runtime state
TEMP_DIR=""
CURSOR_HIDDEN=0
WRANGLER_USE_NPX=0
HTTP_CLIENT=""
ZIP_TOOL=""
SHA_TOOL=""
RESOLVED_RELEASE_TAG=""

# Cloudflare session state
CF_LOGGED_IN=0
CF_EMAIL=""
CF_AUTH_TYPE=""
CF_ACCOUNT_ID="${CLOUDFLARE_ACCOUNT_ID:-}"
CF_ACCOUNT_NAME=""

# OpSec-safe neutral wordlist (strictly free of sensitive/product terms)
NEUTRAL_ADJECTIVES=(
  amber ashen autumn birch bright brisk calm cedar
  clear cobalt coral crisp dawn ember frost gentle
  golden hazel ivory jade linen maple misty mossy
  olive opal quiet rustic sable silver slate sunny
  velvet warm willow winter
)

NEUTRAL_NOUNS=(
  acorn alder brook canyon cliff cloud cove creek
  crest delta dune fern field finch fjord flint
  glade grove harbor heath heron hill inlet isle
  knoll lagoon larch lark meadow mesa pebble pine
  pond quartz reef ridge river shore spruce stone
  stream trail vale valley
)

# ==============================================================================
# ANSI Styling & Cleanup
# ==============================================================================
USE_COLOR=0
if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-}" != "dumb" ]; then
  USE_COLOR=1
fi

if [ "$USE_COLOR" -eq 1 ]; then
  C_RESET=$'\033[0m'
  C_BOLD=$'\033[1m'
  C_DIM=$'\033[2m'
  C_RED=$'\033[1;31m'
  C_GREEN=$'\033[1;32m'
  C_YELLOW=$'\033[1;33m'
  C_BLUE=$'\033[1;34m'
  C_MAGENTA=$'\033[1;35m'
  C_CYAN=$'\033[1;36m'
  C_WHITE=$'\033[1;37m'
  C_BCYAN=$'\033[1;96m'
  C_BBLUE=$'\033[1;94m'
  C_BMAGENTA=$'\033[1;95m'
  C_BGREEN=$'\033[1;92m'
  C_BYELLOW=$'\033[1;93m'
else
  C_RESET=""
  C_BOLD=""
  C_DIM=""
  C_RED=""
  C_GREEN=""
  C_YELLOW=""
  C_BLUE=""
  C_MAGENTA=""
  C_CYAN=""
  C_WHITE=""
  C_BCYAN=""
  C_BBLUE=""
  C_BMAGENTA=""
  C_BGREEN=""
  C_BYELLOW=""
fi

cleanup_temp_dir() {
  if [ -n "${TEMP_DIR:-}" ] && [ -d "$TEMP_DIR" ]; then
    rm -rf "$TEMP_DIR"
  fi
  TEMP_DIR=""
}

cleanup() {
  if [ "${CURSOR_HIDDEN:-0}" -eq 1 ]; then
    printf '\033[?25h' 2>/dev/null || true
    CURSOR_HIDDEN=0
  fi
  cleanup_temp_dir
}

trap cleanup EXIT INT TERM

create_temp_dir() {
  cleanup_temp_dir
  TEMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/vw.XXXXXXXXXX")"
  trap cleanup EXIT INT TERM
}

# ==============================================================================
# CLI Usage & Argument Parsing
# ==============================================================================
print_usage() {
  cat <<'EOF'
Vasl Wizard — Interactive Cloudflare Workers & Pages Installer / Updater

Usage:
  ./install.sh [options]

Options:
  --version <tag|latest>    Release version tag to deploy (default: latest)
  --no-animation            Disable startup ASCII banner animation
  -h, --help                Show this help message and exit

Examples:
  ./install.sh
  ./install.sh --version v1.2.0
  ./install.sh --no-animation
EOF
}

parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --version)
        if [ "$#" -lt 2 ] || [ -z "${2:-}" ]; then
          printf '%sError:%s --version requires a value.\n' "$C_RED" "$C_RESET" >&2
          exit 1
        fi
        RELEASE_VERSION="$2"
        shift 2
        ;;
      --version=*)
        RELEASE_VERSION="${1#--version=}"
        if [ -z "$RELEASE_VERSION" ]; then
          printf '%sError:%s --version requires a value.\n' "$C_RED" "$C_RESET" >&2
          exit 1
        fi
        shift
        ;;
      --no-animation)
        NO_ANIMATION=1
        shift
        ;;
      -h|--help)
        print_usage
        exit 0
        ;;
      *)
        printf '%sError:%s Unknown option: %s\n\n' "$C_RED" "$C_RESET" "$1" >&2
        print_usage >&2
        exit 1
        ;;
    esac
  done
}

# ==============================================================================
# UI Helpers & Animated ASCII Art Banner
# ==============================================================================
info() {
  printf '%s[i]%s %s\n' "$C_CYAN" "$C_RESET" "$1"
}

success() {
  printf '%s[✓]%s %s\n' "$C_GREEN" "$C_RESET" "$1"
}

warn() {
  printf '%s[!]%s %s\n' "$C_YELLOW" "$C_RESET" "$1"
}

error_msg() {
  printf '%s[✗]%s %s\n' "$C_RED" "$C_RESET" "$1" >&2
}

BANNER_LINES=(
  ' __     __        _   __        ___                  _ '
  ' \ \   / /_ _ ___| |  \ \      / (_)______ _ _ __ __| |'
  '  \ \ / / _` / __| |   \ \ /\ / /| |_  / _` | '\''__/ _` |'
  '   \ V / (_| \__ \ |    \ V  V / | |/ / (_| | | | (_| |'
  '    \_/ \__,_|___/_|     \_/\_/  |_/___\__,_|_|  \__,_|'
)

render_banner_frame() {
  local offset="$1"
  local palette=()
  if [ "$USE_COLOR" -eq 1 ]; then
    palette=(
      $'\033[1;96m'
      $'\033[1;36m'
      $'\033[1;94m'
      $'\033[1;95m'
      $'\033[1;35m'
      $'\033[1;92m'
    )
  else
    palette=("" "" "" "" "" "")
  fi
  local plen="${#palette[@]}"
  local i color_idx
  for i in 0 1 2 3 4; do
    color_idx=$(( (i + offset) % plen ))
    printf '%s%s%s\n' "${palette[$color_idx]}" "${BANNER_LINES[$i]}" "$C_RESET"
  done
  color_idx=$(( (5 + offset) % plen ))
  printf '%s  ───────────────────────────────────────────────────────%s\n' "${palette[$color_idx]}" "$C_RESET"
  printf '  %sCloudflare Workers & Pages Installer / Updater%s\n' "$C_DIM" "$C_RESET"
}

play_banner_animation() {
  printf '\n'
  if [ "$USE_COLOR" -eq 1 ] && [ -t 1 ] && [ "$NO_ANIMATION" -eq 0 ]; then
    printf '\033[?25l'
    CURSOR_HIDDEN=1
    local frame
    for frame in 0 1 2 3 4 5 6 7 8; do
      if [ "$frame" -gt 0 ]; then
        printf '\033[7A'
      fi
      render_banner_frame "$frame"
      sleep 0.11 2>/dev/null || true
    done
    printf '\033[7A'
    render_banner_frame 0
    printf '\033[?25h'
    CURSOR_HIDDEN=0
  else
    render_banner_frame 0
  fi
}

print_header_with_status() {
  if [ -t 1 ] && [ "$USE_COLOR" -eq 1 ]; then
    printf '\033[2J\033[H'
  fi
  printf '\n'
  render_banner_frame 0
  print_account_status_pill
}

print_account_status_pill() {
  printf '\n'
  if [ "$CF_LOGGED_IN" -eq 1 ] && [ -n "$CF_ACCOUNT_ID" ]; then
    local short_id="${CF_ACCOUNT_ID:0:8}...${CF_ACCOUNT_ID:24:8}"
    local label="${CF_ACCOUNT_NAME:-Cloudflare Account}"
    local extra=""
    if [ -n "$CF_EMAIL" ]; then
      extra=" · ${CF_EMAIL}"
    fi
    printf '  %s● Cloudflare:%s %s%s%s (%s)%s %s[%s]%s\n' \
      "$C_BGREEN" "$C_RESET" \
      "$C_WHITE" "$label" "$C_RESET" \
      "$short_id" "$extra" \
      "$C_DIM" "${CF_AUTH_TYPE:-Authenticated}" "$C_RESET"
  else
    printf '  %s○ Cloudflare:%s %sNot connected%s\n' \
      "$C_BYELLOW" "$C_RESET" "$C_DIM" "$C_RESET"
  fi
  if [ -n "$GITHUB_REPO" ]; then
    printf '  %s● Release Repo:%s %s %s(%s)%s\n' \
      "$C_BCYAN" "$C_RESET" "$GITHUB_REPO" "$C_DIM" "$RELEASE_VERSION" "$C_RESET"
  fi
  printf '\n'
}

pause_for_menu() {
  printf '\n%sPress Enter to return to the main menu...%s' "$C_DIM" "$C_RESET"
  local _dummy=""
  read -r _dummy || true
}

# ==============================================================================
# Prerequisites & Wrangler Discovery
# ==============================================================================
run_wrangler() {
  if [ "$WRANGLER_USE_NPX" -eq 1 ]; then
    npx --yes wrangler "${@+"$@"}"
  else
    wrangler "${@+"$@"}"
  fi
}

check_prerequisites() {
  if ! command -v node >/dev/null 2>&1; then
    error_msg "Node.js is required but was not found in PATH."
    printf '  Install Node.js 18+ from https://nodejs.org/ and re-run this script.\n' >&2
    exit 1
  fi

  local node_major
  node_major="$(node -p 'process.versions.node.split(".")[0]' 2>/dev/null || echo "0")"
  if [ "$node_major" -lt 18 ] 2>/dev/null; then
    warn "Detected Node.js v$(node -v 2>/dev/null || echo '?'). Node.js 18+ is recommended for Wrangler."
  fi

  if command -v curl >/dev/null 2>&1; then
    HTTP_CLIENT="curl"
  elif command -v wget >/dev/null 2>&1; then
    HTTP_CLIENT="wget"
  else
    error_msg "Neither 'curl' nor 'wget' was found. Please install curl or wget."
    exit 1
  fi

  if command -v unzip >/dev/null 2>&1; then
    ZIP_TOOL="unzip"
  elif command -v python3 >/dev/null 2>&1 && python3 -c "import zipfile" >/dev/null 2>&1; then
    ZIP_TOOL="python3"
  else
    ZIP_TOOL=""
    warn "Neither 'unzip' nor 'python3' was found. Cloudflare Pages deployment requires one of them."
  fi

  if command -v sha256sum >/dev/null 2>&1; then
    SHA_TOOL="sha256sum"
  elif command -v shasum >/dev/null 2>&1; then
    SHA_TOOL="shasum"
  else
    SHA_TOOL="node"
  fi

  if command -v wrangler >/dev/null 2>&1; then
    WRANGLER_USE_NPX=0
  elif command -v npx >/dev/null 2>&1; then
    WRANGLER_USE_NPX=1
  else
    error_msg "Neither 'wrangler' nor 'npx' was found in PATH."
    printf '  Install Wrangler globally with: npm install -g wrangler\n' >&2
    exit 1
  fi
}

# ==============================================================================
# HTTP & Hashing Helpers
# ==============================================================================
http_get_text() {
  local url="$1"
  local auth_token="${2:-}"
  local extra_accept="${3:-}"

  if [ "$HTTP_CLIENT" = "curl" ]; then
    local args=(-fsSL --retry 2 --connect-timeout 15 -H "User-Agent: vasl-wizard")
    if [ -n "$extra_accept" ]; then
      args+=(-H "Accept: $extra_accept")
    fi
    if [ -n "$auth_token" ]; then
      args+=(-H "Authorization: Bearer $auth_token")
    fi
    curl "${args[@]}" "$url"
  else
    local args=(-q -O - --timeout=20 --header="User-Agent: vasl-wizard")
    if [ -n "$extra_accept" ]; then
      args+=(--header="Accept: $extra_accept")
    fi
    if [ -n "$auth_token" ]; then
      args+=(--header="Authorization: Bearer $auth_token")
    fi
    wget "${args[@]}" "$url"
  fi
}

http_download_file() {
  local url="$1"
  local dest="$2"
  local auth_token="${3:-}"

  if [ "$HTTP_CLIENT" = "curl" ]; then
    local args=(-fsSL --retry 2 --connect-timeout 15 -H "User-Agent: vasl-wizard" -o "$dest")
    if [ -n "$auth_token" ]; then
      args+=(-H "Authorization: Bearer $auth_token")
    fi
    curl "${args[@]}" "$url"
  else
    local args=(-q -O "$dest" --timeout=30 --header="User-Agent: vasl-wizard")
    if [ -n "$auth_token" ]; then
      args+=(--header="Authorization: Bearer $auth_token")
    fi
    wget "${args[@]}" "$url"
  fi
}

compute_sha256() {
  local file_path="$1"
  case "$SHA_TOOL" in
    sha256sum)
      sha256sum "$file_path" | awk '{print tolower($1)}'
      ;;
    shasum)
      shasum -a 256 "$file_path" | awk '{print tolower($1)}'
      ;;
    *)
      node -e '
        const fs = require("fs");
        const crypto = require("crypto");
        const h = crypto.createHash("sha256");
        h.update(fs.readFileSync(process.argv[1]));
        process.stdout.write(h.digest("hex").toLowerCase());
      ' "$file_path"
      ;;
  esac
}

# ==============================================================================
# Cloudflare Authentication & Account Discovery
# ==============================================================================
detect_cloudflare_auth() {
  local whoami_out=""
  whoami_out="$(run_wrangler whoami 2>&1 || true)"

  local parsed=""
  parsed="$(printf '%s' "$whoami_out" | node -e '
    const fs = require("fs");
    const raw = fs.readFileSync(0, "utf8");
    const clean = raw.replace(/\x1B\[[0-9;?]*[ -/]*[@-~]/g, "").replace(/\r/g, "");
    const lower = clean.toLowerCase();

    const unauth =
      lower.includes("not authenticated") ||
      lower.includes("you are not logged in") ||
      lower.includes("please run `wrangler login`") ||
      lower.includes("please run wrangler login") ||
      lower.includes("unable to authenticate") ||
      lower.includes("invalid access token") ||
      lower.includes("authentication error");

    let email = "";
    const emailMatch =
      clean.match(/associated with the email\s+([^\s,;<>]+@[^\s,;<>]+)/i) ||
      clean.match(/([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})/);
    if (emailMatch) email = emailMatch[1].replace(/[.,;]+$/, "");

    let authType = "";
    if (/api token/i.test(clean)) authType = "API Token";
    else if (/oauth token/i.test(clean)) authType = "OAuth Token";
    else if (/logged in/i.test(clean)) authType = "Authenticated";

    const accounts = [];
    const seen = new Set();
    for (const line of clean.split("\n")) {
      if (line.includes("│") || line.includes("|")) {
        const parts = line
          .split(/[│|]/)
          .map((s) => s.trim())
          .filter(Boolean);
        if (parts.length >= 2) {
          for (let i = 0; i < parts.length; i++) {
            if (/^[a-f0-9]{32}$/i.test(parts[i])) {
              const id = parts[i].toLowerCase();
              const name = (i > 0 ? parts[i - 1] : parts[i + 1] || "Cloudflare Account").trim();
              if (!seen.has(id) && name.toLowerCase() !== "account name") {
                seen.add(id);
                accounts.push({ id, name });
              }
            }
          }
        }
      }
    }

    if (accounts.length === 0) {
      const m = clean.match(/Account ID[:\s]+([a-f0-9]{32})/i);
      if (m) {
        const id = m[1].toLowerCase();
        accounts.push({ id, name: "Cloudflare Account" });
      }
    }

    const ok = !unauth && (authType !== "" || accounts.length > 0);
    console.log("STATUS\t" + (ok ? "ok" : "unauth"));
    console.log("EMAIL\t" + email);
    console.log("AUTH\t" + (authType || "Authenticated"));
    for (const acc of accounts) {
      console.log("ACCOUNT\t" + acc.id + "\t" + acc.name.replace(/\t/g, " "));
    }
  ')"

  local status="unauth"
  local email=""
  local auth_type=""
  local acc_ids=()
  local acc_names=()

  local kind field1 field2
  while IFS=$'\t' read -r kind field1 field2; do
    case "$kind" in
      STATUS) status="$field1" ;;
      EMAIL) email="$field1" ;;
      AUTH) auth_type="$field1" ;;
      ACCOUNT)
        acc_ids+=("$field1")
        acc_names+=("$field2")
        ;;
    esac
  done <<< "$parsed"

  if [ "$status" != "ok" ]; then
    CF_LOGGED_IN=0
    CF_EMAIL=""
    CF_AUTH_TYPE=""
    CF_ACCOUNT_NAME=""
    return 1
  fi

  CF_LOGGED_IN=1
  CF_EMAIL="$email"
  CF_AUTH_TYPE="$auth_type"

  local count="${#acc_ids[@]}"
  if [ "$count" -eq 1 ]; then
    CF_ACCOUNT_ID="${acc_ids[0]}"
    CF_ACCOUNT_NAME="${acc_names[0]}"
    export CLOUDFLARE_ACCOUNT_ID="$CF_ACCOUNT_ID"
  elif [ "$count" -gt 1 ]; then
    printf '\n%sMultiple Cloudflare accounts detected:%s\n' "$C_BOLD" "$C_RESET"
    local i
    for ((i = 0; i < count; i++)); do
      local marker=""
      if [ -n "${CF_ACCOUNT_ID:-}" ] && [ "${acc_ids[$i]}" = "$CF_ACCOUNT_ID" ]; then
        marker=" ${C_GREEN}(current)${C_RESET}"
      fi
      printf '  %s%d)%s %s %s(%s)%s%s\n' \
        "$C_CYAN" "$((i + 1))" "$C_RESET" \
        "${acc_names[$i]}" "$C_DIM" "${acc_ids[$i]}" "$C_RESET" "$marker"
    done
    local choice=""
    while true; do
      printf '\nSelect account [1-%d]: ' "$count"
      if ! read -r choice; then
        exit 0
      fi
      if [[ "$choice" =~ ^[0-9]+$ ]] && [ "$choice" -ge 1 ] && [ "$choice" -le "$count" ]; then
        CF_ACCOUNT_ID="${acc_ids[$((choice - 1))]}"
        CF_ACCOUNT_NAME="${acc_names[$((choice - 1))]}"
        export CLOUDFLARE_ACCOUNT_ID="$CF_ACCOUNT_ID"
        break
      fi
      warn "Please enter a number between 1 and $count."
    done
  else
    # Token authenticated, but whoami did not list accounts (e.g., scoped API token)
    if [ -n "${CLOUDFLARE_ACCOUNT_ID:-}" ] && [[ "$CLOUDFLARE_ACCOUNT_ID" =~ ^[a-fA-F0-9]{32}$ ]]; then
      CF_ACCOUNT_ID="$(printf '%s' "$CLOUDFLARE_ACCOUNT_ID" | tr '[:upper:]' '[:lower:]')"
      CF_ACCOUNT_NAME="Cloudflare Account"
      export CLOUDFLARE_ACCOUNT_ID="$CF_ACCOUNT_ID"
    else
      warn "Authenticated, but Cloudflare Account ID could not be listed automatically."
      local manual_id=""
      while true; do
        printf 'Enter your Cloudflare Account ID (32-char hex): '
        if ! read -r manual_id; then
          exit 0
        fi
        manual_id="$(printf '%s' "$manual_id" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
        if [[ "$manual_id" =~ ^[a-f0-9]{32}$ ]]; then
          CF_ACCOUNT_ID="$manual_id"
          CF_ACCOUNT_NAME="Cloudflare Account"
          export CLOUDFLARE_ACCOUNT_ID="$CF_ACCOUNT_ID"
          break
        fi
        warn "Invalid Account ID. Expected a 32-character hexadecimal string."
      done
    fi
  fi

  return 0
}

prompt_cloudflare_login() {
  local allow_cancel="${1:-0}"

  while true; do
    printf '\n%sCloudflare Authentication%s\n' "$C_BOLD" "$C_RESET"
    printf '  %s1)%s Browser OAuth Login %s(wrangler login)%s\n' "$C_CYAN" "$C_RESET" "$C_DIM" "$C_RESET"
    printf '  %s2)%s API Token Login %s(CLOUDFLARE_API_TOKEN + optional Account ID)%s\n' "$C_CYAN" "$C_RESET" "$C_DIM" "$C_RESET"
    if [ "$allow_cancel" -eq 1 ]; then
      printf '  %s3)%s Cancel and return to menu\n' "$C_CYAN" "$C_RESET"
    else
      printf '  %s3)%s Exit\n' "$C_CYAN" "$C_RESET"
    fi

    local choice=""
    printf '\nChoose an option [1-3]: '
    if ! read -r choice; then
      exit 0
    fi

    case "$choice" in
      1)
        unset CLOUDFLARE_API_TOKEN || true
        unset CLOUDFLARE_ACCOUNT_ID || true
        CF_ACCOUNT_ID=""
        if [ "$allow_cancel" -eq 1 ] && [ "$CF_LOGGED_IN" -eq 1 ]; then
          info "Clearing existing Wrangler OAuth session..."
          run_wrangler logout >/dev/null 2>&1 || true
        fi
        info "Opening Cloudflare Browser OAuth login..."
        if run_wrangler login; then
          if detect_cloudflare_auth; then
            success "Logged in to Cloudflare: ${CF_ACCOUNT_NAME} (${CF_ACCOUNT_ID})"
            return 0
          fi
        fi
        error_msg "Browser OAuth login did not complete. Please try again."
        ;;
      2)
        local api_token=""
        local opt_account_id=""
        printf 'Enter Cloudflare API Token (input hidden): '
        if ! read -r -s api_token; then
          exit 0
        fi
        printf '\n'
        api_token="$(printf '%s' "$api_token" | tr -d '\r\n')"
        if [ -z "$api_token" ]; then
          warn "API Token cannot be empty."
          continue
        fi

        printf 'Enter Cloudflare Account ID (32-char hex, optional — Enter to auto-detect): '
        if ! read -r opt_account_id; then
          exit 0
        fi
        opt_account_id="$(printf '%s' "$opt_account_id" | tr -d '[:space:]' | tr '[:upper:]' '[:lower:]')"
        if [ -n "$opt_account_id" ] && [[ ! "$opt_account_id" =~ ^[a-f0-9]{32}$ ]]; then
          warn "Account ID must be a 32-character hexadecimal string."
          continue
        fi

        local prev_token="${CLOUDFLARE_API_TOKEN:-}"
        local prev_account="${CLOUDFLARE_ACCOUNT_ID:-}"
        export CLOUDFLARE_API_TOKEN="$api_token"
        if [ -n "$opt_account_id" ]; then
          export CLOUDFLARE_ACCOUNT_ID="$opt_account_id"
          CF_ACCOUNT_ID="$opt_account_id"
        else
          unset CLOUDFLARE_ACCOUNT_ID || true
          CF_ACCOUNT_ID=""
        fi

        info "Verifying API Token via wrangler whoami..."
        if detect_cloudflare_auth; then
          success "Authenticated via API Token: ${CF_ACCOUNT_NAME} (${CF_ACCOUNT_ID})"
          return 0
        fi

        error_msg "API Token verification failed. Check token permissions and try again."
        if [ -n "$prev_token" ]; then
          export CLOUDFLARE_API_TOKEN="$prev_token"
        else
          unset CLOUDFLARE_API_TOKEN || true
        fi
        if [ -n "$prev_account" ]; then
          export CLOUDFLARE_ACCOUNT_ID="$prev_account"
          CF_ACCOUNT_ID="$prev_account"
        else
          unset CLOUDFLARE_ACCOUNT_ID || true
          CF_ACCOUNT_ID=""
        fi
        ;;
      3)
        if [ "$allow_cancel" -eq 1 ]; then
          return 1
        fi
        info "Goodbye!"
        exit 0
        ;;
      *)
        warn "Invalid choice. Please enter 1, 2, or 3."
        ;;
    esac
  done
}

# ==============================================================================
# Cloudflare API Token Extraction & API Queries (for Update Flows)
# ==============================================================================
get_cf_bearer_token() {
  if [ -n "${CLOUDFLARE_API_TOKEN:-}" ]; then
    printf '%s' "$CLOUDFLARE_API_TOKEN"
    return 0
  fi

  local cfg_candidates=(
    "${XDG_CONFIG_HOME:-$HOME/.config}/.wrangler/config/default.toml"
    "$HOME/.wrangler/config/default.toml"
    "$HOME/Library/Preferences/.wrangler/config/default.toml"
  )

  local cfg token=""
  for cfg in "${cfg_candidates[@]}"; do
    if [ -f "$cfg" ]; then
      token="$(node -e '
        const fs = require("fs");
        try {
          const text = fs.readFileSync(process.argv[1], "utf8");
          const m = text.match(/^\s*oauth_token\s*=\s*"([^"]+)"/m) || text.match(/^\s*oauth_token\s*=\s*\x27([^\x27]+)\x27/m);
          if (m && m[1]) process.stdout.write(m[1].trim());
        } catch (_) {}
      ' "$cfg" 2>/dev/null || true)"
      if [ -n "$token" ]; then
        printf '%s' "$token"
        return 0
      fi
    fi
  done

  return 1
}

cf_api_get() {
  local endpoint="$1"
  local token=""
  if ! token="$(get_cf_bearer_token)"; then
    return 1
  fi
  http_get_text "https://api.cloudflare.com/client/v4${endpoint}" "$token" "application/json" 2>/dev/null
}

list_workers_via_api() {
  if [ -z "${CF_ACCOUNT_ID:-}" ]; then
    return 1
  fi
  local resp=""
  if ! resp="$(cf_api_get "/accounts/${CF_ACCOUNT_ID}/workers/scripts")"; then
    return 1
  fi

  printf '%s' "$resp" | node -e '
    const fs = require("fs");
    try {
      const data = JSON.parse(fs.readFileSync(0, "utf8"));
      if (!data || !data.success || !Array.isArray(data.result)) process.exit(1);
      const names = data.result
        .map((s) => (s && (s.id || s.name)) ? String(s.id || s.name) : "")
        .filter(Boolean)
        .sort();
      for (const n of names) console.log(n);
    } catch (_) {
      process.exit(1);
    }
  '
}

detect_worker_settings_via_api() {
  local worker_name="$1"
  if [ -z "${CF_ACCOUNT_ID:-}" ]; then
    return 1
  fi
  local resp=""
  resp="$(cf_api_get "/accounts/${CF_ACCOUNT_ID}/workers/scripts/${worker_name}/settings" || true)"
  if [ -z "$resp" ]; then
    resp="$(cf_api_get "/accounts/${CF_ACCOUNT_ID}/workers/scripts/${worker_name}/bindings" || true)"
  fi
  if [ -z "$resp" ]; then
    return 1
  fi

  printf '%s' "$resp" | node -e '
    const fs = require("fs");
    try {
      const data = JSON.parse(fs.readFileSync(0, "utf8"));
      if (!data || !data.success) process.exit(1);
      let bindings = [];
      if (Array.isArray(data.result)) bindings = data.result;
      else if (data.result && Array.isArray(data.result.bindings)) bindings = data.result.bindings;

      let kvId = "";
      let panelPath = "";
      for (const b of bindings) {
        if (!b) continue;
        if (b.name === "PANEL_KV" && b.type === "kv_namespace" && b.namespace_id) {
          kvId = String(b.namespace_id);
        }
        if (b.name === "PANEL_PATH" && b.type === "plain_text" && typeof b.text === "string") {
          panelPath = b.text.trim();
        }
      }
      console.log("KV_ID\t" + kvId);
      console.log("PANEL_PATH\t" + panelPath);
    } catch (_) {
      process.exit(1);
    }
  '
}

# ==============================================================================
# Naming, Validation & Input Prompts
# ==============================================================================
random_int() {
  local max="$1"
  local num=""
  if [ -r /dev/urandom ] && command -v od >/dev/null 2>&1; then
    num="$(od -An -N2 -tu2 /dev/urandom 2>/dev/null | tr -d '[:space:]' || true)"
  fi
  if [ -z "$num" ]; then
    num="$RANDOM"
  fi
  printf '%d' "$(( num % max ))"
}

generate_neutral_name() {
  local adj_count="${#NEUTRAL_ADJECTIVES[@]}"
  local noun_count="${#NEUTRAL_NOUNS[@]}"
  local adj_idx noun_idx digits
  adj_idx="$(random_int "$adj_count")"
  noun_idx="$(random_int "$noun_count")"
  digits="$(( $(random_int 9000) + 1000 ))"
  printf '%s-%s-%d' "${NEUTRAL_ADJECTIVES[$adj_idx]}" "${NEUTRAL_NOUNS[$noun_idx]}" "$digits"
}

validate_project_slug() {
  local slug="$1"
  [[ "$slug" =~ ^[a-z0-9][a-z0-9-]{1,56}[a-z0-9]$ ]]
}

validate_panel_path() {
  local path="$1"
  [[ "$path" =~ ^[a-zA-Z0-9_-]{2,64}$ ]]
}

prompt_new_project_name() {
  local target_label="$1"
  local input=""
  while true; do
    printf '%s%s name / subdomain%s (Enter for neutral random name): ' "$C_BOLD" "$target_label" "$C_RESET" >&2
    if ! read -r input; then
      exit 0
    fi
    input="$(printf '%s' "$input" | tr -d '[:space:]')"
    if [ -z "$input" ]; then
      local generated
      generated="$(generate_neutral_name)"
      printf '%s[i]%s Generated neutral name: %s%s%s\n' "$C_CYAN" "$C_RESET" "$C_WHITE" "$generated" "$C_RESET" >&2
      printf '%s' "$generated"
      return 0
    fi
    if validate_project_slug "$input"; then
      printf '%s' "$input"
      return 0
    fi
    printf '%s[!]%s Invalid name. Use 3-58 lowercase letters, digits, and hyphens (must start & end with a letter or digit).\n' "$C_YELLOW" "$C_RESET" >&2
  done
}

prompt_panel_path() {
  local default_val="${1:-$DEFAULT_PANEL_PATH}"
  local prompt_label="${2:-Panel path}"
  local input=""
  while true; do
    printf '%s (Enter for default: %s): ' "$prompt_label" "$default_val" >&2
    if ! read -r input; then
      exit 0
    fi
    input="$(printf '%s' "$input" | tr -d '[:space:]')"
    input="${input#/}"
    input="${input%/}"
    if [ -z "$input" ]; then
      printf '%s' "$default_val"
      return 0
    fi
    if validate_panel_path "$input"; then
      printf '%s' "$input"
      return 0
    fi
    printf '%s[!]%s Invalid panel path. Use 2-64 characters: letters, digits, hyphens (-), or underscores (_).\n' "$C_YELLOW" "$C_RESET" >&2
  done
}

# ==============================================================================
# KV Namespace Discovery & Provisioning
# ==============================================================================
list_kv_namespaces() {
  local raw=""
  raw="$(run_wrangler kv namespace list 2>&1 || true)"
  if printf '%s' "$raw" | grep -qiE "unknown argument|unknown command|did you mean"; then
    raw="$(run_wrangler kv:namespace list 2>&1 || true)"
  fi

  printf '%s' "$raw" | node -e '
    const fs = require("fs");
    const raw = fs.readFileSync(0, "utf8").replace(/\x1B\[[0-9;?]*[ -/]*[@-~]/g, "");
    const start = raw.indexOf("[");
    const end = raw.lastIndexOf("]");
    if (start === -1 || end === -1 || end < start) process.exit(0);
    try {
      const arr = JSON.parse(raw.slice(start, end + 1));
      if (!Array.isArray(arr)) process.exit(0);
      for (const item of arr) {
        if (item && item.id) {
          const title = String(item.title || "unnamed").replace(/[\t\r\n]/g, " ");
          console.log(String(item.id).trim() + "\t" + title);
        }
      }
    } catch (_) {}
  '
}

create_kv_namespace() {
  local kv_title="$1"
  local init_dir="$TEMP_DIR/kv-init"
  mkdir -p "$init_dir"

  local raw=""
  raw="$( (cd "$init_dir" && run_wrangler kv namespace create "$kv_title") 2>&1 || true )"
  if printf '%s' "$raw" | grep -qiE "unknown argument|unknown command|did you mean"; then
    raw="$( (cd "$init_dir" && run_wrangler kv:namespace create "$kv_title") 2>&1 || true )"
  fi

  local kv_id=""
  kv_id="$(printf '%s' "$raw" | node -e '
    const fs = require("fs");
    const clean = fs.readFileSync(0, "utf8").replace(/\x1B\[[0-9;?]*[ -/]*[@-~]/g, "");
    const m =
      clean.match(/id\s*=\s*"([a-f0-9]{32})"/i) ||
      clean.match(/"id"\s*:\s*"([a-f0-9]{32})"/i) ||
      clean.match(/namespace_id["\s:=]+([a-f0-9]{32})/i);
    if (m) process.stdout.write(m[1].toLowerCase());
  ')"

  if [ -z "$kv_id" ]; then
    # Fallback: check if namespace already exists or find by title in list
    local list_out id title
    list_out="$(list_kv_namespaces || true)"
    while IFS=$'\t' read -r id title; do
      if [ "$title" = "$kv_title" ] && [ -n "$id" ]; then
        kv_id="$id"
        break
      fi
    done <<< "$list_out"
  fi

  if [ -z "$kv_id" ]; then
    error_msg "Failed to create KV namespace '${kv_title}'."
    printf '%s\n' "$raw" >&2
    return 1
  fi

  printf '%s' "$kv_id"
}

choose_kv_for_install() {
  local project_name="$1"
  local default_title="${project_name}-store"

  info "Fetching existing KV namespaces..." >&2
  local kv_list=""
  kv_list="$(list_kv_namespaces || true)"

  local kv_ids=()
  local kv_titles=()
  local id title
  while IFS=$'\t' read -r id title; do
    if [ -n "$id" ]; then
      kv_ids+=("$id")
      kv_titles+=("$title")
    fi
  done <<< "$kv_list"

  local count="${#kv_ids[@]}"

  printf '\n%sKV Storage Setup (binding: %s)%s\n' "$C_BOLD" "$KV_BINDING_NAME" "$C_RESET" >&2
  printf '  %s1)%s Create new KV namespace (%s)\n' "$C_CYAN" "$C_RESET" "$default_title" >&2
  if [ "$count" -gt 0 ]; then
    printf '  %s2)%s Reuse existing KV namespace (%d available)\n' "$C_CYAN" "$C_RESET" "$count" >&2
  else
    printf '  %s2)%s Reuse existing KV namespace %s(none found)%s\n' "$C_DIM" "$C_RESET" "$C_DIM" "$C_RESET" >&2
  fi

  local choice=""
  while true; do
    printf 'Choose KV option [1-2] (Enter = 1): ' >&2
    if ! read -r choice; then
      exit 0
    fi
    choice="${choice:-1}"
    case "$choice" in
      1)
        printf '%s[i]%s Creating KV namespace "%s"...\n' "$C_CYAN" "$C_RESET" "$default_title" >&2
        local new_id=""
        if new_id="$(create_kv_namespace "$default_title")"; then
          printf '%s[✓]%s Created KV namespace "%s" (%s)\n' "$C_GREEN" "$C_RESET" "$default_title" "$new_id" >&2
          printf '%s\t%s' "$new_id" "$default_title"
          return 0
        fi
        return 1
        ;;
      2)
        if [ "$count" -eq 0 ]; then
          printf '%s[!]%s No existing KV namespaces found in this account. Creating a new one instead.\n' "$C_YELLOW" "$C_RESET" >&2
          local new_id=""
          if new_id="$(create_kv_namespace "$default_title")"; then
            printf '%s[✓]%s Created KV namespace "%s" (%s)\n' "$C_GREEN" "$C_RESET" "$default_title" "$new_id" >&2
            printf '%s\t%s' "$new_id" "$default_title"
            return 0
          fi
          return 1
        fi
        printf '\n%sExisting KV Namespaces:%s\n' "$C_BOLD" "$C_RESET" >&2
        local i
        for ((i = 0; i < count; i++)); do
          printf '  %s%d)%s %s %s(%s)%s\n' \
            "$C_CYAN" "$((i + 1))" "$C_RESET" \
            "${kv_titles[$i]}" "$C_DIM" "${kv_ids[$i]}" "$C_RESET" >&2
        done
        local pick=""
        while true; do
          printf 'Select KV namespace [1-%d]: ' "$count" >&2
          if ! read -r pick; then
            exit 0
          fi
          if [[ "$pick" =~ ^[0-9]+$ ]] && [ "$pick" -ge 1 ] && [ "$pick" -le "$count" ]; then
            local idx=$((pick - 1))
            printf '%s[✓]%s Selected KV namespace "%s" (%s)\n' "$C_GREEN" "$C_RESET" "${kv_titles[$idx]}" "${kv_ids[$idx]}" >&2
            printf '%s\t%s' "${kv_ids[$idx]}" "${kv_titles[$idx]}"
            return 0
          fi
          printf '%s[!]%s Please enter a number between 1 and %d.\n' "$C_YELLOW" "$C_RESET" "$count" >&2
        done
        ;;
      *)
        printf '%s[!]%s Please enter 1 or 2.\n' "$C_YELLOW" "$C_RESET" >&2
        ;;
    esac
  done
}

choose_kv_for_worker_update() {
  local worker_name="$1"
  local detected_id="${2:-}"

  if [ -n "$detected_id" ]; then
    printf '%s[✓]%s Auto-detected existing %s binding: %s\n' "$C_GREEN" "$C_RESET" "$KV_BINDING_NAME" "$detected_id" >&2
    local keep=""
    printf 'Keep this %s binding? [Y/n]: ' "$KV_BINDING_NAME" >&2
    if ! read -r keep; then
      exit 0
    fi
    case "$keep" in
      ""|y|Y|yes|YES)
        printf '%s' "$detected_id"
        return 0
        ;;
    esac
  else
    printf '%s[!]%s Could not auto-detect %s binding for "%s".\n' "$C_YELLOW" "$C_RESET" "$KV_BINDING_NAME" "$worker_name" >&2
  fi

  info "Fetching existing KV namespaces..." >&2
  local kv_list=""
  kv_list="$(list_kv_namespaces || true)"

  local kv_ids=()
  local kv_titles=()
  local id title
  while IFS=$'\t' read -r id title; do
    if [ -n "$id" ]; then
      kv_ids+=("$id")
      kv_titles+=("$title")
    fi
  done <<< "$kv_list"

  local count="${#kv_ids[@]}"
  if [ "$count" -gt 0 ]; then
    printf '\n%sSelect KV Namespace to bind as %s:%s\n' "$C_BOLD" "$KV_BINDING_NAME" "$C_RESET" >&2
    local i
    for ((i = 0; i < count; i++)); do
      printf '  %s%d)%s %s %s(%s)%s\n' \
        "$C_CYAN" "$((i + 1))" "$C_RESET" \
        "${kv_titles[$i]}" "$C_DIM" "${kv_ids[$i]}" "$C_RESET" >&2
    done
    printf '  %s0)%s Create new KV namespace (%s-store)\n' "$C_CYAN" "$C_RESET" "$worker_name" >&2

    local pick=""
    while true; do
      printf 'Select KV namespace [0-%d]: ' "$count" >&2
      if ! read -r pick; then
        exit 0
      fi
      if [ "$pick" = "0" ]; then
        create_kv_namespace "${worker_name}-store"
        return $?
      fi
      if [[ "$pick" =~ ^[0-9]+$ ]] && [ "$pick" -ge 1 ] && [ "$pick" -le "$count" ]; then
        printf '%s' "${kv_ids[$((pick - 1))]}"
        return 0
      fi
      printf '%s[!]%s Please enter a number between 0 and %d.\n' "$C_YELLOW" "$C_RESET" "$count" >&2
    done
  else
    warn "No existing KV namespaces found. Creating '${worker_name}-store'..." >&2
    create_kv_namespace "${worker_name}-store"
    return $?
  fi
}

# ==============================================================================
# GitHub Release Download, SHA-256 Verification & Extraction
# ==============================================================================
normalize_github_repo() {
  local raw="$1"
  raw="$(printf '%s' "$raw" | tr -d '[:space:]')"
  raw="${raw#https://github.com/}"
  raw="${raw#http://github.com/}"
  raw="${raw#github.com/}"
  raw="${raw%.git}"
  raw="${raw%/}"
  if [[ "$raw" =~ ^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$ ]]; then
    printf '%s' "$raw"
    return 0
  fi
  return 1
}

ensure_github_repo() {
  if [ -z "$GITHUB_REPO" ]; then
    error_msg "GitHub repository (GITHUB_REPO) is not set in install.sh."
    return 1
  fi
  local norm=""
  if norm="$(normalize_github_repo "$GITHUB_REPO")"; then
    GITHUB_REPO="$norm"
    return 0
  fi
  error_msg "Invalid GitHub repository '${GITHUB_REPO}' in install.sh."
  return 1
}

download_and_verify_release_asset() {
  local asset_name="$1"
  if ! ensure_github_repo; then
    return 1
  fi

  local api_url=""
  if [ -z "$RELEASE_VERSION" ] || [ "$RELEASE_VERSION" = "latest" ]; then
    api_url="https://api.github.com/repos/${GITHUB_REPO}/releases/latest"
  else
    api_url="https://api.github.com/repos/${GITHUB_REPO}/releases/tags/${RELEASE_VERSION}"
  fi

  local gh_token="${GITHUB_TOKEN:-${GH_TOKEN:-}}"
  info "Fetching release metadata from ${GITHUB_REPO} (${RELEASE_VERSION})..."
  local release_json=""
  if ! release_json="$(http_get_text "$api_url" "$gh_token" "application/vnd.github+json" 2>&1)"; then
    error_msg "Failed to fetch GitHub release from ${api_url}."
    printf '  Verify the repository name, release tag, and network connectivity.\n' >&2
    return 1
  fi

  local parsed=""
  if ! parsed="$(printf '%s' "$release_json" | node -e '
    const fs = require("fs");
    const target = process.argv[1];
    try {
      const data = JSON.parse(fs.readFileSync(0, "utf8"));
      if (!data || !data.tag_name || !Array.isArray(data.assets)) {
        const msg = (data && data.message) ? data.message : "Unexpected GitHub API response";
        console.error(msg);
        process.exit(1);
      }
      const asset = data.assets.find((a) => a && a.name === target);
      if (!asset || !asset.browser_download_url) {
        console.error("Release " + data.tag_name + " does not contain asset: " + target);
        process.exit(2);
      }
      const sums = data.assets.find((a) => a && a.name === "SHA256SUMS.txt");
      console.log("TAG\t" + data.tag_name);
      console.log("ASSET_URL\t" + asset.browser_download_url);
      console.log("SUMS_URL\t" + (sums && sums.browser_download_url ? sums.browser_download_url : ""));
    } catch (err) {
      console.error("Failed to parse GitHub release JSON: " + err.message);
      process.exit(1);
    }
  ' "$asset_name")"; then
    error_msg "Could not resolve release asset '${asset_name}'."
    return 1
  fi

  local tag_name="" asset_url="" sums_url=""
  local k v
  while IFS=$'\t' read -r k v; do
    case "$k" in
      TAG) tag_name="$v" ;;
      ASSET_URL) asset_url="$v" ;;
      SUMS_URL) sums_url="$v" ;;
    esac
  done <<< "$parsed"

  RESOLVED_RELEASE_TAG="$tag_name"
  local dest_file="${TEMP_DIR}/${asset_name}"

  info "Downloading ${asset_name} (${tag_name})..."
  if ! http_download_file "$asset_url" "$dest_file" "$gh_token"; then
    error_msg "Failed to download ${asset_name}."
    return 1
  fi

  if [ -n "$sums_url" ]; then
    local sums_file="${TEMP_DIR}/SHA256SUMS.txt"
    info "Downloading SHA256SUMS.txt and verifying integrity..."
    if ! http_download_file "$sums_url" "$sums_file" "$gh_token"; then
      error_msg "Failed to download SHA256SUMS.txt. Aborting for safety."
      return 1
    fi

    local expected_hash=""
    expected_hash="$(node -e '
      const fs = require("fs");
      const target = process.argv[2];
      const text = fs.readFileSync(process.argv[1], "utf8");
      for (const rawLine of text.split(/\r?\n/)) {
        const line = rawLine.trim();
        if (!line) continue;
        const m = line.match(/^([a-fA-F0-9]{64})\s+[*]?(.+)$/);
        if (m) {
          const fname = m[2].trim().replace(/^\.\//, "");
          if (fname === target) {
            process.stdout.write(m[1].toLowerCase());
            process.exit(0);
          }
        }
      }
    ' "$sums_file" "$asset_name")"

    if [ -z "$expected_hash" ]; then
      error_msg "SHA256SUMS.txt does not contain an entry for '${asset_name}'. Aborting."
      return 1
    fi

    local actual_hash=""
    actual_hash="$(compute_sha256 "$dest_file")"
    if [ "$actual_hash" != "$expected_hash" ]; then
      error_msg "SHA-256 CHECKSUM MISMATCH for ${asset_name}!"
      printf '  Expected: %s\n' "$expected_hash" >&2
      printf '  Actual:   %s\n' "$actual_hash" >&2
      error_msg "Deployment aborted. Temporary files will be deleted."
      return 1
    fi

    success "SHA-256 verified (${actual_hash:0:16}...)"
  else
    warn "SHA256SUMS.txt not found in release ${tag_name}; skipping checksum verification."
  fi

  return 0
}

extract_pages_bundle() {
  local zip_path="$1"
  local extract_dir="$2"

  if [ -z "$ZIP_TOOL" ]; then
    error_msg "Cannot extract pages.zip: neither 'unzip' nor 'python3' is installed."
    return 1
  fi

  mkdir -p "$extract_dir"
  info "Extracting pages.zip..."
  if [ "$ZIP_TOOL" = "unzip" ]; then
    unzip -q -o "$zip_path" -d "$extract_dir"
  else
    python3 -m zipfile -e "$zip_path" "$extract_dir"
  fi

  if [ ! -f "$extract_dir/_worker.js" ] || [ ! -f "$extract_dir/index.html" ]; then
    error_msg "Invalid pages.zip bundle: _worker.js and index.html must exist at the archive root."
    return 1
  fi

  success "Verified Pages bundle (_worker.js & index.html present)"
  return 0
}

# ==============================================================================
# Pages Project Listing Helper
# ==============================================================================
list_pages_projects() {
  local raw=""
  raw="$(run_wrangler pages project list 2>&1 || true)"

  local parsed=""
  parsed="$(printf '%s' "$raw" | node -e '
    const fs = require("fs");
    const raw = fs.readFileSync(0, "utf8").replace(/\x1B\[[0-9;?]*[ -/]*[@-~]/g, "").replace(/\r/g, "");
    const seen = new Set();
    const out = [];

    // Try JSON first if present
    const s = raw.indexOf("[");
    const e = raw.lastIndexOf("]");
    if (s !== -1 && e > s) {
      try {
        const arr = JSON.parse(raw.slice(s, e + 1));
        if (Array.isArray(arr)) {
          for (const item of arr) {
            if (item && item.name) {
              const name = String(item.name).trim();
              const domain = item.subdomain ? String(item.subdomain) : (name + ".pages.dev");
              if (!seen.has(name)) {
                seen.add(name);
                out.push(name + "\t" + domain);
              }
            }
          }
        }
      } catch (_) {}
    }

    if (out.length === 0) {
      for (const line of raw.split("\n")) {
        if (!line.includes("│") && !line.includes("|")) continue;
        const cols = line.split(/[│|]/).map((c) => c.trim()).filter(Boolean);
        if (cols.length >= 2) {
          const name = cols[0];
          const domain = cols[1];
          if (
            name.toLowerCase() === "project name" ||
            /^[─\-]+$/.test(name) ||
            !/^[a-z0-9][a-z0-9-]{0,62}$/i.test(name)
          ) {
            continue;
          }
          if (!seen.has(name)) {
            seen.add(name);
            out.push(name + "\t" + domain);
          }
        }
      }
    }

    for (const line of out) console.log(line);
  ')"

  if [ -z "$parsed" ] && [ -n "${CF_ACCOUNT_ID:-}" ]; then
    local api_resp=""
    api_resp="$(cf_api_get "/accounts/${CF_ACCOUNT_ID}/pages/projects" || true)"
    if [ -n "$api_resp" ]; then
      parsed="$(printf '%s' "$api_resp" | node -e '
        const fs = require("fs");
        try {
          const data = JSON.parse(fs.readFileSync(0, "utf8"));
          if (!data || !data.success || !Array.isArray(data.result)) process.exit(0);
          for (const p of data.result) {
            if (p && p.name) {
              console.log(String(p.name) + "\t" + String(p.subdomain || (p.name + ".pages.dev")));
            }
          }
        } catch (_) {}
      ')"
    fi
  fi

  printf '%s' "$parsed"
}

# ==============================================================================
# Deployment URL Extraction & Summary Display
# ==============================================================================
extract_deploy_url() {
  local log_file="$1"
  local kind="$2"
  local project_name="$3"

  node -e '
    const fs = require("fs");
    const kind = process.argv[2];
    const proj = process.argv[3];
    const clean = fs.readFileSync(process.argv[1], "utf8").replace(/\x1B\[[0-9;?]*[ -/]*[@-~]/g, "");
    const re = kind === "worker"
      ? /https:\/\/[a-z0-9.-]+\.workers\.dev/gi
      : /https:\/\/[a-z0-9.-]+\.pages\.dev/gi;
    const matches = clean.match(re) || [];
    let url = matches.length > 0 ? matches[matches.length - 1] : "";
    if (!url) {
      url = kind === "worker"
        ? "https://" + proj + ".workers.dev"
        : "https://" + proj + ".pages.dev";
    }
    process.stdout.write(url.replace(/\/+$/, ""));
  ' "$log_file" "$kind" "$project_name"
}

print_summary_box() {
  local title="$1"
  local project_name="$2"
  local release_tag="$3"
  local live_host="$4"
  local panel_path="$5"
  local kv_summary="$6"
  local preview_url="${7:-}"

  local panel_url="${live_host%/}/${panel_path#/}"

  local temp_status="Temporary files removed cleanly"
  if [ -n "${TEMP_DIR:-}" ] && [ -d "$TEMP_DIR" ]; then
    cleanup_temp_dir
  fi

  printf '\n'
  printf '%s╔══════════════════════════════════════════════════════════════════════╗%s\n' "$C_BGREEN" "$C_RESET"
  printf '%s║%s  %s%s%s\n' "$C_BGREEN" "$C_RESET" "$C_WHITE" "$title" "$C_RESET"
  printf '%s╠══════════════════════════════════════════════════════════════════════╣%s\n' "$C_BGREEN" "$C_RESET"
  printf '%s║%s  %sProject:%s      %s\n' "$C_BGREEN" "$C_RESET" "$C_DIM" "$C_RESET" "$project_name"
  printf '%s║%s  %sRelease:%s      %s\n' "$C_BGREEN" "$C_RESET" "$C_DIM" "$C_RESET" "$release_tag"
  if [ -n "$kv_summary" ]; then
    printf '%s║%s  %sKV Binding:%s   %s\n' "$C_BGREEN" "$C_RESET" "$C_DIM" "$C_RESET" "$kv_summary"
  fi
  printf '%s║%s  %sPanel URL:%s    %s%s%s\n' "$C_BGREEN" "$C_RESET" "$C_BOLD" "$C_RESET" "$C_BCYAN" "$panel_url" "$C_RESET"
  if [ -n "$preview_url" ] && [ "$preview_url" != "$live_host" ]; then
    printf '%s║%s  %sDeploy URL:%s   %s%s/%s%s\n' "$C_BGREEN" "$C_RESET" "$C_DIM" "$C_RESET" "$C_DIM" "${preview_url%/}" "${panel_path#/}" "$C_RESET"
  fi
  printf '%s║%s  %sCleanup:%s      %s✓ %s%s\n' "$C_BGREEN" "$C_RESET" "$C_DIM" "$C_RESET" "$C_GREEN" "$temp_status" "$C_RESET"
  printf '%s╚══════════════════════════════════════════════════════════════════════╝%s\n' "$C_BGREEN" "$C_RESET"
}

# ==============================================================================
# Action 1: Install New Cloudflare Worker
# ==============================================================================
resolve_deployed_url_via_api() {
  local target_type="$1"
  local project_name="$2"
  local base_url=""
  local preview_url=""

  if [ "$target_type" = "worker" ]; then
    if [ -n "${CF_ACCOUNT_ID:-}" ]; then
      local resp=""
      resp="$(cf_api_get "/accounts/${CF_ACCOUNT_ID}/workers/subdomain" || true)"
      if [ -n "$resp" ]; then
        local sub=""
        sub="$(printf '%s' "$resp" | node -e '
          const fs = require("fs");
          try {
            const j = JSON.parse(fs.readFileSync(0, "utf8"));
            if (j && j.success && j.result && j.result.subdomain) process.stdout.write(String(j.result.subdomain).trim());
          } catch {}
        ' 2>/dev/null || true)"
        if [ -n "$sub" ]; then
          base_url="https://${project_name}.${sub}.workers.dev"
        fi
      fi
    fi
    if [ -z "$base_url" ]; then
      base_url="https://${project_name}.workers.dev"
    fi
  else
    if [ -n "${CF_ACCOUNT_ID:-}" ]; then
      local resp=""
      resp="$(cf_api_get "/accounts/${CF_ACCOUNT_ID}/pages/projects/${project_name}" || true)"
      if [ -n "$resp" ]; then
        local parsed=""
        parsed="$(printf '%s' "$resp" | node -e '
          const fs = require("fs");
          try {
            const j = JSON.parse(fs.readFileSync(0, "utf8"));
            if (j && j.success && j.result) {
              const sub = j.result.subdomain ? String(j.result.subdomain).trim() : "";
              const prev = j.result.latest_deployment && j.result.latest_deployment.url ? String(j.result.latest_deployment.url).trim() : "";
              process.stdout.write(sub + "\t" + prev);
            }
          } catch {}
        ' 2>/dev/null || true)"
        local sub_part="" prev_part=""
        IFS=$'\t' read -r sub_part prev_part <<< "$parsed"
        if [ -n "$sub_part" ]; then
          if [[ "$sub_part" =~ ^https?:// ]]; then
            base_url="${sub_part%/}"
          else
            base_url="https://${sub_part%/}"
          fi
        fi
        if [ -n "$prev_part" ]; then
          preview_url="${prev_part%/}"
        fi
      fi
    fi
    if [ -z "$base_url" ]; then
      base_url="https://${project_name}.pages.dev"
    fi
  fi

  printf '%s\t%s\n' "$base_url" "$preview_url"
}

flow_install_worker() {
  printf '\n%s━━━ Install New Cloudflare Worker ━━━%s\n\n' "$C_BCYAN" "$C_RESET"

  create_temp_dir

  local project_name
  project_name="$(prompt_new_project_name "Worker")"

  local panel_path
  panel_path="$(prompt_panel_path "$DEFAULT_PANEL_PATH" "Panel path")"

  local kv_pair="" kv_id="" kv_title=""
  if ! kv_pair="$(choose_kv_for_install "$project_name")"; then
    cleanup_temp_dir
    return 1
  fi
  IFS=$'\t' read -r kv_id kv_title <<< "$kv_pair"

  if ! download_and_verify_release_asset "worker.js"; then
    cleanup_temp_dir
    return 1
  fi

  local toml_path="${TEMP_DIR}/wrangler.toml"
  {
    printf 'name = "%s"\n' "$project_name"
    printf 'main = "worker.js"\n'
    printf 'compatibility_date = "%s"\n' "$COMPATIBILITY_DATE"
    printf 'compatibility_flags = ["%s"]\n' "$COMPATIBILITY_FLAG"
    printf '\n'
    printf '[[kv_namespaces]]\n'
    printf 'binding = "%s"\n' "$KV_BINDING_NAME"
    printf 'id = "%s"\n' "$kv_id"
    if [ "$panel_path" != "$DEFAULT_PANEL_PATH" ]; then
      printf '\n'
      printf '[vars]\n'
      printf 'PANEL_PATH = "%s"\n' "$panel_path"
    fi
  } > "$toml_path"

  info "Deploying Cloudflare Worker '${project_name}'..."
  if ! (cd "$TEMP_DIR" && run_wrangler deploy --config "$toml_path"); then
    error_msg "Worker deployment failed."
    cleanup_temp_dir
    return 1
  fi

  local resolved_urls="" deployed_url="" _preview=""
  resolved_urls="$(resolve_deployed_url_via_api "worker" "$project_name")"
  IFS=$'\t' read -r deployed_url _preview <<< "$resolved_urls"

  cleanup_temp_dir
  print_summary_box \
    "Cloudflare Worker Installed Successfully" \
    "$project_name" \
    "$RESOLVED_RELEASE_TAG" \
    "$deployed_url" \
    "$panel_path" \
    "${KV_BINDING_NAME} -> ${kv_title} (${kv_id})"
}

# ==============================================================================
# Action 2: Install New Cloudflare Pages
# ==============================================================================
flow_install_pages() {
  printf '\n%s━━━ Install New Cloudflare Pages ━━━%s\n\n' "$C_BCYAN" "$C_RESET"

  if [ -z "$ZIP_TOOL" ]; then
    error_msg "Pages installation requires 'unzip' or 'python3'. Please install one and try again."
    return 1
  fi

  create_temp_dir

  local project_name
  project_name="$(prompt_new_project_name "Pages project")"

  local panel_path
  panel_path="$(prompt_panel_path "$DEFAULT_PANEL_PATH" "Panel path")"

  local kv_pair="" kv_id="" kv_title=""
  if ! kv_pair="$(choose_kv_for_install "$project_name")"; then
    cleanup_temp_dir
    return 1
  fi
  IFS=$'\t' read -r kv_id kv_title <<< "$kv_pair"

  if ! download_and_verify_release_asset "pages.zip"; then
    cleanup_temp_dir
    return 1
  fi

  local extract_dir="${TEMP_DIR}/pages-dist"
  if ! extract_pages_bundle "${TEMP_DIR}/pages.zip" "$extract_dir"; then
    cleanup_temp_dir
    return 1
  fi

  info "Creating Cloudflare Pages project '${project_name}'..."
  local create_out=""
  if ! create_out="$( (cd "$TEMP_DIR" && run_wrangler pages project create "$project_name" --production-branch main) 2>&1 )"; then
    if printf '%s' "$create_out" | grep -qiE "already exists|8000002"; then
      info "Pages project '${project_name}' already exists; proceeding with deployment."
    else
      warn "Project create notice: ${create_out}"
    fi
  else
    success "Pages project '${project_name}' ready."
  fi

  local toml_path="${TEMP_DIR}/wrangler.toml"
  {
    printf 'name = "%s"\n' "$project_name"
    printf 'pages_build_output_dir = "pages-dist"\n'
    printf 'compatibility_date = "%s"\n' "$COMPATIBILITY_DATE"
    printf 'compatibility_flags = ["%s"]\n' "$COMPATIBILITY_FLAG"
    printf '\n'
    printf '[[kv_namespaces]]\n'
    printf 'binding = "%s"\n' "$KV_BINDING_NAME"
    printf 'id = "%s"\n' "$kv_id"
    if [ "$panel_path" != "$DEFAULT_PANEL_PATH" ]; then
      printf '\n'
      printf '[vars]\n'
      printf 'PANEL_PATH = "%s"\n' "$panel_path"
    fi
  } > "$toml_path"

  info "Deploying Cloudflare Pages '${project_name}'..."
  if ! (cd "$TEMP_DIR" && run_wrangler pages deploy pages-dist --project-name "$project_name" --branch main); then
    error_msg "Pages deployment failed."
    cleanup_temp_dir
    return 1
  fi

  local resolved_urls="" prod_url="" preview_url=""
  resolved_urls="$(resolve_deployed_url_via_api "pages" "$project_name")"
  IFS=$'\t' read -r prod_url preview_url <<< "$resolved_urls"

  cleanup_temp_dir
  print_summary_box \
    "Cloudflare Pages Installed Successfully" \
    "$project_name" \
    "$RESOLVED_RELEASE_TAG" \
    "$prod_url" \
    "$panel_path" \
    "${KV_BINDING_NAME} -> ${kv_title} (${kv_id})" \
    "$preview_url"
}

# ==============================================================================
# Action 3: Update Existing Cloudflare Worker
# ==============================================================================
flow_update_worker() {
  printf '\n%s━━━ Update Existing Cloudflare Worker ━━━%s\n\n' "$C_BCYAN" "$C_RESET"

  create_temp_dir

  info "Fetching existing Cloudflare Workers..."
  local workers=()
  local workers_out=""
  workers_out="$(list_workers_via_api 2>/dev/null || true)"
  local w
  while IFS= read -r w; do
    if [ -n "$w" ]; then
      workers+=("$w")
    fi
  done <<< "$workers_out"

  local worker_name=""
  local wcount="${#workers[@]}"
  if [ "$wcount" -gt 0 ]; then
    printf '\n%sExisting Workers:%s\n' "$C_BOLD" "$C_RESET"
    local i
    for ((i = 0; i < wcount; i++)); do
      printf '  %s%d)%s %s\n' "$C_CYAN" "$((i + 1))" "$C_RESET" "${workers[$i]}"
    done
    printf '  %s0)%s Enter Worker name manually\n' "$C_CYAN" "$C_RESET"

    local pick=""
    while true; do
      printf '\nSelect Worker to update [0-%d]: ' "$wcount"
      if ! read -r pick; then
        exit 0
      fi
      if [ "$pick" = "0" ]; then
        break
      fi
      if [[ "$pick" =~ ^[0-9]+$ ]] && [ "$pick" -ge 1 ] && [ "$pick" -le "$wcount" ]; then
        worker_name="${workers[$((pick - 1))]}"
        break
      fi
      warn "Please enter a number between 0 and $wcount."
    done
  else
    warn "Could not list Workers automatically. Please enter the Worker name manually."
  fi

  while [ -z "$worker_name" ]; do
    printf '%sExisting Worker name:%s ' "$C_BOLD" "$C_RESET"
    if ! read -r worker_name; then
      exit 0
    fi
    worker_name="$(printf '%s' "$worker_name" | tr -d '[:space:]')"
    if [ -n "$worker_name" ] && ! validate_project_slug "$worker_name"; then
      warn "Worker name must be 3-58 lowercase letters, digits, or hyphens."
      worker_name=""
    fi
  done

  info "Inspecting existing settings for Worker '${worker_name}'..."
  local detected_kv_id=""
  local detected_panel_path=""
  local settings_out=""
  settings_out="$(detect_worker_settings_via_api "$worker_name" 2>/dev/null || true)"
  local sk sv
  while IFS=$'\t' read -r sk sv; do
    case "$sk" in
      KV_ID) detected_kv_id="$sv" ;;
      PANEL_PATH) detected_panel_path="$sv" ;;
    esac
  done <<< "$settings_out"

  local kv_id=""
  if ! kv_id="$(choose_kv_for_worker_update "$worker_name" "$detected_kv_id")"; then
    cleanup_temp_dir
    return 1
  fi

  local display_default_path="${detected_panel_path:-$DEFAULT_PANEL_PATH}"
  local panel_path
  panel_path="$(prompt_panel_path "$display_default_path" "Panel path for final URL display")"

  if ! download_and_verify_release_asset "worker.js"; then
    cleanup_temp_dir
    return 1
  fi

  local toml_path="${TEMP_DIR}/wrangler.toml"
  {
    printf 'name = "%s"\n' "$worker_name"
    printf 'main = "worker.js"\n'
    printf 'compatibility_date = "%s"\n' "$COMPATIBILITY_DATE"
    printf 'compatibility_flags = ["%s"]\n' "$COMPATIBILITY_FLAG"
    if [ -n "$kv_id" ]; then
      printf '\n'
      printf '[[kv_namespaces]]\n'
      printf 'binding = "%s"\n' "$KV_BINDING_NAME"
      printf 'id = "%s"\n' "$kv_id"
    fi
  } > "$toml_path"

  info "Updating Worker '${worker_name}' with --keep-vars (preserving existing env vars & secrets)..."
  if ! (cd "$TEMP_DIR" && run_wrangler deploy --config "$toml_path" --keep-vars); then
    error_msg "Worker update failed."
    cleanup_temp_dir
    return 1
  fi

  local resolved_urls="" deployed_url="" _preview=""
  resolved_urls="$(resolve_deployed_url_via_api "worker" "$worker_name")"
  IFS=$'\t' read -r deployed_url _preview <<< "$resolved_urls"

  cleanup_temp_dir
  print_summary_box \
    "Cloudflare Worker Updated Successfully" \
    "$worker_name" \
    "$RESOLVED_RELEASE_TAG" \
    "$deployed_url" \
    "$panel_path" \
    "${KV_BINDING_NAME} -> ${kv_id} (vars preserved)"
}

# ==============================================================================
# Action 4: Update Existing Cloudflare Pages
# ==============================================================================
flow_update_pages() {
  printf '\n%s━━━ Update Existing Cloudflare Pages ━━━%s\n\n' "$C_BCYAN" "$C_RESET"

  if [ -z "$ZIP_TOOL" ]; then
    error_msg "Pages updates require 'unzip' or 'python3'. Please install one and try again."
    return 1
  fi

  create_temp_dir

  info "Fetching existing Cloudflare Pages projects..."
  local pages_names=()
  local pages_domains=()
  local pages_out=""
  pages_out="$(list_pages_projects 2>/dev/null || true)"
  local pname pdom
  while IFS=$'\t' read -r pname pdom; do
    if [ -n "$pname" ]; then
      pages_names+=("$pname")
      pages_domains+=("$pdom")
    fi
  done <<< "$pages_out"

  local project_name=""
  local pcount="${#pages_names[@]}"
  if [ "$pcount" -gt 0 ]; then
    printf '\n%sExisting Pages Projects:%s\n' "$C_BOLD" "$C_RESET"
    local i
    for ((i = 0; i < pcount; i++)); do
      printf '  %s%d)%s %s %s(%s)%s\n' \
        "$C_CYAN" "$((i + 1))" "$C_RESET" \
        "${pages_names[$i]}" "$C_DIM" "${pages_domains[$i]}" "$C_RESET"
    done
    printf '  %s0)%s Enter Pages project name manually\n' "$C_CYAN" "$C_RESET"

    local pick=""
    while true; do
      printf '\nSelect Pages project to update [0-%d]: ' "$pcount"
      if ! read -r pick; then
        exit 0
      fi
      if [ "$pick" = "0" ]; then
        break
      fi
      if [[ "$pick" =~ ^[0-9]+$ ]] && [ "$pick" -ge 1 ] && [ "$pick" -le "$pcount" ]; then
        project_name="${pages_names[$((pick - 1))]}"
        break
      fi
      warn "Please enter a number between 0 and $pcount."
    done
  else
    warn "Could not list Pages projects automatically. Please enter the project name manually."
  fi

  while [ -z "$project_name" ]; do
    printf '%sExisting Pages project name:%s ' "$C_BOLD" "$C_RESET"
    if ! read -r project_name; then
      exit 0
    fi
    project_name="$(printf '%s' "$project_name" | tr -d '[:space:]')"
    if [ -n "$project_name" ] && ! validate_project_slug "$project_name"; then
      warn "Pages project name must be 3-58 lowercase letters, digits, or hyphens."
      project_name=""
    fi
  done

  local panel_path
  panel_path="$(prompt_panel_path "$DEFAULT_PANEL_PATH" "Panel path for final URL display")"

  if ! download_and_verify_release_asset "pages.zip"; then
    cleanup_temp_dir
    return 1
  fi

  local extract_dir="${TEMP_DIR}/pages-dist"
  if ! extract_pages_bundle "${TEMP_DIR}/pages.zip" "$extract_dir"; then
    cleanup_temp_dir
    return 1
  fi

  info "Updating Cloudflare Pages '${project_name}' (preserving Dashboard KV & env vars)..."
  # Deploy from TEMP_DIR with no wrangler.toml so existing Dashboard bindings & vars stay intact
  if ! (cd "$TEMP_DIR" && run_wrangler pages deploy "$extract_dir" --project-name "$project_name" --branch main); then
    error_msg "Pages update failed."
    cleanup_temp_dir
    return 1
  fi

  local resolved_urls="" prod_url="" preview_url=""
  resolved_urls="$(resolve_deployed_url_via_api "pages" "$project_name")"
  IFS=$'\t' read -r prod_url preview_url <<< "$resolved_urls"

  cleanup_temp_dir
  print_summary_box \
    "Cloudflare Pages Updated Successfully" \
    "$project_name" \
    "$RESOLVED_RELEASE_TAG" \
    "$prod_url" \
    "$panel_path" \
    "Preserved from Cloudflare Dashboard" \
    "$preview_url"
}

# ==============================================================================
# Main Interactive Menu Loop
# ==============================================================================
show_main_menu() {
  printf '  %sMain Menu%s\n' "$C_BOLD" "$C_RESET"
  printf '  %s1)%s Install\n' "$C_CYAN" "$C_RESET"
  printf '  %s2)%s Update\n' "$C_CYAN" "$C_RESET"
  printf '  %s3)%s Switch/Re-login \n' "$C_CYAN" "$C_RESET"
  printf '  %s4)%s Exit\n' "$C_CYAN" "$C_RESET"
  printf '\n'
}

menu_install() {
  while true; do
    print_header_with_status
    printf '  %sInstall%s\n' "$C_BOLD" "$C_RESET"
    printf '  %s1)%s Worker\n' "$C_CYAN" "$C_RESET"
    printf '  %s2)%s Pages\n' "$C_CYAN" "$C_RESET"
    printf '  %s0)%s Back to Main Menu\n' "$C_CYAN" "$C_RESET"
    printf '\n'

    local sub=""
    printf '  %sSelect an option [0-2]:%s ' "$C_BOLD" "$C_RESET"
    if ! read -r sub; then
      printf '\n'
      return 0
    fi

    case "$sub" in
      1)
        flow_install_worker || true
        pause_for_menu
        return 0
        ;;
      2)
        flow_install_pages || true
        pause_for_menu
        return 0
        ;;
      0|b|B|back)
        return 0
        ;;
      *)
        warn "Invalid selection. Please choose 0-2."
        sleep 0.7 2>/dev/null || true
        ;;
    esac
  done
}

menu_update() {
  while true; do
    print_header_with_status
    printf '  %sUpdate%s\n' "$C_BOLD" "$C_RESET"
    printf '  %s1)%s Worker\n' "$C_CYAN" "$C_RESET"
    printf '  %s2)%s Pages\n' "$C_CYAN" "$C_RESET"
    printf '  %s0)%s Back to Main Menu\n' "$C_CYAN" "$C_RESET"
    printf '\n'

    local sub=""
    printf '  %sSelect an option [0-2]:%s ' "$C_BOLD" "$C_RESET"
    if ! read -r sub; then
      printf '\n'
      return 0
    fi

    case "$sub" in
      1)
        flow_update_worker || true
        pause_for_menu
        return 0
        ;;
      2)
        flow_update_pages || true
        pause_for_menu
        return 0
        ;;
      0|b|B|back)
        return 0
        ;;
      *)
        warn "Invalid selection. Please choose 0-2."
        sleep 0.7 2>/dev/null || true
        ;;
    esac
  done
}

main() {
  parse_args "${@+"$@"}"
  play_banner_animation
  check_prerequisites

  if [ "$WRANGLER_USE_NPX" -eq 1 ]; then
    info "Using Wrangler via npx (--yes wrangler)"
  fi

  info "Checking existing Cloudflare Wrangler session..."
  if detect_cloudflare_auth; then
    success "Reusing Cloudflare session: ${CF_ACCOUNT_NAME} (${CF_ACCOUNT_ID})"
  else
    warn "No active Cloudflare login detected."
    prompt_cloudflare_login 0
  fi

  local first_draw=1
  while true; do
    if [ "$first_draw" -eq 1 ]; then
      print_account_status_pill
      first_draw=0
    else
      print_header_with_status
    fi

    show_main_menu

    local choice=""
    printf '  %sSelect an option [1-4]:%s ' "$C_BOLD" "$C_RESET"
    if ! read -r choice; then
      printf '\n'
      break
    fi

    case "$choice" in
      1)
        menu_install
        ;;
      2)
        menu_update
        ;;
      3)
        prompt_cloudflare_login 1 || true
        ;;
      4|q|Q|exit)
        info "Goodbye!"
        break
        ;;
      *)
        warn "Invalid selection. Please choose 1-4."
        sleep 0.7 2>/dev/null || true
        ;;
    esac
  done
}

main "${@+"$@"}"
