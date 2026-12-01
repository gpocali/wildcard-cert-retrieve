#!/bin/sh
# ==============================================================================
# wildcard-cert-retrieve - Shared Library (POSIX sh compatible)
# Supports Alpine Linux (ash/OpenRC/crond), Debian/Ubuntu, RHEL/CentOS (systemd)
# ==============================================================================

WCR_VERSION="1.0.0"

# Standard installation paths
WCR_BIN_DIR="/usr/local/bin"
WCR_LIB_DIR="/usr/local/lib/wildcard-cert-retrieve"
WCR_SHARE_DIR="/usr/local/share/wildcard-cert-retrieve"
WCR_CONFIG_DIR="/etc/wildcard-cert-retrieve"
WCR_CONFIG_FILE="${WCR_CONFIG_DIR}/config.conf"
WCR_POST_HOOK="${WCR_CONFIG_DIR}/post-hook.sh"
WCR_SSH_DIR="${WCR_CONFIG_DIR}/ssh"
WCR_LOG_FILE="/var/log/wildcard-cert-retrieve.log"
WCR_STATE_FILE="${WCR_CONFIG_DIR}/last-run.state"

# MOTD markers for static /etc/motd
WCR_MOTD_BEGIN="# BEGIN wildcard-cert-retrieve"
WCR_MOTD_END="# END wildcard-cert-retrieve"

# Default configuration values
set_config_defaults() {
    PF_HOST="${PF_HOST:-192.168.1.1}"
    PF_PORT="${PF_PORT:-22}"
    PF_USER="${PF_USER:-cert-retrieve}"
    PF_REMOTE_DIR="${PF_REMOTE_DIR:-/conf/acme}"

    CERT_NAME="${CERT_NAME:-example.com-Wildcard.all.pem}"
    OUT_NAME="${OUT_NAME:-}"
    EXTRA_CERT_FILES="${EXTRA_CERT_FILES:-}"
    LOCAL_DEST="${LOCAL_DEST:-/etc/ssl/wildcard}"
    CERT_SYMLINK="${CERT_SYMLINK:-}"
    CERT_MODE="${CERT_MODE:-0600}"
    CERT_OWNER="${CERT_OWNER:-}"

    KEY_TYPE="${KEY_TYPE:-ed25519}"
    KEY_PATH="${KEY_PATH:-${WCR_SSH_DIR}/id_${KEY_TYPE}_pfsense}"
    KNOWN_HOSTS="${KNOWN_HOSTS:-${WCR_SSH_DIR}/known_hosts}"
    AUTO_ACCEPT_HOSTKEY="${AUTO_ACCEPT_HOSTKEY:-true}"
    SCP_EXTRA_OPTS="${SCP_EXTRA_OPTS:-}"

    NETWORK_WAIT_TIMEOUT="${NETWORK_WAIT_TIMEOUT:-60}"
    UPDATE_CA_CERTS="${UPDATE_CA_CERTS:-false}"
    VERIFY_CERT="${VERIFY_CERT:-true}"

    POST_DOWNLOAD_CMD="${POST_DOWNLOAD_CMD:-}"
    POST_HOOK_ON_CHANGE_ONLY="${POST_HOOK_ON_CHANGE_ONLY:-false}"

    RENEWAL_SCHEDULE="${RENEWAL_SCHEDULE:-weekly}"
    RENEWAL_CUSTOM_CRON="${RENEWAL_CUSTOM_CRON:-0 3 * * 0}"
    RENEWAL_CUSTOM_ONCALENDAR="${RENEWAL_CUSTOM_ONCALENDAR:-Sun *-*-* 03:00:00}"
    RUN_ON_STARTUP="${RUN_ON_STARTUP:-true}"

    LOG_FILE="${LOG_FILE:-${WCR_LOG_FILE}}"
}

# ------------------------------------------------------------------------------
# Logging Helpers
# ------------------------------------------------------------------------------
_timestamp() {
    date '+%Y-%m-%d %H:%M:%S'
}

_append_log() {
    _lf="${LOG_FILE:-$WCR_LOG_FILE}"
    _ldir=$(dirname "$_lf")
    if [ -d "$_ldir" ] && [ -w "$_ldir" ] || [ -w "$_lf" ]; then
        printf '%s [%s] %s\n' "$(_timestamp)" "$1" "$2" >> "$_lf" 2>/dev/null || true
    fi
}

