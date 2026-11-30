# wildcard-cert-retrieve

A lightweight, POSIX-compliant toolkit for securely pulling shared Let's Encrypt wildcard SSL certificates from a **pfSense** router (running the ACME package) to internal Linux servers over SSH/SCP — without exposing internal servers to the internet or having each host run its own ACME challenge.

Supports **Alpine Linux (ash / OpenRC / crond)**, **Debian / Ubuntu (systemd)**, **RHEL / Rocky / Fedora (systemd)**, and generic **cron-based** Linux systems.

---

## How It Works

1. **pfSense** handles the Let's Encrypt DNS-01 challenge via the ACME package and stores the renewed wildcard certificate in `/conf/acme/`.
2. Each internal server has a dedicated SSH keypair and a corresponding (optionally chrooted/restricted) SSH user on pfSense.
3. `wildcard-cert-retrieve` authenticates with its SSH key, downloads the certificate atomically over SCP, verifies it, saves it to the configured location (and optional symlink), and runs your configured post-download commands/hooks **only if the download succeeds**.
4. Scheduling (systemd timer or cron) and optional boot-time execution (systemd boot service, OpenRC service, or `@reboot`) keep certificates automatically up to date.

---

## Prerequisites

- **pfSense** with the ACME package obtaining a wildcard certificate and SSH enabled (see [docs/PFSENSE_SETUP.md](docs/PFSENSE_SETUP.md)).
- On the client Linux host:
  - `openssh-client` (`scp`, `ssh-keygen`, `ssh-keyscan`)
  - `openssl` *(optional, recommended for certificate verification and expiry display)*
  - `ca-certificates` *(optional, if using `UPDATE_CA_CERTS='true'`)*

Examples:
```sh
# Alpine Linux
apk add openssh-client openssl ca-certificates

# Debian / Ubuntu
apt-get update && apt-get install -y openssh-client openssl ca-certificates
```

---

## Quick Start

### 1. Install
Clone the repository and run `install.sh` as root:
```sh
git clone https://github.com/gpocali/wildcard-cert-retrieve.git
cd wildcard-cert-retrieve
sudo sh install.sh
```
Or install and immediately launch the setup wizard:
```sh
sudo sh install.sh --run-setup
```

### 2. Run Interactive Setup
```sh
sudo wildcard-cert-retrieve-setup
```
The setup wizard walks you through:
- **pfSense connection**: host/IP, SSH port, SSH user, remote directory (`/conf/acme`).
- **SSH key generation**: generates an `ed25519`, 4096-bit `rsa`, or 384-bit `ecdsa` key (preserving any existing key unless you choose to regenerate) and prints the public key to copy into pfSense.
- **Certificate & storage paths**: remote filename, optional local rename, extra files, destination directory, optional symlink, file permissions, and owner.
- **Post-download actions**: inline command(s) and/or `/etc/wildcard-cert-retrieve/post-hook.sh`, plus whether to run hooks on every download or only when the certificate changes.
- **Renewal schedule & startup**: daily, weekly, bi-weekly, monthly, custom, or disabled, and whether to run automatically on system startup.
- **Live connection test**: verifies SSH/SCP access to pfSense immediately.

### 3. Add the Public Key to pfSense
Copy the public key printed during setup (or display it anytime with `wildcard-cert-retrieve --show-key`) into **pfSense → System → User Manager → Edit User → Authorized SSH Keys**. See [docs/PFSENSE_SETUP.md](docs/PFSENSE_SETUP.md) for full details.

### 4. Retrieve the Certificate
```sh
sudo wildcard-cert-retrieve
```

---

## Updating

`install.sh` is **idempotent** and designed to be run again whenever you pull a new version:

```sh
git pull
sudo sh install.sh
```

When run on an existing installation, `install.sh`:
- Updates `/usr/local/bin/wildcard-cert-retrieve`, `/usr/local/bin/wildcard-cert-retrieve-setup`, `/usr/local/lib/wildcard-cert-retrieve/common.sh`, service templates, and the MOTD addendum.
- **Never overwrites** `/etc/wildcard-cert-retrieve/config.conf`, `/etc/wildcard-cert-retrieve/post-hook.sh`, or any SSH keys in `/etc/wildcard-cert-retrieve/ssh/`.
- Refreshes registered systemd/OpenRC/cron services using your existing configuration.

### `install.sh` Options
| Option | Description |
| :--- | :--- |
| `--run-setup` | Launch `wildcard-cert-retrieve-setup` automatically after installation |
| `--no-motd` | Skip installing/updating the MOTD addendum |
| `--no-services` | Install files only without registering/updating services or cron |
| `-h`, `--help` | Show installer usage |

---

## CLI Reference

