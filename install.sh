#!/bin/sh
# ==============================================================================
# wildcard-cert-retrieve - Idempotent Installer & Updater
# ==============================================================================
# Safe to run multiple times:
#   - Fresh install: installs scripts, templates, services, and MOTD addendum.
#   - Update run:    updates scripts, service definitions, and MOTD addendum
#                    WITHOUT overwriting existing config, post-hook, or SSH keys.
# ==============================================================================

set -eu

REPO_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)

if [ ! -f "${REPO_DIR}/lib/common.sh" ]; then
    printf '[ERROR] Cannot find lib/common.sh in %s\n' "$REPO_DIR" >&2
    exit 1
fi

# shellcheck source=/dev/null
. "${REPO_DIR}/lib/common.sh"

usage() {
    cat <<EOF
wildcard-cert-retrieve installer/updater v${WCR_VERSION}

Usage:
  sudo ./install.sh [OPTIONS]

Options:
  --run-setup     Launch interactive setup wizard after installation
  --no-motd       Do not install or update the MOTD addendum
  --no-services   Do not register or update system services/schedules
  -h, --help      Show this help message

Note:
  Re-running install.sh updates binaries, libraries, service templates, and MOTD
  while preserving existing configuration, post-hook scripts, and SSH keys.
EOF
}

RUN_SETUP="false"
INSTALL_MOTD="true"
REGISTER_SERVICES="true"

while [ $# -gt 0 ]; do
    case "$1" in
        --run-setup)   RUN_SETUP="true"; shift ;;
        --no-motd)     INSTALL_MOTD="false"; shift ;;
        --no-services) REGISTER_SERVICES="false"; shift ;;
        -h|--help)     usage; exit 0 ;;
        *)
            log_error "Unknown option: $1 (use --help for usage)"
            exit 1
            ;;
    esac
done

require_root

IS_UPDATE="false"
if [ -f "$WCR_CONFIG_FILE" ]; then
    IS_UPDATE="true"
fi

printf '\n'
printf '==============================================================================\n'
if [ "$IS_UPDATE" = "true" ]; then
    printf '  Updating wildcard-cert-retrieve to v%s\n' "$WCR_VERSION"
else
    printf '  Installing wildcard-cert-retrieve v%s\n' "$WCR_VERSION"
fi
printf '==============================================================================\n\n'

# 1. Dependency checks
_missing=""
for _cmd in scp ssh-keygen ssh-keyscan; do
    if ! command -v "$_cmd" >/dev/null 2>&1; then
        _missing="${_missing} ${_cmd}"
    fi
done
if [ -n "$_missing" ]; then
    log_warn "Missing required tools:${_missing}"
    log_warn "Please install openssh-client (e.g. 'apk add openssh-client' or 'apt install openssh-client')."
fi
if ! command -v openssl >/dev/null 2>&1; then
    log_warn "Optional tool 'openssl' not found (used for certificate verification & expiry status)."
fi

# 2. Install library, binaries, and templates
log_info "Installing library to ${WCR_LIB_DIR}..."
mkdir -p "$WCR_LIB_DIR"
cp "${REPO_DIR}/lib/common.sh" "${WCR_LIB_DIR}/common.sh"
chmod 644 "${WCR_LIB_DIR}/common.sh"

log_info "Installing executables to ${WCR_BIN_DIR}..."
mkdir -p "$WCR_BIN_DIR"
cp "${REPO_DIR}/bin/wildcard-cert-retrieve" "${WCR_BIN_DIR}/wildcard-cert-retrieve"
cp "${REPO_DIR}/bin/wildcard-cert-retrieve-setup" "${WCR_BIN_DIR}/wildcard-cert-retrieve-setup"
chmod 755 "${WCR_BIN_DIR}/wildcard-cert-retrieve" "${WCR_BIN_DIR}/wildcard-cert-retrieve-setup"