log_info() {
    printf '[INFO]  %s\n' "$1"
    _append_log "INFO" "$1"
}

log_warn() {
    printf '[WARN]  %s\n' "$1" >&2
    _append_log "WARN" "$1"
}

log_error() {
    printf '[ERROR] %s\n' "$1" >&2
    _append_log "ERROR" "$1"
}

log_success() {
    printf '[OK]    %s\n' "$1"
    _append_log "OK" "$1"
}

# ------------------------------------------------------------------------------
# Privilege & System Detection
# ------------------------------------------------------------------------------
require_root() {
    if [ "$(id -u)" -ne 0 ]; then
        log_error "This command must be run as root (try using sudo)."
        exit 1
    fi
}

detect_init_system() {
    if command -v systemctl >/dev/null 2>&1 && [ -d /run/systemd/system ]; then
        printf 'systemd'
    elif command -v rc-service >/dev/null 2>&1 || [ -f /sbin/openrc-run ]; then
        printf 'openrc'
    else
        printf 'cron'
    fi
}

# ------------------------------------------------------------------------------
# Configuration Load & Save
# ------------------------------------------------------------------------------
load_config() {
    _cfg="${1:-$WCR_CONFIG_FILE}"
    set_config_defaults
    if [ -f "$_cfg" ]; then
        # shellcheck disable=SC1090
        . "$_cfg"
    fi
    # Ensure KEY_PATH stays consistent if unset
    KEY_PATH="${KEY_PATH:-${WCR_SSH_DIR}/id_${KEY_TYPE}_pfsense}"
    KNOWN_HOSTS="${KNOWN_HOSTS:-${WCR_SSH_DIR}/known_hosts}"
    LOG_FILE="${LOG_FILE:-${WCR_LOG_FILE}}"
}

# Escape single quotes for safe POSIX shell variable assignment
_sh_quote() {
    printf "'%s'" "$(printf '%s' "$1" | sed "s/'/'\\\\''/g")"
}

save_config() {
    _cfg="${1:-$WCR_CONFIG_FILE}"
    _dir=$(dirname "$_cfg")
    mkdir -p "$_dir"

    _tmp="${_cfg}.tmp.$$"
    cat > "$_tmp" <<EOF
# ==============================================================================
# wildcard-cert-retrieve configuration
# Generated/updated on $(_timestamp)
# Run 'wildcard-cert-retrieve-setup' to edit interactively.
# ==============================================================================

# --- pfSense Connection ---
PF_HOST=$(_sh_quote "$PF_HOST")
PF_PORT=$(_sh_quote "$PF_PORT")
PF_USER=$(_sh_quote "$PF_USER")
PF_REMOTE_DIR=$(_sh_quote "$PF_REMOTE_DIR")

# --- Certificate Selection & Local Storage ---
CERT_NAME=$(_sh_quote "$CERT_NAME")
OUT_NAME=$(_sh_quote "$OUT_NAME")
EXTRA_CERT_FILES=$(_sh_quote "$EXTRA_CERT_FILES")
LOCAL_DEST=$(_sh_quote "$LOCAL_DEST")
CERT_SYMLINK=$(_sh_quote "$CERT_SYMLINK")
CERT_MODE=$(_sh_quote "$CERT_MODE")
CERT_OWNER=$(_sh_quote "$CERT_OWNER")

# --- SSH Authentication ---
KEY_TYPE=$(_sh_quote "$KEY_TYPE")
KEY_PATH=$(_sh_quote "$KEY_PATH")
KNOWN_HOSTS=$(_sh_quote "$KNOWN_HOSTS")
AUTO_ACCEPT_HOSTKEY=$(_sh_quote "$AUTO_ACCEPT_HOSTKEY")
SCP_EXTRA_OPTS=$(_sh_quote "$SCP_EXTRA_OPTS")

# --- Runtime Behavior ---
NETWORK_WAIT_TIMEOUT=$(_sh_quote "$NETWORK_WAIT_TIMEOUT")
UPDATE_CA_CERTS=$(_sh_quote "$UPDATE_CA_CERTS")
VERIFY_CERT=$(_sh_quote "$VERIFY_CERT")

# --- Post-Download Actions ---
# Command(s) executed after a successful certificate download.
# Available variables: \$LOCAL_PATH, \$LOCAL_DEST, \$FINAL_FILENAME, \$CERT_NAME, \$CERT_CHANGED
POST_DOWNLOAD_CMD=$(_sh_quote "$POST_DOWNLOAD_CMD")
POST_HOOK_ON_CHANGE_ONLY=$(_sh_quote "$POST_HOOK_ON_CHANGE_ONLY")

# --- Scheduling & Startup ---
# Presets: daily | weekly | biweekly | monthly | custom | disabled
RENEWAL_SCHEDULE=$(_sh_quote "$RENEWAL_SCHEDULE")
RENEWAL_CUSTOM_CRON=$(_sh_quote "$RENEWAL_CUSTOM_CRON")
RENEWAL_CUSTOM_ONCALENDAR=$(_sh_quote "$RENEWAL_CUSTOM_ONCALENDAR")
RUN_ON_STARTUP=$(_sh_quote "$RUN_ON_STARTUP")

# --- Logging ---
LOG_FILE=$(_sh_quote "$LOG_FILE")
EOF

    chmod 600 "$_tmp"
    mv -f "$_tmp" "$_cfg"
}

