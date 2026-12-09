#!/usr/bin/env sh
#shellcheck shell=sh
# =============================================================================
# get-pgrok.sh — Install the pgrok client across Linux distributions
# Usage: curl -sL get.rso.dev/sh/get-pgrok | sh
#        sh get-pgrok.sh [--method=github-release]
#        sh get-pgrok.sh --interactive
#        sh get-pgrok.sh --update
# =============================================================================
# @description pgrok client: expose a local port through a self-hosted pgrokd (ngrok alternative)
# @category Networking Tools
# @tags tunnel, ngrok, reverse-proxy, ssh, localhost, webhook
# @supported All Linux distributions
# @methods github-release
# @verify pgrok --version
# @prereqs curl|wget
# =============================================================================
SCRIPT_VERSION="0.2"
SCRIPT_NAME="GET PGROK"

TOOL_NAME="pgrok"
TOOL_CMD="pgrok"
GITHUB_REPO="pgrok/pgrok"
# Pin a release (e.g. v1.8.0) to match your pgrokd; empty means the latest release.
PGROK_VERSION="${PGROK_VERSION:-}"
INSTALL_DIR="/usr/local/bin"
FALLBACK_DIR="${HOME}/.local/bin"

OPT_INTERACTIVE=""
OPT_METHOD=""
OPT_FORCE=false
OPT_UPDATE=false
_DISTRO_FAMILY=""
_DISTRO_ID=""
_ARCH=""
_AVAILABLE_METHODS=""
_SUDO_CMD=""

log() {
    _log_message="$1"; _log_level="$2"
    _BRed='\033[1;31m'; _BYellow='\033[1;33m'; _BBlue='\033[1;34m'; _BWhite='\033[1;37m'; _NC='\033[0m'
    _timestamp=$(date +%d.%m.%Y-%H:%M:%S-%Z)
    case $(printf '%s' "$_log_level" | tr '[:upper:]' '[:lower:]') in
        "info"|"information") printf "${_BWhite}[INFO][%s %s][%s]: %s${_NC}\n" "$SCRIPT_NAME" "$SCRIPT_VERSION" "$_timestamp" "$_log_message" ;;
        "warn"|"warning") printf "${_BYellow}[WARN][%s %s][%s]: %s${_NC}\n" "$SCRIPT_NAME" "$SCRIPT_VERSION" "$_timestamp" "$_log_message" ;;
        "err"|"error") printf "${_BRed}[ERR][%s %s][%s]: %s${_NC}\n" "$SCRIPT_NAME" "$SCRIPT_VERSION" "$_timestamp" "$_log_message" >&2 ;;
        *) printf "${_BBlue}[DEBUG][%s %s][%s]: %s${_NC}\n" "$SCRIPT_NAME" "$SCRIPT_VERSION" "$_timestamp" "$_log_message" ;;
    esac
}

usage() {
    cat <<'USAGE'
Usage: get-pgrok.sh [OPTIONS]

Install the pgrok client across Linux distributions with automatic distro detection.
The client should match your pgrokd version: set PGROK_VERSION=v1.8.0 to pin one.
The archive is checked against the sha256 digest GitHub publishes for the
release asset; the install stops if the digest is missing or does not match.

Options:
  -i, --interactive       Show interactive menu to pick install method
  -m, --method=METHOD     Use specific install method:
                            github-release
  -u, --update            Update to latest version if already installed
  -f, --force             Force reinstall regardless of current version
  -h, --help              Show this help message
  -v, --version           Show script version

Examples:
  curl -sL get.rso.dev/sh/get-pgrok | sh
  sh get-pgrok.sh --method=github-release
  sh get-pgrok.sh --interactive
  sh get-pgrok.sh --update
  curl -sL get.rso.dev/sh/get-pgrok | PGROK_VERSION=v1.8.0 sh
USAGE
}

