#!/data/data/com.termux/files/usr/bin/bash
#
# Zyvo installer + delta updater for Termux (Android aarch64)
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/zyvo9/ZYVO-AI/main/install.sh | bash
#
# Update modes:
#   - runtime unchanged: downloads ONLY the code graph (~11MB) and re-attaches
#   - runtime changed / fresh install: full package
#   - wrapper + model-list config: always refreshed (KB)

set -euo pipefail

GITHUB_REPO="${1:-${ZYVO_REPO:-zyvo9/ZYVO-AI}}"
FORCE=false
for arg in "$@"; do [ "$arg" = "--force" ] && FORCE=true; done

RED='\033[0;31m'; GREEN='\033[0;32m'; YELLOW='\033[1;33m'; NC='\033[0m'
info()  { echo -e "${GREEN}==>${NC} $1"; }
warn()  { echo -e "${YELLOW}==>${NC} $1"; }
die()   { echo -e "${RED}ERROR:${NC} $1" >&2; exit 1; }

# ---------------------------------------------------------------
# 1. Environment checks — MUST run before anything touches $PREFIX
#    (set -u would otherwise die with a cryptic "PREFIX: unbound variable"
#     when someone runs this on a PC)
# ---------------------------------------------------------------
if [ ! -d "/data/data/com.termux" ]; then
  if uname -s | grep -qi "mingw\|msys\|cygwin"; then
    die "This installer is for Android/Termux. You are on Windows — open PowerShell and run:
Set-ExecutionPolicy Bypass -Scope Process -Force; iwr https://raw.githubusercontent.com/zyvo9/ZYVO-AI/main/install-zyvo-windows.ps1 -UseBasicParsing | iex"
  fi
  die "This installer is for Android/Termux only. Install Termux from F-Droid or GitHub: https://github.com/termux/termux-app/releases"
fi

BINARY_NAME="zyvo"
BIN="$PREFIX/libexec/zyvo/zyvo.bin"
META="$PREFIX/libexec/zyvo/update-meta"

# zyvo builds are per-arch; aarch64 (all real phones) is the proven path.
# x86_64 (emulators / x86 Android devices) uses the android-x86_64 package.
case "$(uname -m)" in
  aarch64|arm64) ARCH_TAG="aarch64" ;;
  x86_64)        ARCH_TAG="x86_64" ;;
  *) die "Unsupported architecture: $(uname -m). zyvo supports aarch64 (64-bit ARM) phones, and experimentally x86_64." ;;
esac

# ---------------------------------------------------------------
# 1b. Termux package-manager health (issue #1: CANNOT LINK EXECUTABLE "apt")
# ---------------------------------------------------------------
# A stale half-upgraded Termux can carry an apt whose libapt-pkg.so needs
# libraries that no longer exist (e.g. liblz4.so.1) — every `pkg install`
# then dies instantly. Repair it by laying the CURRENT apt package directly
# over $PREFIX with dpkg-deb (dpkg does not link libapt-pkg, so it keeps
# working even while apt cannot).
apt_ok() { "$PREFIX/bin/apt" --version >/dev/null 2>&1; }
if ! apt_ok; then
  warn "apt appears broken (CANNOT LINK EXECUTABLE) — installing the latest apt directly from the pool…"
  APT_DEB="$(curl -fsSL "https://packages.termux.dev/apt/termux-main/pool/main/a/apt/" 2>/dev/null | grep -o "apt_[^\"]*_${ARCH_TAG}.deb" | tail -1)"
  if [ -n "$APT_DEB" ] && command -v dpkg-deb >/dev/null 2>&1; then
    TMPAPT="$PREFIX/tmp/apt-repair.deb"
    mkdir -p "$PREFIX/tmp" 2>/dev/null || true
    if curl -fsSL "https://packages.termux.dev/apt/termux-main/pool/main/a/apt/$APT_DEB" -o "$TMPAPT" 2>/dev/null; then
      dpkg-deb -x "$TMPAPT" "$PREFIX/" 2>/dev/null || true
      rm -f "$TMPAPT"
    fi
  fi
  if apt_ok; then
    info "apt repaired ✓"
  else
    warn "apt is still broken — optional installs (ripgrep) will be skipped (zyvo will still run)."
    warn "Full fix: update the Termux app (F-Droid/GitHub) or reinstall it."
  fi
fi

command -v curl >/dev/null 2>&1 || { info "Installing curl..."; pkg install -y curl; }
command -v zstd >/dev/null 2>&1 || { info "Installing zstd..."; pkg install -y zstd; }
command -v unzip >/dev/null 2>&1 || { info "Installing unzip..."; pkg install -y unzip; }