# ------------------------------------------------------------------------------
# SSH Key Management
# ------------------------------------------------------------------------------
ensure_ssh_dir() {
    _ssh_dir=$(dirname "${KEY_PATH:-$WCR_SSH_DIR/id_ed25519_pfsense}")
    mkdir -p "$_ssh_dir"
    chmod 700 "$_ssh_dir"
}

validate_key_type() {
    case "${1:-}" in
        ed25519|rsa|ecdsa) return 0 ;;
        *) return 1 ;;
    esac
}

prompt_key_type() {
    _cur="${1:-ed25519}"
    printf 'Select SSH key type:\n' >&2
    printf '  1) ed25519 (recommended, modern & fast)\n' >&2
    printf '  2) rsa     (4096-bit, widest legacy compatibility)\n' >&2
    printf '  3) ecdsa   (384-bit NIST P-384)\n' >&2
    printf 'Choose [1-3, or type name; Enter to keep "%s"]: ' "$_cur" >&2
    IFS= read -r _kt_choice || _kt_choice=""
    case "$_kt_choice" in
        1|ed25519) printf 'ed25519' ;;
        2|rsa)     printf 'rsa' ;;
        3|ecdsa)   printf 'ecdsa' ;;
        "")        printf '%s' "$_cur" ;;
        *)
            log_warn "Unsupported key type '${_kt_choice}'; keeping '${_cur}'."
            printf '%s' "$_cur"
            ;;
    esac
}

generate_ssh_key() {
    _force="${1:-false}"
    ensure_ssh_dir

    if [ -f "$KEY_PATH" ] && [ "$_force" != "true" ]; then
        log_info "SSH key already exists at $KEY_PATH (preserving existing key)."
        return 0
    fi

    if ! validate_key_type "$KEY_TYPE"; then
        log_error "Unsupported KEY_TYPE '${KEY_TYPE}'. Supported types: ed25519, rsa, ecdsa."
        return 1
    fi

    if ! command -v ssh-keygen >/dev/null 2>&1; then
        log_error "ssh-keygen not found. Please install openssh-client."
        return 1
    fi

    _comment="wildcard-cert-retrieve@$(hostname 2>/dev/null || printf 'host')"
    log_info "Generating new ${KEY_TYPE} SSH key at ${KEY_PATH}..."

    if [ "$_force" = "true" ]; then
        rm -f "$KEY_PATH" "${KEY_PATH}.pub"
    fi

    case "$KEY_TYPE" in
        ed25519)
            ssh-keygen -t ed25519 -f "$KEY_PATH" -N "" -C "$_comment" -q
            ;;
        rsa)
            ssh-keygen -t rsa -b 4096 -f "$KEY_PATH" -N "" -C "$_comment" -q
            ;;
        ecdsa)
            ssh-keygen -t ecdsa -b 384 -f "$KEY_PATH" -N "" -C "$_comment" -q
            ;;
    esac

    chmod 600 "$KEY_PATH"
    chmod 644 "${KEY_PATH}.pub"
    log_success "SSH key generated at ${KEY_PATH}"
}