parse_args() {
    while [ $# -gt 0 ]; do
        case "$1" in
            -i|--interactive)  OPT_INTERACTIVE=true; shift ;;
            -m|--method)       OPT_METHOD="$2"; shift 2 ;;
            --method=*)        OPT_METHOD="${1#*=}"; shift ;;
            -u|--update)       OPT_UPDATE=true; shift ;;
            -f|--force)        OPT_FORCE=true; shift ;;
            -h|--help)         usage; exit 0 ;;
            -v|--version)      printf '%s %s\n' "$SCRIPT_NAME" "$SCRIPT_VERSION"; exit 0 ;;
            *)                 log "Unknown option: $1" "ERR"; usage; exit 1 ;;
        esac
    done
    if [ -z "$OPT_INTERACTIVE" ]; then
        if [ -t 0 ]; then OPT_INTERACTIVE=true; else OPT_INTERACTIVE=false; fi
    fi
}

detect_distro() {
    if [ ! -f /etc/os-release ]; then
        log "Cannot detect distro" "WARN"; _DISTRO_FAMILY="unknown"; _DISTRO_ID="unknown"; return
    fi
    . /etc/os-release; _DISTRO_ID="$ID"
    case "$ID" in
        ubuntu|debian|linuxmint) _DISTRO_FAMILY="debian" ;;
        rhel|centos|fedora|rocky|almalinux) _DISTRO_FAMILY="rhel" ;;
        amzn) _DISTRO_FAMILY="amazon" ;;
        *) case "$ID_LIKE" in
            *debian*|*ubuntu*) _DISTRO_FAMILY="debian" ;;
            *rhel*|*fedora*|*centos*) _DISTRO_FAMILY="rhel" ;;
            *) _DISTRO_FAMILY="unknown" ;; esac ;;
    esac
    log "Detected distro: $_DISTRO_ID (family: $_DISTRO_FAMILY)" "INFO"
}

detect_arch() {
    _raw_arch=$(uname -m)
    case "$_raw_arch" in
        x86_64)  _ARCH="amd64" ;;
        aarch64) _ARCH="arm64" ;;
        armv7l)  _ARCH="armhf" ;;
        *)       log "Unsupported architecture: $_raw_arch" "ERR"; exit 1 ;;
    esac
    log "Detected architecture: $_ARCH" "INFO"
}

ensure_sudo() {
    if [ "$(id -u)" -eq 0 ]; then _SUDO_CMD=""; return; fi
    if command -v sudo >/dev/null 2>&1; then _SUDO_CMD="sudo"; return; fi
    log "Root privileges required but sudo is not available." "ERR"; exit 1
}

normalize_version() { printf '%s' "$1" | sed 's/^[^0-9]*//'; }

version_gte() {
    _v1=$(normalize_version "$1"); _v2=$(normalize_version "$2")
    [ "$_v1" = "$_v2" ] && return 0
    _v1_major=$(printf '%s' "$_v1" | cut -d. -f1); _v1_minor=$(printf '%s' "$_v1" | cut -d. -f2); _v1_patch=$(printf '%s' "$_v1" | cut -d. -f3)
    _v2_major=$(printf '%s' "$_v2" | cut -d. -f1); _v2_minor=$(printf '%s' "$_v2" | cut -d. -f2); _v2_patch=$(printf '%s' "$_v2" | cut -d. -f3)
    : "${_v1_major:=0}" "${_v1_minor:=0}" "${_v1_patch:=0}"; : "${_v2_major:=0}" "${_v2_minor:=0}" "${_v2_patch:=0}"
    [ "$_v1_major" -gt "$_v2_major" ] 2>/dev/null && return 0; [ "$_v1_major" -lt "$_v2_major" ] 2>/dev/null && return 1
    [ "$_v1_minor" -gt "$_v2_minor" ] 2>/dev/null && return 0; [ "$_v1_minor" -lt "$_v2_minor" ] 2>/dev/null && return 1
    [ "$_v1_patch" -gt "$_v2_patch" ] 2>/dev/null && return 0; [ "$_v1_patch" -lt "$_v2_patch" ] 2>/dev/null && return 1
    return 0
}