### `wildcard-cert-retrieve`
```sh
wildcard-cert-retrieve [OPTIONS]
```

| Flag | Description |
| :--- | :--- |
| *(no flags)* | Download certificate(s), update symlink, and run post-download commands/hooks |
| `-c, --config <path>` | Use an alternate configuration file (default: `/etc/wildcard-cert-retrieve/config.conf`) |
| `-f, --force` | Run post-download commands/hooks even if `POST_HOOK_ON_CHANGE_ONLY='true'` and cert is unchanged (with `--generate-key`: overwrite without prompting) |
| `-n, --dry-run` | Show planned transfer, destination, and hooks without modifying files or running commands |
| `--test` | Test SSH/SCP connectivity and verify remote certificate readability using a temporary file |
| `--show-key` | Display the SSH public key for pasting into pfSense |
| `--generate-key [type]` | Generate a new SSH key (`ed25519`, `rsa`, or `ecdsa`), update `config.conf`, and print the new public key. Prompts interactively if `type` is omitted. Alias: `--new-key` |
| `--key-type <type>` | Specify the key type (`ed25519`, `rsa`, `ecdsa`) when using `--generate-key` |
| `--status` | Print configuration summary, schedule, last run result, and local certificate subject/expiry |
| `--setup` | Launch `wildcard-cert-retrieve-setup` |
| `-v, --version` | Display version |
| `-h, --help` | Display help |

### `wildcard-cert-retrieve-setup`
Interactive wizard to generate/view SSH keys, edit `/etc/wildcard-cert-retrieve/config.conf`, edit `/etc/wildcard-cert-retrieve/post-hook.sh`, and apply renewal schedules and startup services. Safe to re-run anytime — existing values are loaded as defaults.

---

## Installed Files & Key Paths

| Path | Purpose | Overwritten on Update? |
| :--- | :--- | :--- |
| `/usr/local/bin/wildcard-cert-retrieve` | Main retrieval & management CLI | Yes |
| `/usr/local/bin/wildcard-cert-retrieve-setup` | Interactive setup wizard | Yes |
| `/usr/local/lib/wildcard-cert-retrieve/common.sh` | Shared library | Yes |
| `/usr/local/share/wildcard-cert-retrieve/` | Service, MOTD, and example templates | Yes |
| `/etc/wildcard-cert-retrieve/config.conf` | Active host configuration (`0600`) | **No (preserved)** |
| `/etc/wildcard-cert-retrieve/post-hook.sh` | Post-download hook script (`0700`) | **No (preserved)** |
| `/etc/wildcard-cert-retrieve/ssh/` | SSH private/public keys & `known_hosts` (`0700`) | **No (preserved)** |
| `/etc/wildcard-cert-retrieve/last-run.state` | Last run timestamp and status | Runtime state |
| `/var/log/wildcard-cert-retrieve.log` | Execution log | Appended |

---

## Services, Scheduling & Startup

`install.sh` and `wildcard-cert-retrieve-setup` automatically detect your init system:

- **systemd** (Debian, Ubuntu, RHEL, Fedora, etc.):
  - Periodic renewal: `wildcard-cert-retrieve.timer` → triggers `wildcard-cert-retrieve.service`
  - Startup retrieval: `wildcard-cert-retrieve-boot.service` (runs after `network-online.target`)
- **OpenRC** (Alpine Linux):
  - Startup retrieval: `/etc/init.d/wildcard-cert-retrieve` added to the `default` runlevel
  - Periodic renewal: managed cron entry (`/etc/cron.d/wildcard-cert-retrieve` or root crontab)
- **Cron fallback**:
  - Periodic renewal and `@reboot` entry in `/etc/cron.d/wildcard-cert-retrieve` or root crontab

---

## MOTD Addendum

When installed (unless `--no-motd` is passed), a quick-reference block of commands and key paths is shown at login:
- On systems with `/etc/update-motd.d/` (Debian/Ubuntu): installs an executable dynamic script `/etc/update-motd.d/99-wildcard-cert-retrieve` that also displays the current schedule and last run status.
- On systems using a static `/etc/motd` (Alpine Linux, etc.): appends a managed block delimited by `# BEGIN wildcard-cert-retrieve` and `# END wildcard-cert-retrieve` so re-running `install.sh` updates it cleanly without duplicating lines.

---

## Uninstalling

```sh
# Remove scripts, services, and MOTD (preserves config & SSH keys)
sudo sh uninstall.sh

# Remove everything including config, post-hook, SSH keys, and logs
sudo sh uninstall.sh --purge
```

---

## Additional Documentation

- [pfSense ACME & SSH User Setup Guide](docs/PFSENSE_SETUP.md)
- [Configuration Parameters, Post-Hooks & Service Examples](docs/CONFIGURATION.md)