log_info "Installing templates and resources to ${WCR_SHARE_DIR}..."
mkdir -p "${WCR_SHARE_DIR}/services/systemd" \
         "${WCR_SHARE_DIR}/services/openrc" \
         "${WCR_SHARE_DIR}/motd" \
         "${WCR_SHARE_DIR}/config"

cp "${REPO_DIR}/services/systemd/wildcard-cert-retrieve.service" "${WCR_SHARE_DIR}/services/systemd/"
cp "${REPO_DIR}/services/systemd/wildcard-cert-retrieve.timer" "${WCR_SHARE_DIR}/services/systemd/"
cp "${REPO_DIR}/services/systemd/wildcard-cert-retrieve-boot.service" "${WCR_SHARE_DIR}/services/systemd/"
cp "${REPO_DIR}/services/openrc/wildcard-cert-retrieve" "${WCR_SHARE_DIR}/services/openrc/"
cp "${REPO_DIR}/motd/99-wildcard-cert-retrieve" "${WCR_SHARE_DIR}/motd/"
cp "${REPO_DIR}/motd/motd-addendum.txt" "${WCR_SHARE_DIR}/motd/"
cp "${REPO_DIR}/config/config.conf.example" "${WCR_SHARE_DIR}/config/"
cp "${REPO_DIR}/config/post-hook.sh.example" "${WCR_SHARE_DIR}/config/"

# 3. Create config & SSH directories WITHOUT overwriting existing config or keys
mkdir -p "$WCR_CONFIG_DIR" "$WCR_SSH_DIR"
chmod 755 "$WCR_CONFIG_DIR"
chmod 700 "$WCR_SSH_DIR"

if [ -f "$WCR_CONFIG_FILE" ]; then
    log_info "Preserving existing configuration: ${WCR_CONFIG_FILE}"
else
    cp "${REPO_DIR}/config/config.conf.example" "$WCR_CONFIG_FILE"
    chmod 600 "$WCR_CONFIG_FILE"
    log_success "Created initial configuration: ${WCR_CONFIG_FILE}"
fi

if [ -f "$WCR_POST_HOOK" ]; then
    log_info "Preserving existing post-hook script: ${WCR_POST_HOOK}"
else
    cp "${REPO_DIR}/config/post-hook.sh.example" "$WCR_POST_HOOK"
    chmod 700 "$WCR_POST_HOOK"
    log_success "Created initial post-hook script: ${WCR_POST_HOOK}"
fi

# Note: Existing SSH keys in ${WCR_SSH_DIR} (or custom KEY_PATH) are never touched.
if [ -n "$(ls -A "$WCR_SSH_DIR" 2>/dev/null || true)" ]; then
    log_info "Preserving existing SSH keys in ${WCR_SSH_DIR}"
fi

# Ensure log file exists with safe permissions
if [ ! -f "$WCR_LOG_FILE" ]; then
    touch "$WCR_LOG_FILE" 2>/dev/null || true
    chmod 640 "$WCR_LOG_FILE" 2>/dev/null || true
fi

# 4. Install or update MOTD addendum
if [ "$INSTALL_MOTD" = "true" ]; then
    install_motd "${WCR_SHARE_DIR}/motd"
else
    log_info "Skipping MOTD addendum (--no-motd)."
fi

# 5. Register or refresh services according to configuration
load_config "$WCR_CONFIG_FILE"
if [ "$REGISTER_SERVICES" = "true" ]; then
    apply_schedule_and_startup
else
    log_info "Skipping service registration (--no-services)."
fi

printf '\n'
if [ "$IS_UPDATE" = "true" ]; then
    log_success "Update complete! Existing configuration, post-hook, and SSH keys were preserved."
else
    log_success "Installation complete!"
    printf '\nNext step: run the interactive setup wizard to generate your SSH key and configure pfSense:\n'
    printf '  sudo wildcard-cert-retrieve-setup\n\n'
fi

if [ "$RUN_SETUP" = "true" ]; then
    exec "${WCR_BIN_DIR}/wildcard-cert-retrieve-setup"
fi