get_latest_version() {
    _releases_url="https://github.com/${GITHUB_REPO}/releases/latest"
    _latest=""
    if command -v curl >/dev/null 2>&1; then
        _latest=$(curl -sI "$_releases_url" 2>/dev/null | grep -i '^location:' | sed 's|.*/tag/||; s/[[:space:]]*$//')
    elif command -v wget >/dev/null 2>&1; then
        _latest=$(wget --spider -S "$_releases_url" 2>&1 | grep -i '^ *Location:' | tail -1 | sed 's|.*/tag/||; s/[[:space:]]*$//')
    fi
    # A renamed repo redirects to /releases/latest with no /tag/ component, leaving
    # the whole header line behind. Discard anything that is not tag-shaped so the
    # API fallback below still runs.
    case "$_latest" in
        *[!A-Za-z0-9._+-]*) _latest="" ;;
    esac
    if [ -z "$_latest" ]; then
        _api_url="https://api.github.com/repos/${GITHUB_REPO}/releases/latest"
        if command -v curl >/dev/null 2>&1; then
            _latest=$(curl -fsSL "$_api_url" 2>/dev/null | grep '"tag_name"' | head -1 | cut -d'"' -f4)
        elif command -v wget >/dev/null 2>&1; then
            _latest=$(wget -qO- "$_api_url" 2>/dev/null | grep '"tag_name"' | head -1 | cut -d'"' -f4)
        fi
    fi
    printf '%s' "$_latest"
}

check_existing_install() {
    if ! command -v "$TOOL_CMD" >/dev/null 2>&1; then
        log "$TOOL_NAME is not currently installed" "INFO"; return 0
    fi
    _current_version=$("$TOOL_CMD" --version 2>/dev/null | head -1 || true)
    log "$TOOL_NAME is already installed: $_current_version" "INFO"
    if [ "$OPT_FORCE" = true ]; then log "Force flag set, proceeding with reinstall" "INFO"; return 0; fi
    if [ "$OPT_UPDATE" = true ]; then log "Update flag set, proceeding" "INFO"; return 0; fi
    log "$TOOL_NAME is already installed (use --update to upgrade, --force to reinstall)" "INFO"; exit 0
}

check_prereqs() {
    if ! command -v curl >/dev/null 2>&1 && ! command -v wget >/dev/null 2>&1; then
        log "Missing prerequisite: curl or wget" "ERR"
        log "Install curl or wget first" "ERR"; exit 1
    fi
}

detect_available_methods() {
    _AVAILABLE_METHODS=""; _count=0
    if command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1; then
        _count=$(( _count + 1 ))
        _AVAILABLE_METHODS="${_AVAILABLE_METHODS}${_count}:github-release:Download pre-built binary from GitHub
"
    fi
    if [ -z "$_AVAILABLE_METHODS" ]; then log "No install methods available." "ERR"; exit 1; fi
}

get_method_by_number() {
    printf '%s' "$_AVAILABLE_METHODS" | while IFS=: read -r _num _method _desc; do
        if [ "$_num" = "$1" ]; then printf '%s' "$_method"; return; fi
    done
}
validate_method() {
    _found=false; _old_ifs="$IFS"; IFS='
'
    for _line in $_AVAILABLE_METHODS; do
        _m=$(printf '%s' "$_line" | cut -d: -f2)
        if [ "$_m" = "$1" ]; then _found=true; break; fi
    done; IFS="$_old_ifs"
    if [ "$_found" = false ]; then log "Method '$1' is not available." "ERR"; exit 1; fi
}
get_default_method() { printf '%s' "$_AVAILABLE_METHODS" | head -1 | cut -d: -f2; }
run_menu() {
    printf '\nAvailable install methods for %s:\n' "$TOOL_NAME" >&2
    printf '%s' "$_AVAILABLE_METHODS" | while IFS=: read -r _num _method _desc; do
        [ -z "$_num" ] && continue; printf '  %s) %-18s - %s\n' "$_num" "$_method" "$_desc" >&2
    done
    printf '\nSelect method [1]: ' >&2; read -r _choice; [ -z "$_choice" ] && _choice=1
    case "$_choice" in *[!0-9]*) log "Invalid selection" "ERR"; exit 1 ;; esac
    _selected=$(get_method_by_number "$_choice")
    [ -z "$_selected" ] && { log "Invalid selection" "ERR"; exit 1; }
    printf '%s' "$_selected"
}

