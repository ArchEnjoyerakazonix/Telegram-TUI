#!/usr/bin/env bash
set -euo pipefail

# Telegram-TUI — Universal One-Click Installer (Linux / macOS / WSL2)
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/ArchEnjoyerakazonix/Telegram-TUI/main/install.sh | bash
#   ./install.sh [--mock-only] [--prefix DIR] [--no-system-deps] [-y] [--uninstall]

REPO_URL="${TG_TUI_REPO:-https://github.com/ArchEnjoyerakazonix/Telegram-TUI.git}"
BRANCH="${TG_TUI_BRANCH:-main}"

PREFIX="${HOME}/.local"
MOCK_ONLY=0
NO_SYSTEM_DEPS=0
AUTO_YES=0
UNINSTALL=0

c_reset=$'\033[0m'
c_bold=$'\033[1m'
c_cyan=$'\033[36m'
c_green=$'\033[32m'
c_yellow=$'\033[33m'
c_red=$'\033[31m'

info()  { printf "%s[telegram-tui]%s %s\n" "${c_cyan}${c_bold}" "${c_reset}" "$*"; }
ok()    { printf "%s[ok]%s %s\n" "${c_green}${c_bold}" "${c_reset}" "$*"; }
warn()  { printf "%s[warn]%s %s\n" "${c_yellow}${c_bold}" "${c_reset}" "$*"; }
err()   { printf "%s[error]%s %s\n" "${c_red}${c_bold}" "${c_reset}" "$*" >&2; }

usage() {
  cat <<'EOF'
Telegram-TUI One-Click Installer

Usage:
  ./install.sh [options]
  curl -fsSL https://raw.githubusercontent.com/ArchEnjoyerakazonix/Telegram-TUI/main/install.sh | bash

Options:
  --prefix <dir>      Install launcher to <dir>/bin and data to <dir>/share/telegram-tui (default: ~/.local)
  --mock-only         Install without Telethon (offline demo mode only)
  --no-system-deps    Do not invoke system package managers (use existing tools or uv)
  -y, --yes           Non-interactive mode (accept prompts)
  --uninstall         Remove installed launcher, venv, and cloned source (keeps config/sessions)
  -h, --help          Show this help
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --prefix)         PREFIX="$2"; shift 2 ;;
    --mock-only)      MOCK_ONLY=1; shift ;;
    --no-system-deps) NO_SYSTEM_DEPS=1; shift ;;
    -y|--yes)         AUTO_YES=1; shift ;;
    --uninstall)      UNINSTALL=1; shift ;;
    -h|--help)        usage; exit 0 ;;
    *)                err "Unknown option: $1"; usage; exit 2 ;;
  esac
done

APP_DATA_DIR="${PREFIX}/share/telegram-tui"
BIN_DIR="${PREFIX}/bin"
SRC_CACHE_DIR="${APP_DATA_DIR}/src"
VENV_DIR="${APP_DATA_DIR}/venv"
LAUNCHER="${BIN_DIR}/telegram-tui"

if [[ "${UNINSTALL}" -eq 1 ]]; then
  rm -f "${LAUNCHER}"
  rm -rf "${APP_DATA_DIR}"
  ok "Removed ${LAUNCHER} and ${APP_DATA_DIR} (kept ~/.config/telegram-tui)."
  exit 0
fi

# 1. Detect OS & package manager
OS_KERNEL="$(uname -s)"
DISTRO_ID="unknown"
DISTRO_LIKE=""
DISTRO_PRETTY="${OS_KERNEL}"
IS_WSL=0
if [[ -r /proc/version ]] && grep -qi microsoft /proc/version 2>/dev/null; then
  IS_WSL=1
fi
if [[ "${OS_KERNEL}" == "Linux" && -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  source /etc/os-release
  DISTRO_ID="${ID:-unknown}"
  DISTRO_LIKE="${ID_LIKE:-}"
  DISTRO_PRETTY="${PRETTY_NAME:-$DISTRO_ID}"
fi

detect_family() {
  if [[ "${OS_KERNEL}" == "Darwin" ]]; then
    echo "macos"
    return
  fi
  local combined=" ${DISTRO_ID,,} ${DISTRO_LIKE,,} "
  case "${combined}" in
    *" arch "*|*" cachyos "*|*" endeavouros "*|*" manjaro "*|*" garuda "*|*" artix "*) echo "arch" ;;
    *" ubuntu "*|*" debian "*|*" pop "*|*" linuxmint "*|*" zorin "*|*" neon "*) echo "debian" ;;
    *" fedora "*|*" nobara "*|*" rhel "*|*" rocky "*|*" almalinux "*) echo "fedora" ;;
    *" opensuse "*|*" suse "*|*" sles "*) echo "opensuse" ;;
    *" alpine "*) echo "alpine" ;;
    *) echo "unknown" ;;
  esac
}