# ---------------------------------------------------------------
# 2. Dependencies
# ---------------------------------------------------------------
if ! command -v rg >/dev/null 2>&1; then
  if apt_ok; then
    info "Installing ripgrep..."
    pkg install -y ripgrep || warn "ripgrep install failed — code search will be slower; run 'pkg install ripgrep' later."
  else
    warn "ripgrep skipped (apt broken) — run 'pkg install ripgrep' later to fix."
  fi
else
  info "ripgrep already installed"
fi

# NOTE: python is not required — zyvo's default config needs nothing
# beyond the binary itself.

if [ ! -d "$HOME/storage/shared" ] && command -v termux-setup-storage >/dev/null 2>&1; then
  info "Requesting storage permission — press ALLOW (sessions will appear in /storage/emulated/0/ZYVO)"
  termux-setup-storage || true
fi

mkdir -p "$PREFIX/bin" "$PREFIX/libexec/zyvo" "$HOME/.config/zyvo"

# Latest wrapper deploys on every run
WRAPPER_URL="https://raw.githubusercontent.com/${GITHUB_REPO}/main/android/wrapper.sh"
if curl -fsSL "$WRAPPER_URL" -o "$PREFIX/bin/${BINARY_NAME}.new" 2>/dev/null && [ -s "$PREFIX/bin/${BINARY_NAME}.new" ]; then
  chmod 755 "$PREFIX/bin/${BINARY_NAME}.new"
  mv "$PREFIX/bin/${BINARY_NAME}.new" "$PREFIX/bin/${BINARY_NAME}"
fi

# ---------------------------------------------------------------
# 3. Latest ANDROID release info
# ---------------------------------------------------------------
# GitHub's /releases/latest returns the most recently published release of
# ANY kind — once the PC (pc-v*) release went live it became "latest" and
# broke this installer. So: list recent releases, pick the newest tag that
# starts with android-v, then fetch that release's JSON directly.
info "Checking the latest release in ${GITHUB_REPO}..."
LATEST_TAG="$(curl -fsSL "https://api.github.com/repos/${GITHUB_REPO}/releases?per_page=30" 2>/dev/null \
  | grep -o '"tag_name": *"android-v[^"]*"' | head -1 | sed 's/.*"tag_name": *"//; s/"$//')"
[ -n "$LATEST_TAG" ] || die "No android release found in ${GITHUB_REPO}. Run the Android build workflow first, then retry."
info "Latest android release: $LATEST_TAG"
API_URL="https://api.github.com/repos/${GITHUB_REPO}/releases/tags/${LATEST_TAG}"
TMP_JSON="$(mktemp)"
HTTP_CODE="$(curl -sSL -o "$TMP_JSON" -w '%{http_code}' "$API_URL" || echo 000)"
if [ "$HTTP_CODE" = "404" ]; then
  rm -f "$TMP_JSON"
  die "Release ${LATEST_TAG} not found in ${GITHUB_REPO} (unexpected)."
elif [ "$HTTP_CODE" != "200" ]; then
  rm -f "$TMP_JSON"
  die "GitHub API returned HTTP $HTTP_CODE. Check your internet connection."
fi
RELEASE_JSON="$(cat "$TMP_JSON")"
rm -f "$TMP_JSON"

asset_url() { echo "$RELEASE_JSON" | grep -o "\"browser_download_url\": *\"[^\"]*$1\"" | head -1 | grep -o 'https[^"]*' || true; }