show_public_key() {
    _pub="${KEY_PATH}.pub"
    if [ ! -f "$_pub" ]; then
        log_error "Public key not found at $_pub. Run 'wildcard-cert-retrieve-setup' first."
        return 1
    fi
    printf '\n'
    printf '==============================================================================\n'
    printf '  SSH Public Key (copy into pfSense -> System -> User Manager -> Authorized Keys)\n'
    printf '==============================================================================\n'
    cat "$_pub"
    printf '==============================================================================\n\n'
}

add_known_host() {
    ensure_ssh_dir
    touch "$KNOWN_HOSTS"
    chmod 600 "$KNOWN_HOSTS"

    if [ "$PF_PORT" = "22" ]; then
        _host_pattern="$PF_HOST"
    else
        _host_pattern="\[${PF_HOST}\]:${PF_PORT}"
    fi

    if grep -qE "(^|,)${_host_pattern}( |,|$)" "$KNOWN_HOSTS" 2>/dev/null; then
        return 0
    fi

    if [ "$AUTO_ACCEPT_HOSTKEY" != "true" ]; then
        log_warn "Host $PF_HOST:$PF_PORT not in $KNOWN_HOSTS and AUTO_ACCEPT_HOSTKEY is not 'true' (current value: '${AUTO_ACCEPT_HOSTKEY}')."
        return 1
    fi

    if ! command -v ssh-keyscan >/dev/null 2>&1; then
        log_warn "ssh-keyscan not found; cannot automatically add host key."
        return 1
    fi

    log_info "Scanning SSH host key for ${PF_HOST}:${PF_PORT}..."
    _keys=$(ssh-keyscan -p "$PF_PORT" -T 10 "$PF_HOST" 2>/dev/null)
    if [ -n "$_keys" ]; then
        printf '%s\n' "$_keys" >> "$KNOWN_HOSTS"
        log_success "Added ${PF_HOST}:${PF_PORT} to ${KNOWN_HOSTS}"
        return 0
    else
        log_warn "Could not scan host key from ${PF_HOST}:${PF_PORT}."
        return 1
    fi
}

# ------------------------------------------------------------------------------
# Schedule Mapping
# ------------------------------------------------------------------------------
schedule_to_cron() {
    case "${1:-weekly}" in
        daily)    printf '0 3 * * *' ;;
        weekly)   printf '0 3 * * 0' ;;
        biweekly) printf '0 3 1,15 * *' ;;
        monthly)  printf '0 3 1 * *' ;;
        custom)   printf '%s' "${RENEWAL_CUSTOM_CRON:-0 3 * * 0}" ;;
        disabled) printf '' ;;
        *)        printf '0 3 * * 0' ;;
    esac
}

schedule_to_systemd() {
    case "${1:-weekly}" in
        daily)    printf '*-*-* 03:00:00' ;;
        weekly)   printf 'Sun *-*-* 03:00:00' ;;
        biweekly) printf '*-*-01,15 03:00:00' ;;
        monthly)  printf '*-*-01 03:00:00' ;;
        custom)   printf '%s' "${RENEWAL_CUSTOM_ONCALENDAR:-Sun *-*-* 03:00:00}" ;;
        disabled) printf '' ;;
        *)        printf 'Sun *-*-* 03:00:00' ;;
    esac
}