ensure_extract_tools() {
    # Minimal images (Amazon Linux 2023, Rocky) ship without tar, gzip, unzip
    # and xz, and tar shells out to the compressor, so install what this
    # download needs before extracting.
    _missing=""
    for _t in "$@"; do
        command -v "$_t" >/dev/null 2>&1 && continue
        if [ "$_t" = "xz" ] && command -v apt-get >/dev/null 2>&1; then
            _missing="$_missing xz-utils"
        elif [ "$_t" = "find" ]; then
            _missing="$_missing findutils"
        else
            _missing="$_missing $_t"
        fi
    done
    [ -z "$_missing" ] && return 0
    log "Installing archive tools:$_missing" "INFO"
    ensure_sudo
    if command -v apt-get >/dev/null 2>&1; then
        $_SUDO_CMD apt-get update -qq >/dev/null 2>&1 || true
        # shellcheck disable=SC2086
        $_SUDO_CMD apt-get install -y -qq $_missing || true
    elif command -v dnf >/dev/null 2>&1; then
        # shellcheck disable=SC2086
        $_SUDO_CMD dnf install -y -q $_missing || true
    elif command -v yum >/dev/null 2>&1; then
        # shellcheck disable=SC2086
        $_SUDO_CMD yum install -y -q $_missing || true
    fi
    return 0
}

# Print the sha256 hex of a file with whichever tool the system has.
sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d' ' -f1
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | cut -d' ' -f1
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 -r "$1" | cut -d' ' -f1
    else
        return 1
    fi
}

# Print the "sha256:<hex>" digest GitHub publishes for one asset of a release
# (releases/tags/<tag> -> assets[].name / .digest). Prints nothing if the
# release or the asset has no digest.
get_asset_digest() {
    _ad_tag="$1"; _ad_name="$2"
    _ad_url="https://api.github.com/repos/${GITHUB_REPO}/releases/tags/${_ad_tag}"
    _ad_json=""
    if command -v curl >/dev/null 2>&1; then
        _ad_json=$(curl -fsSL -H 'Accept: application/vnd.github+json' "$_ad_url" 2>/dev/null) || _ad_json=""
    elif command -v wget >/dev/null 2>&1; then
        _ad_json=$(wget -qO- --header='Accept: application/vnd.github+json' "$_ad_url" 2>/dev/null) || _ad_json=""
    fi
    [ -z "$_ad_json" ] && return 0
    # One key per line, then keep only "name" and "digest". Within an asset
    # object "name" comes before "digest"; a "name" that is not ours resets the
    # match, so an asset without a digest yields nothing.
    # shellcheck disable=SC2020
    printf '%s\n' "$_ad_json" | tr ',{}[]' '\n\n\n\n\n' \
        | grep -E '^[[:space:]]*"(name|digest)"[[:space:]]*:' \
        | sed 's/^[[:space:]]*"\([a-z]*\)"[[:space:]]*:[[:space:]]*"\{0,1\}\([^"]*\)"\{0,1\}.*/\1 \2/' \
        | {
            _ad_hit=0
            while read -r _ad_key _ad_val; do
                if [ "$_ad_key" = "name" ]; then
                    if [ "$_ad_val" = "$_ad_name" ]; then _ad_hit=1; else _ad_hit=0; fi
                elif [ "$_ad_key" = "digest" ] && [ "$_ad_hit" = 1 ]; then
                    printf '%s' "$_ad_val"; break
                fi
            done
        }
}

# Fail closed: no published digest, no hash tool or a mismatch all stop here.
verify_asset() {
    _va_file="$1"; _va_tag="$2"; _va_name="$3"
    _va_digest=$(get_asset_digest "$_va_tag" "$_va_name")
    case "$_va_digest" in
        sha256:*) _va_want=$(printf '%s' "${_va_digest#sha256:}" | tr '[:upper:]' '[:lower:]') ;;
        *)
            log "No sha256 digest published for ${_va_name} (${_va_tag}); the GitHub API may be rate limited. Refusing to install." "ERR"
            exit 1 ;;
    esac
    if [ "${#_va_want}" -ne 64 ] || printf '%s' "$_va_want" | grep -q '[^0-9a-f]'; then
        log "Malformed digest for ${_va_name}: ${_va_digest}" "ERR"; exit 1
    fi
    _va_have=$(sha256_of "$_va_file") || {
        log "No sha256 tool found (sha256sum, shasum or openssl); cannot verify ${_va_name}" "ERR"; exit 1
    }
    if [ "$_va_have" != "$_va_want" ]; then
        log "Checksum mismatch for ${_va_name}: expected ${_va_want}, got ${_va_have}" "ERR"; exit 1
    fi
    log "Checksum verified: sha256 ${_va_have}" "INFO"
}