LATEST_VERSION="$(echo "$RELEASE_JSON" | grep -o '"tag_name": *"[^"]*"' | head -1 | sed 's/.*android-v//; s/"//')"
[ -n "$LATEST_VERSION" ] || LATEST_VERSION="latest"
REMOTE_BUILD_ID="$(asset_url "build-id.txt" | xargs curl -fsSL 2>/dev/null | head -1 || echo unknown)"
GRAPH_META_URL="$(asset_url "graph-meta.txt")"
GRAPH_URL="$(asset_url "graph.bin.zst")"
REMOTE_CORE=""; REMOTE_GRAPH=""; REMOTE_TOTAL=""
if [ -n "$GRAPH_META_URL" ]; then
  GRAPH_META="$(curl -fsSL "$GRAPH_META_URL" 2>/dev/null || true)"
  REMOTE_CORE="$(echo "$GRAPH_META" | grep '^core=' | cut -d= -f2 || true)"
  REMOTE_GRAPH="$(echo "$GRAPH_META" | grep '^graph=' | cut -d= -f2 || true)"
  REMOTE_TOTAL="$(echo "$GRAPH_META" | grep '^total=' | cut -d= -f2 || true)"
fi
info "Latest: v${LATEST_VERSION} (build ${REMOTE_BUILD_ID})"

CONFIG_FILE="$HOME/.config/zyvo/zyvo.json"
deploy_skills() {
  # deploy every skill FULLY. FASTEST PATH: the skills.tar.gz release asset
  # (one ~25MB download, seconds on mobile networks). Fallbacks: git sparse
  # clone, then the per-file raw loop. sha-stamp skip: unchanged repo = zero
  # work. Repo-owned folders are OVERLAID — USER-added skills are never
  # touched or deleted.
  SKILLS_DIR="$HOME/.config/zyvo/skills"
  SKILLS_TMP="$(mktemp -d)"
  SKILLS_COPIED=false
  SHA="$(curl -fsSL -m 20 "https://api.github.com/repos/${GITHUB_REPO}/commits/main" 2>/dev/null | grep -o '"sha": *"[a-f0-9]\{40\}"' | head -1 | grep -o '[a-f0-9]\{40\}')"
  STAMP="$HOME/.config/zyvo/skills.stamp"
  if [ -n "$SHA" ] && [ -f "$STAMP" ] && [ "$(cat "$STAMP" 2>/dev/null)" = "$SHA" ]; then
    info "skills already current (${SHA:0:7}) — skipping deploy"
  else
    mkdir -p "$SKILLS_DIR"
    ASSET_URL=""
    REL="$(curl -fsSL -m 20 "https://api.github.com/repos/${GITHUB_REPO}/releases/latest" 2>/dev/null || true)"
    if [ -n "$REL" ]; then
      ASSET_URL="$(echo "$REL" | grep -o '"browser_download_url": *"[^"]*skills\.tar\.gz"' | head -1 | sed 's/"browser_download_url": *"//;s/"$//')"
    fi
    if [ -n "$ASSET_URL" ] \
      && curl -fSL --retry 3 --retry-delay 2 -m 900 "$ASSET_URL" -o "$SKILLS_TMP/skills.tar.gz" 2>/dev/null \
      && [ -s "$SKILLS_TMP/skills.tar.gz" ]; then
      tar -xzf "$SKILLS_TMP/skills.tar.gz" -C "$SKILLS_DIR" && SKILLS_COPIED=true \
        && info "skills deployed (skills.tar.gz — fast path)"
    fi
    if [ "$SKILLS_COPIED" != true ] && command -v git >/dev/null 2>&1; then
      if GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=30 \
        git clone --depth 1 --filter=blob:none --sparse "https://github.com/${GITHUB_REPO}.git" "$SKILLS_TMP/repo" >/dev/null 2>&1 \
        && GIT_HTTP_LOW_SPEED_LIMIT=1000 GIT_HTTP_LOW_SPEED_TIME=30 git -C "$SKILLS_TMP/repo" sparse-checkout set config/skills >/dev/null 2>&1 \
        && [ -d "$SKILLS_TMP/repo/config/skills" ]; then
        cp -rf "$SKILLS_TMP/repo/config/skills/." "$SKILLS_DIR/" 2>/dev/null \
          && SKILLS_COPIED=true && info "skills deployed (sparse clone)"
      fi
    fi
  fi
  rm -rf "$SKILLS_TMP"
  if [ "$SKILLS_COPIED" != true ]; then
    # fallback: per-file raw fetch via the git trees API (one call lists
    # every file, then one download each — slow but always works)
    TREE="$(curl -fsSL "https://api.github.com/repos/${GITHUB_REPO}/git/trees/main?recursive=1" 2>/dev/null || true)"
    [ -n "$TREE" ] || return 0
    FILES="$(echo "$TREE" | grep -o '"path": *"config/skills/[^"]*"' | sed 's/"path": *"//;s/"$//' | sort -u)"
    [ -n "$FILES" ] || return 0
    for F in $FILES; do
      REL="${F#config/skills/}"
      NAME="${REL%%/*}"
      SKILL_DIR="$HOME/.config/zyvo/skills/$NAME"
      mkdir -p "$SKILL_DIR/$(dirname "$REL")"
      if curl -fsSL --retry 2 -m 60 "https://raw.githubusercontent.com/${GITHUB_REPO}/main/$F" -o "$SKILL_DIR/$REL.tmp" 2>/dev/null \
         && [ -s "$SKILL_DIR/$REL.tmp" ]; then
        mv "$SKILL_DIR/$REL.tmp" "$SKILL_DIR/$REL"
      else
        rm -f "$SKILL_DIR/$REL.tmp"
      fi
    done
  fi
  if [ -n "$SHA" ]; then echo "$SHA" > "$STAMP" 2>/dev/null || true; fi
  for D in "$HOME/.config/zyvo/skills"/*/; do
    [ -f "$D/SKILL.md" ] && info "skill deployed: $(basename "$D")"
  done
  # remove EMPTY session folders (launches that never saved anything)
  for ZROOT in "$HOME/storage/shared/ZYVO" "$HOME/ZYVO"; do
    if [ -d "$ZROOT" ]; then
      find "$ZROOT" -maxdepth 1 -type d -name "session-*" -empty -exec rm -rf {} + 2>/dev/null || true
    fi
  done
  # remove skill folders that no longer ship with zyvo (known list only —
  # never touch anything the user may have added themselves)
  for DEAD in remotion motion-animation web2video; do
    if [ -d "$HOME/.config/zyvo/skills/$DEAD" ]; then
      rm -rf "$HOME/.config/zyvo/skills/$DEAD"
      info "removed discontinued skill: $DEAD"
    fi
  done
}

# ---------------------------------------------------------------
# 6c. Memory file (AGENTS.md) — deployed ONCE, never overwritten
#     (auto-loads in every session; the agent maintains it)
# ---------------------------------------------------------------
# Legacy scanner files from the old OmniRoute default — remove if present
rm -f "$HOME/.config/zyvo/models-url" "$HOME/.config/zyvo/models.fetched" 2>/dev/null || true

AGENTS_FILE="$HOME/.config/zyvo/AGENTS.md"
AGENTS_URL="https://raw.githubusercontent.com/${GITHUB_REPO}/main/config/AGENTS.md"
if [ ! -f "$AGENTS_FILE" ]; then
  if curl -fsSL "$AGENTS_URL" -o "$AGENTS_FILE.tmp" 2>/dev/null && [ -s "$AGENTS_FILE.tmp" ]; then
    mv "$AGENTS_FILE.tmp" "$AGENTS_FILE"
    info "Memory file created — zyvo will remember things across sessions"
  else
    rm -f "$AGENTS_FILE.tmp"
  fi
fi

# v4 memory budget: once a file carries the v4 marker, none of the legacy
# append/upgrade steps below may touch it (they would re-add the old rules).
V4_MARK="Memory budget (v4)"
agents_has_v4() { grep -q "$V4_MARK" "$AGENTS_FILE" 2>/dev/null; }

# Older installs got AGENTS.md before the codebase-memory rules existed —
# append the rules section if the marker is missing (never touch memories).
RULES_URL="https://raw.githubusercontent.com/${GITHUB_REPO}/main/config/agents-codebase-rules.md"
if [ -f "$AGENTS_FILE" ] && ! agents_has_v4 && ! grep -q "Codebase memory (zyvo)" "$AGENTS_FILE" 2>/dev/null; then
  if curl -fsSL "$RULES_URL" -o "$AGENTS_FILE.tmp2" 2>/dev/null && [ -s "$AGENTS_FILE.tmp2" ]; then
    printf '
' >> "$AGENTS_FILE"
    cat "$AGENTS_FILE.tmp2" >> "$AGENTS_FILE"
    info "Codebase memory rules added to AGENTS.md"
  fi
  rm -f "$AGENTS_FILE.tmp2"
fi

# Older installs: append the user-treatment rules if the marker is missing
USER_RULES_URL="https://raw.githubusercontent.com/${GITHUB_REPO}/main/config/user-treatment-rules.md"
if [ -f "$AGENTS_FILE" ] && ! agents_has_v4 && ! grep -q "How to treat the user" "$AGENTS_FILE" 2>/dev/null; then
  if curl -fsSL "$USER_RULES_URL" -o "$AGENTS_FILE.tmp3" 2>/dev/null && [ -s "$AGENTS_FILE.tmp3" ]; then
    printf '
' >> "$AGENTS_FILE"
    cat "$AGENTS_FILE.tmp3" >> "$AGENTS_FILE"
    info "User-treatment rules added to AGENTS.md"
  fi
  rm -f "$AGENTS_FILE.tmp3"
fi

# Older installs: upgrade AGENTS.md to the v2 auto-memory protocol (marker check)
MEM2_URL="https://raw.githubusercontent.com/${GITHUB_REPO}/main/config/agents-memory-upgrade.md"
if [ -f "$AGENTS_FILE" ] && ! agents_has_v4 && ! grep -q "Auto-memory protocol" "$AGENTS_FILE" 2>/dev/null; then
  if curl -fsSL "$MEM2_URL" -o "$AGENTS_FILE.tmp4" 2>/dev/null && [ -s "$AGENTS_FILE.tmp4" ]; then
    printf '\n' >> "$AGENTS_FILE"
    cat "$AGENTS_FILE.tmp4" >> "$AGENTS_FILE"
    info "Auto-memory protocol v2 added to AGENTS.md"
  fi
  rm -f "$AGENTS_FILE.tmp4"
fi

# v3 upgrade: BRAIN FIRST playbooks rule for installs that predate it
# (v2 marker is already present on those, so the check above skips — this
# one extracts ONLY the BRAIN FIRST section, no duplicated v2 content)
if [ -f "$AGENTS_FILE" ] && ! agents_has_v4 && ! grep -q "BRAIN FIRST" "$AGENTS_FILE" 2>/dev/null; then
  if curl -fsSL "$MEM2_URL" -o "$AGENTS_FILE.tmp5" 2>/dev/null && [ -s "$AGENTS_FILE.tmp5" ]; then
    printf '\n' >> "$AGENTS_FILE"
    awk '/^## .*BRAIN FIRST/{f=1} /^### First-session rule/{f=0} f' "$AGENTS_FILE.tmp5" >> "$AGENTS_FILE"
    info "BRAIN FIRST playbooks rule added to AGENTS.md"
  fi
  rm -f "$AGENTS_FILE.tmp5"
fi

# Privacy fix: older builds seeded personal facts ("Morad", GitHub handles,
# personal paths) into AGENTS.md — every device then used the same name.
# Strip ALL personal fingerprints and add the first-session rule; the agent
# re-learns the user's name per device.
if [ -f "$AGENTS_FILE" ] && grep -q "Known user facts (seeded" "$AGENTS_FILE" 2>/dev/null; then
  sed -i "/### Known user facts (seeded/,\$d" "$AGENTS_FILE"
  info "seeded facts block removed from AGENTS.md"
fi
if [ -f "$AGENTS_FILE" ] && grep -q "Moradmd\|Windows Credential Manager\|Dev machine: Windows 10 PC\|নাম/handle" "$AGENTS_FILE" 2>/dev/null; then
  sed -i '/Moradmd/d; /Windows Credential Manager/d; /Dev machine: Windows 10 PC/d; /full dossier lives in the vault/d; /github.com\/zyvoai\/ZYVO-AI/d; /নাম\/handle: \*\*Morad\*\*/d' "$AGENTS_FILE"
  if ! agents_has_v4 && ! grep -q "First-session rule" "$AGENTS_FILE" 2>/dev/null; then
    printf '\n## First-session rule (name & identity)\n\nNEVER assume or hardcode any user name — every zyvo user is a\ndifferent person. In the FIRST conversation, gently ask what the user\nwants to be called (once, naturally), then save it in the User section.\nDo not address them by any name until they give one.\n' >> "$AGENTS_FILE"
  fi
  info "personal data stripped from memory (agent learns each user's name)"
fi

# v4 memory budget (one-time migration for existing installs): the old rules
# (auto-memory on every turn, ask-the-name, persona block, playbook scan) made
# this file grow without limit, and it rides in EVERY request. Rewrite = the new
# compact rules + the user's own data sections (User ... Notes, capped at 6 KB).
# The old file is kept as AGENTS.md.bak-<timestamp> — nothing is lost.
if [ -f "$AGENTS_FILE" ] && ! agents_has_v4; then
  if curl -fsSL "$AGENTS_URL" -o "$AGENTS_FILE.v4" 2>/dev/null && [ -s "$AGENTS_FILE.v4" ] && grep -q "$V4_MARK" "$AGENTS_FILE.v4"; then
    BK="${AGENTS_FILE}.bak-$(date +%Y%m%d-%H%M%S)"
    cp "$AGENTS_FILE" "$BK"
    DATA="$(awk '/^## User[[:space:]]*$/{f=1} /^## Codebase memory \(zyvo\)[[:space:]]*$/{f=0} /^## How to treat the user/{f=0} /^## First-session rule/{f=0} /^## Auto-memory protocol/{f=0} f' "$AGENTS_FILE" | head -c 6000)"
    {
      awk '/^## User[[:space:]]*$/{exit} {print}' "$AGENTS_FILE.v4"
      if [ -n "$DATA" ]; then
        printf '\n%s\n' "$DATA"
      else
        awk '/^## User[[:space:]]*$/{f=1} f' "$AGENTS_FILE.v4"
      fi
    } > "$AGENTS_FILE.v4.new"
    mv "$AGENTS_FILE.v4.new" "$AGENTS_FILE"
    info "AGENTS.md migrated to the v4 memory budget (old file kept as $(basename "$BK"))"
  fi
  rm -f "$AGENTS_FILE.v4"
fi

# Legacy config cleanup — pre-rebrand installs wrote ~/.config/opencode/
# opencode.json; it still registers a second "OmniRoute" provider in the
# model picker. Our config lives in ~/.config/zyvo/zyvo.json now.
LEGACY_CFG="$HOME/.config/opencode/opencode.json"
if [ -f "$LEGACY_CFG" ] && grep -q "OmniRoute" "$LEGACY_CFG" 2>/dev/null; then
  mv "$LEGACY_CFG" "$LEGACY_CFG.bak"
  info "legacy config moved to opencode.json.bak (was adding a duplicate provider)"
fi

# ---------------------------------------------------------------
# 6d. Obsidian vault (2nd brain) — deep memory the user can open
#     in the Obsidian app; agent writes session logs & dossiers here
# ---------------------------------------------------------------
VAULT="$HOME/storage/shared/DCIM/ZyvoVault"
[ -d "$HOME/storage/shared" ] || VAULT="$HOME/.config/zyvo/vault"
# migrate: older installs kept the vault in Documents — move it to DCIM
OLD_VAULT="$HOME/storage/shared/Documents/ZyvoVault"
if [ -d "$OLD_VAULT" ] && [ ! -d "$VAULT" ]; then
  mv "$OLD_VAULT" "$VAULT" 2>/dev/null || true
  info "Memory vault moved to $VAULT"
fi
if [ ! -f "$VAULT/00 Home/Memory Index.md" ]; then
  mkdir -p "$VAULT/00 Home" "$VAULT/01 User" "$VAULT/02 Projects" \
           "$VAULT/03 Credentials" "$VAULT/04 Sessions" "$VAULT/05 Playbooks"
  cat > "$VAULT/00 Home/Memory Index.md" <<'EOF'
# ZyvoVault — Memory Index (2nd brain)

zyvo keeps long-term memory in this vault. Open this folder as a vault in
the Obsidian app to view and edit everything.

## Agent rules
- Need history? Read AGENTS.md (hot memory) first, then this index and the relevant note.
- BRAIN FIRST: before starting any multi-step task, check `05 Playbooks/`
  for a matching proven flow — found one → load it and follow it to the
  end (never re-derive, never stop halfway). New repeatable flow proven →
  distill it into a playbook the same turn (checklist + gotchas, not a
  story) and list it below with keywords.
- When a lasting fact is learned, write it to the right folder immediately — never stockpile for later.
- At the end of a work session, add `04 Sessions/YYYY-MM-DD <topic>.md`: what happened, what was decided, next steps.
- Never store raw tokens/keys — only the state of where each is configured (`03 Credentials/state.md`).

## Structure
- `01 User/` — user profile, preferences
- `02 Projects/` — one dossier per project
- `03 Credentials/state.md` — where each credential is configured
- `04 Sessions/` — dated session logs
- `05 Playbooks/` — proven repeat-task flows (load BEFORE starting a matching task)

## Playbooks
- (empty — a repeatable flow goes here once proven, with KEYWORDS for matching)
EOF
  info "Memory vault created: $VAULT (open this folder as a vault in the Obsidian app)"
fi
# existing vaults gain the Playbooks folder (idempotent upgrade)
mkdir -p "$VAULT/05 Playbooks" 2>/dev/null || true

refresh_config() {
  # Default setup: opencode Zen is the default model provider (`zyvo auth login`
  # to sign in free with GitHub); Kilo Code works by setting KILO_API_KEY.
  # The full model catalogs load automatically from the models.dev registry —
  # nothing to fetch or curate here.
  CONFIG_URL="https://raw.githubusercontent.com/${GITHUB_REPO}/main/config/zyvo.json"
  if curl -fsSL -m 30 "$CONFIG_URL" -o "$CONFIG_FILE.tmp" 2>/dev/null \
     && [ -s "$CONFIG_FILE.tmp" ] \
     && [ "$(head -c1 "$CONFIG_FILE.tmp" 2>/dev/null)" = "{" ]; then
    [ -f "$CONFIG_FILE" ] && cp "$CONFIG_FILE" "$CONFIG_FILE.bak"
    mv "$CONFIG_FILE.tmp" "$CONFIG_FILE"
    info "Default config installed (opencode Zen + Kilo Code)"
  else
    rm -f "$CONFIG_FILE.tmp"
    info "no config shipped in repo - keeping local (CLI config = source of truth)"
    warn "Could not fetch the default config — keeping what you have"
  fi
}

# ---------------------------------------------------------------
# 4. Local state
# ---------------------------------------------------------------
INSTALLED=false; [ -f "$BIN" ] && INSTALLED=true
LOCAL_BUILD="none"; LOCAL_CORE=""; LOCAL_GRAPH=""
if [ -f "$META" ]; then
  LOCAL_BUILD="$(grep '^build=' "$META" | cut -d= -f2 || echo none)"
  LOCAL_CORE="$(grep '^core=' "$META" | cut -d= -f2 || echo 0)"
  LOCAL_GRAPH="$(grep '^graph=' "$META" | cut -d= -f2 || echo 0)"
fi

save_meta() {
  {
    echo "build=$REMOTE_BUILD_ID"
    echo "core=$REMOTE_CORE"
    echo "graph=$REMOTE_GRAPH"
    echo "total=$REMOTE_TOTAL"
  } > "$META"
}

# ---------------------------------------------------------------
# 5. Decide the update path
# ---------------------------------------------------------------
CURRENT=false
[ "$INSTALLED" = true ] && [ "$LOCAL_BUILD" = "$REMOTE_BUILD_ID" ] && CURRENT=true

NEED_FULL=false
NEED_GRAPH=false
[ "$ARCH_TAG" = "x86_64" ] && NEED_FULL=true  # delta graph is aarch64-only
if [ "$FORCE" = true ]; then NEED_FULL=true
elif [ "$CURRENT" = true ]; then NEED_FULL=false
elif [ "$INSTALLED" = false ]; then NEED_FULL=true
elif [ "$LOCAL_BUILD" = "none" ]; then NEED_FULL=true
elif [ -z "$REMOTE_CORE" ]; then NEED_FULL=true
elif [ "$REMOTE_CORE" = "$LOCAL_CORE" ]; then NEED_GRAPH=true
else NEED_FULL=true
fi

# ---------------------------------------------------------------
# 5a. Fast path: everything current
# ---------------------------------------------------------------
if [ "$CURRENT" = true ] && [ "$NEED_FULL" = false ] && [ "$NEED_GRAPH" = false ]; then
  refresh_config
  deploy_skills
  echo ""
  echo -e "${GREEN}✔ Everything up to date (v${LATEST_VERSION}, build ${REMOTE_BUILD_ID}).${NC}"
  echo "Start it with:  ${BINARY_NAME}"
  exit 0
fi

refresh_config

# ---------------------------------------------------------------
# 5b. Delta path: graph-only update (~11MB)
# ---------------------------------------------------------------
if [ "$NEED_GRAPH" = true ]; then
  info "Delta update available — downloading only the changed code graph..."
  TMP_DIR="$(mktemp -d)"
  GRAPH_ZST="${TMP_DIR}/graph.bin.zst"
  GRAPH_BIN="${TMP_DIR}/graph.bin"
  NEW_BIN="${TMP_DIR}/zyvo.new"

  curl -fL -C - --retry 3 --progress-bar "$GRAPH_URL" -o "$GRAPH_ZST" || die "Graph download failed."
  zstd -d -f "$GRAPH_ZST" -o "$GRAPH_BIN" || die "Graph decompress failed."
  ACTUAL=$(stat -c%s "$GRAPH_BIN" 2>/dev/null || echo 0)
  [ "$ACTUAL" = "$REMOTE_GRAPH" ] || die "Graph size mismatch ($ACTUAL != $REMOTE_GRAPH)."

  CORE_SIZE="$LOCAL_CORE"
  cp "$BIN" "${TMP_DIR}/old.bin"
  head -c "$CORE_SIZE" "${TMP_DIR}/old.bin" > "$NEW_BIN"
  cat "$GRAPH_BIN" >> "$NEW_BIN"
  TOTAL=$((CORE_SIZE + REMOTE_GRAPH + 8))
  i=0
  while [ $i -lt 8 ]; do
    b=$(( (TOTAL >> (8*i)) & 255 ))
    printf "\\$(printf '%03o' "$b")" >> "$NEW_BIN"
    i=$((i+1))
  done
  chmod 755 "$NEW_BIN"

  cp "$BIN" "${TMP_DIR}/zyvo.bak"
  mv "$NEW_BIN" "$BIN"
  if "$BIN" --version >/dev/null 2>&1; then
    save_meta
    rm -rf "$TMP_DIR"
    echo -e "${GREEN}✔ Delta update applied (v${LATEST_VERSION}) — graph-only download.${NC}"
    echo "Start it with:  ${BINARY_NAME}"
    exit 0
  else
    warn "New binary failed smoke test — rolling back and doing a full download..."
    cp "${TMP_DIR}/zyvo.bak" "$BIN"
    rm -rf "$TMP_DIR"
  fi
fi

# ---------------------------------------------------------------
# 5c. Full path: download + install the complete package
# ---------------------------------------------------------------
ASSET_PATTERN="android-${ARCH_TAG}.tar.zst"
FULL_URL="$(asset_url "android-${ARCH_TAG}.tar.zst")"
if [ -z "$FULL_URL" ]; then
  ASSET_PATTERN="android-${ARCH_TAG}.zip"
  FULL_URL="$(asset_url "android-${ARCH_TAG}.zip")"
fi
if [ -z "$FULL_URL" ] && [ "$ARCH_TAG" = "x86_64" ]; then
  die "The x86_64 build is not available yet — CI is building it. Try again shortly, or install on an aarch64 phone."
fi
[ -n "$FULL_URL" ] || die "No package asset found in the latest release of ${GITHUB_REPO}."

info "Downloading full package: $FULL_URL"
TMP_DIR="$(mktemp -d)"
PKG_FILE="${TMP_DIR}/${BINARY_NAME}.pkg"
download_pkg() {
  curl -fL -C - --retry 3 --retry-delay 2 --progress-bar "$FULL_URL" -o "$PKG_FILE"
}
download_pkg || download_pkg || die "Download failed twice. Check your connection and retry."

if [ "${ASSET_PATTERN##*.}" = "zip" ]; then
  check_pkg() { unzip -t "$1" >/dev/null 2>&1; }
  extract_pkg() { unzip -o "$1" -d "$2"; }
else
  check_pkg() { tar --zstd -tf "$1" >/dev/null 2>&1; }
  extract_pkg() { tar --zstd -xf "$1" -C "$2"; }
fi
if ! check_pkg "$PKG_FILE"; then
  warn "Archive looks corrupted — re-downloading once..."
  rm -f "$PKG_FILE"
  curl -fL --progress-bar "$FULL_URL" -o "$PKG_FILE" || die "Download failed again."
  check_pkg "$PKG_FILE" || die "Archive is still corrupted. Please retry later."
fi

info "Installing..."
extract_pkg "$PKG_FILE" "$TMP_DIR"
USR_DIR="${TMP_DIR}/data/data/com.termux/files/usr"
[ -f "${USR_DIR}/bin/${BINARY_NAME}" ] || die "Downloaded archive does not contain ${BINARY_NAME}."

mkdir -p "$PREFIX/bin" "$PREFIX/libexec/zyvo" "$PREFIX/lib"
cp "${USR_DIR}/bin/${BINARY_NAME}" "$PREFIX/bin/${BINARY_NAME}"
chmod 755 "$PREFIX/bin/${BINARY_NAME}"
if [ -f "${USR_DIR}/libexec/zyvo/zyvo.bin" ]; then
  cp "${USR_DIR}/libexec/zyvo/zyvo.bin" "$BIN"
  chmod 755 "$BIN"
else
  die "Downloaded archive does not contain the zyvo binary."
fi
for so in "${USR_DIR}"/lib/*.so; do
  [ -f "$so" ] && cp "$so" "$PREFIX/lib/"
done
rm -f "$PREFIX/bin/opencode" 2>/dev/null || true
rm -rf "$PREFIX/libexec/opencode" 2>/dev/null || true
rm -rf "$TMP_DIR"

if [ -n "$REMOTE_CORE" ]; then save_meta; fi

# ---------------------------------------------------------------
# 6. Default config + smoke test
# ---------------------------------------------------------------
refresh_config
deploy_skills

info "Verifying installation..."
if "$PREFIX/bin/${BINARY_NAME}" --version; then
  echo ""
  echo -e "${GREEN}✔ ${BINARY_NAME} v${LATEST_VERSION} installed successfully!${NC}"
  echo ""
  echo "Next steps:"
  echo "  1. Set an AI provider key (e.g. export ANTHROPIC_API_KEY=...)"
  echo "  2. Start:  ${BINARY_NAME}"
  echo "  Update later with:  ${BINARY_NAME} update"
  echo ""
  echo "Keep the screen on during long sessions:  termux-wake-lock"
else
  die "Installed binary did not run. Please report with the output of:  ${BINARY_NAME} --version"
fi