# ------------------------------------------------------------------------------
# Service & Schedule Registration (systemd / OpenRC / cron)
# ------------------------------------------------------------------------------
_update_cron_entries() {
    _cron_expr="$1"
    _include_reboot="$2"
    _cron_file="/etc/cron.d/wildcard-cert-retrieve"

    if [ -d /etc/cron.d ]; then
        if [ -z "$_cron_expr" ] && [ "$_include_reboot" != "true" ]; then
            rm -f "$_cron_file"
            return 0
        fi
        {
            printf '# Managed by wildcard-cert-retrieve\n'
            printf 'SHELL=/bin/sh\n'
            printf 'PATH=/usr/local/sbin:/usr/local/bin:/sbin:/bin:/usr/sbin:/usr/bin\n'
            if [ -n "$_cron_expr" ]; then
                printf '%s root %s/wildcard-cert-retrieve >> %s 2>&1\n' \
                    "$_cron_expr" "$WCR_BIN_DIR" "$LOG_FILE"
            fi
            if [ "$_include_reboot" = "true" ]; then
                printf '@reboot root %s/wildcard-cert-retrieve >> %s 2>&1\n' \
                    "$WCR_BIN_DIR" "$LOG_FILE"
            fi
        } > "$_cron_file"
        chmod 644 "$_cron_file"
    else
        # BusyBox / Alpine crontabs (/etc/crontabs/root or crontab -l)
        _tmp_cron="/tmp/wcr-crontab.$$"
        (crontab -l 2>/dev/null || true) | grep -v "wildcard-cert-retrieve" > "$_tmp_cron" || true
        if [ -n "$_cron_expr" ]; then
            printf '%s %s/wildcard-cert-retrieve >> %s 2>&1\n' \
                "$_cron_expr" "$WCR_BIN_DIR" "$LOG_FILE" >> "$_tmp_cron"
        fi
        if [ "$_include_reboot" = "true" ]; then
            printf '@reboot %s/wildcard-cert-retrieve >> %s 2>&1\n' \
                "$WCR_BIN_DIR" "$LOG_FILE" >> "$_tmp_cron"
        fi
        crontab "$_tmp_cron" 2>/dev/null || log_warn "Could not update root crontab automatically."
        rm -f "$_tmp_cron"
    fi
}

apply_schedule_and_startup() {
    _init=$(detect_init_system)
    log_info "Configuring services and schedule (detected init: ${_init})..."

    case "$_init" in
        systemd)
            _sd_dir="/etc/systemd/system"
            if [ -d "${WCR_SHARE_DIR}/services/systemd" ]; then
                cp "${WCR_SHARE_DIR}/services/systemd/wildcard-cert-retrieve.service" "${_sd_dir}/"
                cp "${WCR_SHARE_DIR}/services/systemd/wildcard-cert-retrieve-boot.service" "${_sd_dir}/"
            fi

            _oncal=$(schedule_to_systemd "$RENEWAL_SCHEDULE")
            if [ -n "$_oncal" ]; then
                sed "s|@ON_CALENDAR@|${_oncal}|g" \
                    "${WCR_SHARE_DIR}/services/systemd/wildcard-cert-retrieve.timer" \
                    > "${_sd_dir}/wildcard-cert-retrieve.timer"
                systemctl daemon-reload
                systemctl enable --now wildcard-cert-retrieve.timer >/dev/null 2>&1 || true
                log_success "Enabled systemd timer (OnCalendar=${_oncal})."
            else
                systemctl disable --now wildcard-cert-retrieve.timer >/dev/null 2>&1 || true
                rm -f "${_sd_dir}/wildcard-cert-retrieve.timer"
                systemctl daemon-reload
                log_info "Disabled scheduled systemd timer (RENEWAL_SCHEDULE=disabled)."
            fi

            if [ "$RUN_ON_STARTUP" = "true" ]; then
                systemctl enable wildcard-cert-retrieve-boot.service >/dev/null 2>&1 || true
                log_success "Enabled startup service (wildcard-cert-retrieve-boot.service)."
            else
                systemctl disable wildcard-cert-retrieve-boot.service >/dev/null 2>&1 || true
                log_info "Disabled startup service."
            fi
            ;;

        openrc)
            if [ -f "${WCR_SHARE_DIR}/services/openrc/wildcard-cert-retrieve" ]; then
                cp "${WCR_SHARE_DIR}/services/openrc/wildcard-cert-retrieve" /etc/init.d/wildcard-cert-retrieve
                chmod 755 /etc/init.d/wildcard-cert-retrieve
            fi

            if [ "$RUN_ON_STARTUP" = "true" ]; then
                rc-update add wildcard-cert-retrieve default >/dev/null 2>&1 || true
                log_success "Enabled OpenRC startup service (default runlevel)."
            else
                rc-update del wildcard-cert-retrieve default >/dev/null 2>&1 || true
                log_info "Disabled OpenRC startup service."
            fi

            _cron_expr=$(schedule_to_cron "$RENEWAL_SCHEDULE")
            _update_cron_entries "$_cron_expr" "false"
            if [ -n "$_cron_expr" ]; then
                log_success "Configured cron schedule: ${_cron_expr}"
            else
                log_info "Disabled scheduled cron job."
            fi
            ;;

        cron|*)
            _cron_expr=$(schedule_to_cron "$RENEWAL_SCHEDULE")
            _update_cron_entries "$_cron_expr" "$RUN_ON_STARTUP"
            log_success "Updated cron entries (schedule='${_cron_expr:-disabled}', startup=${RUN_ON_STARTUP})."
            ;;
    esac
}

