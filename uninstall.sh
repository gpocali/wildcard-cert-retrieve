#!/bin/sh
# ==============================================================================
# wildcard-cert-retrieve - Uninstaller
# ==============================================================================
# Removes binaries, library, services, and MOTD addendum.
# Preserves /etc/wildcard-cert-retrieve (config, hooks, SSH keys) unless --purge
# is specified.
# ==============================================================================

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
if [ -f "/usr/local/lib/wildcard-cert-retrieve/common.sh" ]; then
    # shellcheck source=/dev/null
    . "/usr/local/lib/wildcard-cert-retrieve/common.sh"
elif [ -f "${SCRIPT_DIR}/lib/common.sh" ]; then
    # shellcheck source=/dev/null
    . "${SCRIPT_DIR}/lib/common.sh"
else
    printf '[ERROR] Cannot locate common.sh library.\n' >&2
    exit 1
fi

PURGE="false"
while [ $# -gt 0 ]; do
    case "$1" in
        --purge) PURGE="true"; shift ;;
        -h|--help)
            cat <<EOF
Usage: sudo ./uninstall.sh [--purge]

Options:
  --purge   Also delete configuration, post-hook, SSH keys, and log file
  -h,--help Show this help message
EOF
            exit 0
            ;;
        *)
            log_error "Unknown option: $1"
            exit 1
            ;;
    esac
done

require_root

log_info "Removing scheduled services and startup entries..."
remove_schedule_and_startup

log_info "Removing MOTD addendum..."
remove_motd

log_info "Removing installed binaries and libraries..."
rm -f "${WCR_BIN_DIR}/wildcard-cert-retrieve" \
      "${WCR_BIN_DIR}/wildcard-cert-retrieve-setup"
rm -rf "$WCR_LIB_DIR" "$WCR_SHARE_DIR"

if [ "$PURGE" = "true" ]; then
    log_warn "Purging configuration, SSH keys, and logs..."
    rm -rf "$WCR_CONFIG_DIR"
    rm -f "$WCR_LOG_FILE"
    log_success "wildcard-cert-retrieve completely removed (purged)."
else
    log_success "wildcard-cert-retrieve uninstalled."
    log_info "Preserved configuration and SSH keys in ${WCR_CONFIG_DIR} (use --purge to remove)."
fi