FAMILY="$(detect_family)"
info "Detected OS: ${DISTRO_PRETTY}$([[ ${IS_WSL} -eq 1 ]] && echo ' (WSL2)') [family: ${FAMILY}]"

run_priv() {
  if [[ "$(id -u)" -eq 0 ]]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo "$@"
  elif command -v doas >/dev/null 2>&1; then
    doas "$@"
  else
    return 1
  fi
}

# 2. Check Python >= 3.11 + venv
find_python_ge_311() {
  local cand ver major minor
  for cand in python3.14 python3.13 python3.12 python3.11 python3 python; do
    if command -v "${cand}" >/dev/null 2>&1; then
      ver="$("${cand}" -c 'import sys; print(f"{sys.version_info[0]}.{sys.version_info[1]}")' 2>/dev/null || true)"
      if [[ "${ver}" =~ ^([0-9]+)\.([0-9]+)$ ]]; then
        major="${BASH_REMATCH[1]}"
        minor="${BASH_REMATCH[2]}"
        if (( major > 3 || (major == 3 && minor >= 11) )); then
          if "${cand}" -m venv --help >/dev/null 2>&1; then
            command -v "${cand}"
            return 0
          fi
        fi
      fi
    fi
  done
  return 1
}

SYS_NOTES=()
PYTHON_BIN="$(find_python_ge_311 || true)"

# Check media & VCS tools
MISSING_MEDIA=()
command -v mpv >/dev/null 2>&1 || MISSING_MEDIA+=("mpv")
command -v chafa >/dev/null 2>&1 || MISSING_MEDIA+=("chafa")
NEED_GIT=0
command -v git >/dev/null 2>&1 || NEED_GIT=1