remove_schedule_and_startup() {
    _init=$(detect_init_system)
    case "$_init" in
        systemd)
            systemctl disable --now wildcard-cert-retrieve.timer >/dev/null 2>&1 || true
            systemctl disable wildcard-cert-retrieve-boot.service >/dev/null 2>&1 || true
            rm -f /etc/systemd/system/wildcard-cert-retrieve.service \
                  /etc/systemd/system/wildcard-cert-retrieve.timer \
                  /etc/systemd/system/wildcard-cert-retrieve-boot.service
            systemctl daemon-reload >/dev/null 2>&1 || true
            ;;
        openrc)
            rc-update del wildcard-cert-retrieve default >/dev/null 2>&1 || true
            rm -f /etc/init.d/wildcard-cert-retrieve
            _update_cron_entries "" "false"
            ;;
        cron|*)
            _update_cron_entries "" "false"
            ;;
    esac
}

# ------------------------------------------------------------------------------
# MOTD Addendum Management
# ------------------------------------------------------------------------------
install_motd() {
    _motd_src_dir="${1:-${WCR_SHARE_DIR}/motd}"

    if [ -d /etc/update-motd.d ]; then
        if [ -f "${_motd_src_dir}/99-wildcard-cert-retrieve" ]; then
            cp "${_motd_src_dir}/99-wildcard-cert-retrieve" /etc/update-motd.d/99-wildcard-cert-retrieve
            chmod 755 /etc/update-motd.d/99-wildcard-cert-retrieve
            log_success "Installed dynamic MOTD script at /etc/update-motd.d/99-wildcard-cert-retrieve"
        fi
    else
        # Static /etc/motd (e.g. Alpine Linux) - update cleanly between markers
        _motd_file="/etc/motd"
        _tmp_motd="/tmp/wcr-motd.$$"
        if [ -f "$_motd_file" ]; then
            awk -v b="$WCR_MOTD_BEGIN" -v e="$WCR_MOTD_END" '
                $0 == b { skip=1; next }
                $0 == e { skip=0; next }
                !skip { print }
            ' "$_motd_file" > "$_tmp_motd"
        else
            : > "$_tmp_motd"
        fi

        if [ -f "${_motd_src_dir}/motd-addendum.txt" ]; then
            {
                printf '%s\n' "$WCR_MOTD_BEGIN"
                cat "${_motd_src_dir}/motd-addendum.txt"
                printf '%s\n' "$WCR_MOTD_END"
            } >> "$_tmp_motd"
            mv -f "$_tmp_motd" "$_motd_file"
            chmod 644 "$_motd_file"
            log_success "Updated MOTD addendum in /etc/motd"
        else
            rm -f "$_tmp_motd"
        fi
    fi
}

remove_motd() {
    rm -f /etc/update-motd.d/99-wildcard-cert-retrieve
    if [ -f /etc/motd ] && grep -qF "$WCR_MOTD_BEGIN" /etc/motd 2>/dev/null; then
        _tmp_motd="/tmp/wcr-motd-rm.$$"
        awk -v b="$WCR_MOTD_BEGIN" -v e="$WCR_MOTD_END" '
            $0 == b { skip=1; next }
            $0 == e { skip=0; next }
            !skip { print }
        ' /etc/motd > "$_tmp_motd"
        mv -f "$_tmp_motd" /etc/motd
        chmod 644 /etc/motd
    fi
}
