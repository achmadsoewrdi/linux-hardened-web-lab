#!/usr/bin/env bash
# ==============================================================================
# setup-hardening.sh — Automated Hardening Script for linux-hardened-web-lab
# Target OS : Linux Mint / Ubuntu (systemd-based)
# Usage     : sudo ./scripts/setup-hardening.sh
# ==============================================================================

set -euo pipefail

# --- Configuration ------------------------------------------------------------
ADMIN_USER="labadmin"
NGINX_PORT="8088"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CONFIG_DIR="${REPO_ROOT}/configs"

# --- Pre-flight Checks --------------------------------------------------------
if [[ "${EUID}" -ne 0 ]]; then
    echo "[ERROR] Please run this script with sudo: sudo $0" >&2
    exit 1
fi

for cfg in sshd_config.hardened fail2ban-sshd.local nginx-reverse-proxy.conf; do
    if [[ ! -f "${CONFIG_DIR}/${cfg}" ]]; then
        echo "[ERROR] Missing required config file: ${CONFIG_DIR}/${cfg}" >&2
        exit 1
    fi
done

echo "[INFO] Starting hardened Linux web lab provisioning..."

# --- 1. Install Required Packages ---------------------------------------------
echo "[STEP 1/5] Installing required packages..."
apt-get update -qq
DEBIAN_FRONTEND=noninteractive apt-get install -y -qq \
    openssh-server \
    ufw \
    fail2ban \
    python3-systemd \
    nginx || true
# Note: nginx post-install may fail to start on port 80 if apache2 is active;
# this is resolved in Step 5 after disabling the default port-80 site.

# --- 2. SSH Hardening (with Anti-Lockout Guard) -------------------------------
echo "[STEP 2/5] Applying OpenSSH hardening..."
AUTH_KEYS="/home/${ADMIN_USER}/.ssh/authorized_keys"

if ! id "${ADMIN_USER}" &>/dev/null; then
    echo "[ERROR] User '${ADMIN_USER}' does not exist. Create it and copy your SSH key first:" >&2
    echo "        sudo adduser ${ADMIN_USER} && sudo usermod -aG sudo ${ADMIN_USER}" >&2
    echo "        ssh-copy-id -i ~/.ssh/id_ed25519_labadmin.pub ${ADMIN_USER}@127.0.0.1" >&2
    exit 1
fi

if [[ ! -s "${AUTH_KEYS}" ]]; then
    echo "[ERROR] Anti-lockout guard triggered: ${AUTH_KEYS} is missing or empty." >&2
    echo "        Copy your SSH public key before disabling password authentication." >&2
    exit 1
fi

install -m 0644 "${CONFIG_DIR}/sshd_config.hardened" /etc/ssh/sshd_config.d/01-hardening.conf
sshd -t
systemctl enable --now ssh
systemctl restart ssh
echo "[OK] OpenSSH hardened and validated."

# --- 3. UFW Host Firewall -----------------------------------------------------
echo "[STEP 3/5] Configuring UFW firewall..."
ufw default deny incoming
ufw default allow outgoing
ufw allow OpenSSH
ufw allow "${NGINX_PORT}/tcp" comment 'Nginx Reverse Proxy Lab'
ufw --force enable
echo "[OK] UFW active (allowed: 22/tcp, ${NGINX_PORT}/tcp)."

# --- 4. Fail2ban Brute-Force Protection ---------------------------------------
echo "[STEP 4/5] Configuring Fail2ban (systemd backend)..."
install -m 0644 "${CONFIG_DIR}/fail2ban-sshd.local" /etc/fail2ban/jail.d/sshd.local
systemctl enable --now fail2ban
systemctl restart fail2ban
echo "[OK] Fail2ban active for [sshd] jail."

# --- 5. Nginx Reverse Proxy ---------------------------------------------------
echo "[STEP 5/5] Configuring Nginx reverse proxy on port ${NGINX_PORT}..."
rm -f /etc/nginx/sites-enabled/default
install -m 0644 "${CONFIG_DIR}/nginx-reverse-proxy.conf" /etc/nginx/sites-available/app-proxy
ln -sf /etc/nginx/sites-available/app-proxy /etc/nginx/sites-enabled/app-proxy
nginx -t
systemctl enable --now nginx
systemctl restart nginx
echo "[OK] Nginx reverse proxy active on port ${NGINX_PORT} -> 127.0.0.1:3000."

# --- Verification Summary -----------------------------------------------------
echo ""
echo "=============================================================================="
echo " Hardening complete! Run these checks to verify:"
echo "   sudo sshd -T | grep -E '^(permitrootlogin|passwordauthentication|allowusers) '"
echo "   sudo ufw status verbose"
echo "   sudo fail2ban-client status sshd"
echo "   curl -I http://localhost:${NGINX_PORT}"
echo "=============================================================================="