install_via_github_release() {
    log "Installing $TOOL_NAME via GitHub release..." "INFO"
    _version="$PGROK_VERSION"
    [ -z "$_version" ] && _version=$(get_latest_version)
    [ -z "$_version" ] && { log "Could not determine latest version" "ERR"; exit 1; }
    case "$_version" in v*) ;; *) _version="v${_version}" ;; esac
    _version_num=$(printf '%s' "$_version" | sed 's/^v//')

    case "$_ARCH" in
        amd64) _asset="pgrok_${_version_num}_linux_amd64.tar.gz" ;;
        arm64) _asset="pgrok_${_version_num}_linux_arm64.tar.gz" ;;
        *)     log "Unsupported arch for github-release: $_ARCH" "ERR"; exit 1 ;;
    esac

    _download_url="https://github.com/${GITHUB_REPO}/releases/download/${_version}/${_asset}"
    log "Downloading ${_asset} (${_version})..." "INFO"

    _tmp_dir=$(mktemp -d)
    trap 'rm -rf "$_tmp_dir"' EXIT

    if command -v curl >/dev/null 2>&1; then
        curl -fSL -o "${_tmp_dir}/${_asset}" "$_download_url"
    elif command -v wget >/dev/null 2>&1; then
        wget -q -O "${_tmp_dir}/${_asset}" "$_download_url"
    fi
    verify_asset "${_tmp_dir}/${_asset}" "$_version" "$_asset"

    ensure_extract_tools tar gzip find
    tar -xzf "${_tmp_dir}/${_asset}" -C "$_tmp_dir"
    _binary=$(find "$_tmp_dir" -name "pgrok" -type f | head -1)
    [ -z "$_binary" ] && { log "Binary not found in archive" "ERR"; exit 1; }
    chmod +x "$_binary"

    if [ "$(id -u)" -eq 0 ]; then
        mv "$_binary" "${INSTALL_DIR}/${TOOL_CMD}"
    elif command -v sudo >/dev/null 2>&1; then
        sudo mv "$_binary" "${INSTALL_DIR}/${TOOL_CMD}"
    else
        mkdir -p "$FALLBACK_DIR"
        mv "$_binary" "${FALLBACK_DIR}/${TOOL_CMD}"
        log "Installed to ${FALLBACK_DIR}/${TOOL_CMD}" "WARN"
    fi
    trap - EXIT; rm -rf "$_tmp_dir"
}

verify_install() {
    if ! command -v "$TOOL_CMD" >/dev/null 2>&1; then
        log "$TOOL_NAME installation could not be verified." "ERR"; exit 1
    fi
    _installed_version=$("$TOOL_CMD" --version 2>/dev/null | head -1 || true)
    log "$TOOL_NAME installed successfully: $_installed_version" "INFO"
}

set -e

main() {
    parse_args "$@"
    log "Starting $SCRIPT_NAME v$SCRIPT_VERSION" "INFO"
    detect_distro; detect_arch; check_prereqs; check_existing_install; detect_available_methods
    _method=""
    if [ -n "$OPT_METHOD" ]; then validate_method "$OPT_METHOD"; _method="$OPT_METHOD"
    elif [ "$OPT_INTERACTIVE" = true ]; then _method=$(run_menu)
    else _method=$(get_default_method); fi
    log "Using install method: $_method" "INFO"
    case "$_method" in
        github-release) install_via_github_release ;;
        *) log "Unknown method: $_method" "ERR"; exit 1 ;;
    esac
    verify_install
}

main "$@"
log "Performing clean exit" "INFO"
exit 0