if [[ "${NO_SYSTEM_DEPS}" -eq 0 && ( -z "${PYTHON_BIN}" || "${#MISSING_MEDIA[@]}" -gt 0 || "${NEED_GIT}" -eq 1 ) ]]; then
  INSTALL_PKGS=()
  case "${FAMILY}" in
    arch)
      [[ -z "${PYTHON_BIN}" ]] && INSTALL_PKGS+=(python)
      [[ "${NEED_GIT}" -eq 1 ]] && INSTALL_PKGS+=(git)
      for m in "${MISSING_MEDIA[@]}"; do INSTALL_PKGS+=("$m"); done
      if [[ "${#INSTALL_PKGS[@]}" -gt 0 ]]; then
        info "Missing packages on Arch (${INSTALL_PKGS[*]})."
        if [[ "${AUTO_YES}" -eq 1 || ! -t 0 ]] || { read -r -p "Install with pacman? [Y/n] " r && [[ "${r:-Y}" =~ ^[Yy]$ ]]; }; then
          run_priv pacman -S --needed --noconfirm "${INSTALL_PKGS[@]}" || warn "pacman failed; continuing with fallback."
        fi
      fi
      ;;
    debian)
      [[ -z "${PYTHON_BIN}" ]] && INSTALL_PKGS+=(python3 python3-venv)
      [[ "${NEED_GIT}" -eq 1 ]] && INSTALL_PKGS+=(git)
      for m in "${MISSING_MEDIA[@]}"; do INSTALL_PKGS+=("$m"); done
      if [[ "${#INSTALL_PKGS[@]}" -gt 0 ]]; then
        info "Missing packages on Debian/Ubuntu (${INSTALL_PKGS[*]})."
        if [[ "${AUTO_YES}" -eq 1 || ! -t 0 ]] || { read -r -p "Install with apt? [Y/n] " r && [[ "${r:-Y}" =~ ^[Yy]$ ]]; }; then
          run_priv apt-get update && run_priv apt-get install -y "${INSTALL_PKGS[@]}" || warn "apt failed; continuing with fallback."
        fi
      fi
      ;;
    fedora)
      [[ -z "${PYTHON_BIN}" ]] && INSTALL_PKGS+=(python3)
      [[ "${NEED_GIT}" -eq 1 ]] && INSTALL_PKGS+=(git)
      command -v chafa >/dev/null 2>&1 || INSTALL_PKGS+=(chafa)
      if [[ "${#INSTALL_PKGS[@]}" -gt 0 ]]; then
        info "Missing packages on Fedora (${INSTALL_PKGS[*]})."
        if [[ "${AUTO_YES}" -eq 1 || ! -t 0 ]] || { read -r -p "Install with dnf? [Y/n] " r && [[ "${r:-Y}" =~ ^[Yy]$ ]]; }; then
          run_priv dnf install -y "${INSTALL_PKGS[@]}" || true
          if ! command -v mpv >/dev/null 2>&1 && dnf list --available mpv >/dev/null 2>&1; then
            run_priv dnf install -y mpv || true
          fi
        fi
      fi
      ;;
    opensuse)
      [[ -z "${PYTHON_BIN}" ]] && INSTALL_PKGS+=(python311)
      [[ "${NEED_GIT}" -eq 1 ]] && INSTALL_PKGS+=(git)
      for m in "${MISSING_MEDIA[@]}"; do INSTALL_PKGS+=("$m"); done
      if [[ "${#INSTALL_PKGS[@]}" -gt 0 ]]; then
        run_priv zypper --non-interactive install --no-recommends "${INSTALL_PKGS[@]}" || true
      fi
      ;;
    alpine)
      [[ -z "${PYTHON_BIN}" ]] && INSTALL_PKGS+=(python3)
      [[ "${NEED_GIT}" -eq 1 ]] && INSTALL_PKGS+=(git)
      for m in "${MISSING_MEDIA[@]}"; do INSTALL_PKGS+=("$m"); done
      if [[ "${#INSTALL_PKGS[@]}" -gt 0 ]]; then
        run_priv apk add --no-cache "${INSTALL_PKGS[@]}" || true
      fi
      ;;
    macos)
      if command -v brew >/dev/null 2>&1; then
        [[ -z "${PYTHON_BIN}" ]] && INSTALL_PKGS+=(python@3.12)
        [[ "${NEED_GIT}" -eq 1 ]] && INSTALL_PKGS+=(git)
        for m in "${MISSING_MEDIA[@]}"; do INSTALL_PKGS+=("$m"); done
        if [[ "${#INSTALL_PKGS[@]}" -gt 0 ]]; then
          brew install "${INSTALL_PKGS[@]}" || true
        fi
      else
        warn "Homebrew not found; will fallback to uv if Python >= 3.11 is missing."
      fi
      ;;
    *) ;;
  esac
  PYTHON_BIN="$(find_python_ge_311 || true)"
fi

# Fallback to Astral `uv` when system Python < 3.11 (e.g., Ubuntu 22.04) or venv missing
USE_UV=0
if command -v uv >/dev/null 2>&1; then
  UV_BIN="$(command -v uv)"
  if [[ -z "${PYTHON_BIN}" ]]; then
    USE_UV=1
  fi
elif [[ -z "${PYTHON_BIN}" ]]; then
  if command -v curl >/dev/null 2>&1; then
    warn "System Python >= 3.11 with venv not found (common on Ubuntu 22.04 / older LTS)."
    info "Bootstrapping uv to provision an isolated Python 3.12 automatically..."
    curl -LsSf https://astral.sh/uv/install.sh | env UV_UNMANAGED_INSTALL="${APP_DATA_DIR}/uv-bin" sh
    export PATH="${APP_DATA_DIR}/uv-bin:${PATH}"
    UV_BIN="${APP_DATA_DIR}/uv-bin/uv"
    USE_UV=1
  else
    err "Python >= 3.11 (with venv) is required, and neither uv nor curl is available."
    exit 1
  fi
fi

# 3. Obtain or update source tree
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || pwd)"
if [[ -f "${PWD}/pyproject.toml" && -d "${PWD}/src/telegram_tui" ]]; then
  SRC_DIR="${PWD}"
  info "Using local repository: ${SRC_DIR}"
elif [[ -f "${SCRIPT_DIR}/pyproject.toml" && -d "${SCRIPT_DIR}/src/telegram_tui" ]]; then
  SRC_DIR="${SCRIPT_DIR}"
  info "Using repository: ${SRC_DIR}"
else
  SRC_DIR="${SRC_CACHE_DIR}"
  mkdir -p "${APP_DATA_DIR}"
  if [[ -d "${SRC_DIR}/.git" ]]; then
    info "Updating existing checkout in ${SRC_DIR}..."
    git -C "${SRC_DIR}" fetch --depth 1 origin "${BRANCH}"
    git -C "${SRC_DIR}" checkout -q "${BRANCH}"
    git -C "${SRC_DIR}" reset --hard "origin/${BRANCH}"
  elif command -v git >/dev/null 2>&1; then
    info "Cloning ${REPO_URL} into ${SRC_DIR}..."
    git clone --depth 1 --branch "${BRANCH}" "${REPO_URL}" "${SRC_DIR}"
  elif command -v curl >/dev/null 2>&1; then
    info "Downloading source archive (git not found)..."
    rm -rf "${SRC_DIR}"
    mkdir -p "${SRC_DIR}"
    curl -fsSL "https://github.com/ArchEnjoyerakazonix/Telegram-TUI/archive/refs/heads/${BRANCH}.tar.gz" | tar -xz --strip-components=1 -C "${SRC_DIR}"
  else
    err "Neither git nor curl is available to fetch Telegram-TUI."
    exit 1
  fi
fi

# 4. Create/update isolated virtual environment & install
mkdir -p "${APP_DATA_DIR}" "${BIN_DIR}"
INSTALL_TARGET="${SRC_DIR}"
if [[ "${MOCK_ONLY}" -eq 0 ]]; then
  INSTALL_TARGET="${SRC_DIR}[live]"
fi

if [[ "${USE_UV}" -eq 1 ]]; then
  info "Creating isolated venv with Python 3.12 via uv..."
  "${UV_BIN}" venv --python 3.12 "${VENV_DIR}" --allow-existing
  info "Installing ${INSTALL_TARGET}..."
  "${UV_BIN}" pip install --python "${VENV_DIR}/bin/python" --upgrade "${INSTALL_TARGET}"
else
  ok "Using Python: $(${PYTHON_BIN} --version)"
  if [[ ! -x "${VENV_DIR}/bin/python" ]]; then
    info "Creating isolated venv in ${VENV_DIR}..."
    "${PYTHON_BIN}" -m venv "${VENV_DIR}"
  fi
  info "Installing/updating dependencies in ${VENV_DIR}..."
  "${VENV_DIR}/bin/python" -m pip install --upgrade pip >/dev/null
  "${VENV_DIR}/bin/pip" install --upgrade "${INSTALL_TARGET}"
fi

# 5. Expose clean launcher binary
ln -sf "${VENV_DIR}/bin/telegram-tui" "${LAUNCHER}"
ok "Installed command: ${LAUNCHER}"

# 6. Post-install diagnostics (what works & what to update/install optionally)
echo ""
info "Post-install status:"
if command -v chafa >/dev/null 2>&1; then
  ok "chafa found ($(chafa --version | head -n1))"
else
  warn "chafa not found — inline photo previews will fall back to text placeholders."
fi
if command -v mpv >/dev/null 2>&1; then
  ok "mpv found ($(mpv --version | head -n1))"
else
  warn "mpv not found — voice notes and PIP video circles require mpv."
fi
if [[ -n "${KITTY_WINDOW_ID:-}" ]] || [[ "${TERM:-}" == *"kitty"* ]]; then
  if command -v magick >/dev/null 2>&1 || command -v convert >/dev/null 2>&1 || command -v ffmpeg >/dev/null 2>&1; then
    ok "Kitty pixel graphics converter ready."
  else
    warn "Kitty detected without ffmpeg/imagemagick — JPEG photos will use chafa instead of Kitty graphics."
  fi
fi

case ":${PATH}:" in
  *":${BIN_DIR}:"*)
    ok "Run 'telegram-tui' from anywhere (or 'telegram-tui --mode mock' to try without Telegram keys)."
    ;;
  *)
    warn "${BIN_DIR} is not in your PATH. Add this to ~/.bashrc / ~/.zshrc / fish config:"
    printf "  export PATH=\"%s:\$PATH\"\n" "${BIN_DIR}"
    printf "  Then run: %s\n" "${LAUNCHER}"
    ;;
esac
