# 🛡️ Hardened Linux Web Infrastructure Lab

![OS](https://img.shields.io/badge/OS-Linux%20Mint%20(Ubuntu%20Base)-87CF3E?style=flat&logo=linuxmint&logoColor=white)
![Web Server](https://img.shields.io/badge/Web%20Server-Nginx-009639?style=flat&logo=nginx&logoColor=white)
![Security](https://img.shields.io/badge/Security-UFW%20%7C%20Fail2ban%20%7C%20SSH-red?style=flat)
![Status](https://img.shields.io/badge/Status-Completed-brightgreen?style=flat)

A foundational IT Infrastructure & System Administration lab demonstrating how to build, secure (*harden*), and expose a web backend service on a Linux environment using **native Linux Mint** (no heavy VM overhead).

This project focuses on production-ready security practices: least-privilege user management, key-based SSH authentication, host firewall rules, brute-force protection, and Nginx reverse proxy routing with security headers.

---

## 📌 Project Overview

**Objective:** Simulate a secure single-node web server environment capable of handling HTTP traffic while mitigating unauthorized access, port conflicts, and brute-force attacks.

**Key Skills Demonstrated:**
- Linux System Administration (`apt`, `systemctl`, `adduser`/`usermod`, least-privilege permissions)
- Network & Socket Inspection (`ip a`, `ss -tulpn`, port conflict resolution)
- SSH Hardening (`ed25519` key-based auth, drop-in `01-hardening.conf`, disabling root & password login)
- Host-Based Firewall Configuration (`UFW` default-deny incoming policy)
- Intrusion Prevention (`Fail2ban` with `systemd` journal backend)
- Reverse Proxy & Header Hardening (`Nginx` routing `:8088` → `127.0.0.1:3000`)

---

## 🏗️ Architecture

```text
[ Client / Browser ]
         │
         ▼  (HTTP:8088 / SSH:22)
[ UFW Firewall ]        ──► Default Deny Incoming (Allow only 22/tcp, 8088/tcp)
         │
         ▼
[ Fail2ban ]            ──► Monitors systemd journal for sshd & bans brute-force IPs
         │
         ▼
[ Nginx Reverse Proxy ] ──► Port 8088 (server_tokens off + Security Headers)
         │
         ▼  (Internal Loopback Routing)
[ Backend Application ] ──► http://127.0.0.1:3000 (Isolated from external network)
```

---

## 📂 Repository Structure

```text
linux-hardened-web-lab/
├── README.md
├── configs/
│   ├── sshd_config.hardened       # Drop-in /etc/ssh/sshd_config.d/01-hardening.conf
│   ├── fail2ban-sshd.local        # Drop-in /etc/fail2ban/jail.d/sshd.local
│   └── nginx-reverse-proxy.conf   # /etc/nginx/sites-available/app-proxy
├── screenshoots/
│   ├── ufw-config.png                   # UFW active rules verification
│   ├── fail2ban-status-sshd.png         # Fail2ban sshd jail verification
│   ├── reverse-proxy-BadPath.png        # Nginx curl -I HTTP 502 (backend stopped)
│   └── test-reverse-proxy-haapyPath.png # Nginx curl -I HTTP 200 + security headers
└── scripts/
    └── setup-hardening.sh               # Idempotent automation script (with anti-lockout guard)
```

---

## 🛠️ Implementation Steps

### 1. System Preparation & Network Baseline
Update packages, inspect active network interfaces, and audit currently listening ports to prevent service collisions:

```bash
sudo apt update && sudo apt upgrade -y
ip a
sudo ss -tulpn
```

> **Baseline Finding:** `apache2` was already bound to `*:80`. To keep existing local projects intact and avoid conflicts with common `:8080` dev servers, Nginx was assigned to port **`8088`**.

### 2. Least-Privilege User Creation
Create a dedicated administrative user (`labadmin`) instead of operating directly as `root`:

```bash
sudo adduser labadmin
sudo usermod -aG sudo labadmin
id labadmin
```

### 3. SSH Server Setup & Hardening
Install OpenSSH Server, generate a dedicated `ed25519` key pair, copy the public key, and verify key-based login **before** disabling password authentication:

```bash
sudo apt install openssh-server -y
ssh-keygen -t ed25519 -f ~/.ssh/id_ed25519_labadmin -C "labadmin-key"
ssh-copy-id -i ~/.ssh/id_ed25519_labadmin.pub labadmin@127.0.0.1
ssh -i ~/.ssh/id_ed25519_labadmin labadmin@127.0.0.1
```

Apply hardening via a high-priority drop-in file (`/etc/ssh/sshd_config.d/01-hardening.conf`, archived at [configs/sshd_config.hardened](configs/sshd_config.hardened)):

```text
PermitRootLogin no
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication yes
MaxAuthTries 3
AllowUsers labadmin
```

Validate syntax, inspect effective configuration, restart SSH, and run both negative and positive login tests:

```bash
sudo sshd -t
sudo sshd -T | grep -E '^(permitrootlogin|passwordauthentication|kbdinteractiveauthentication|pubkeyauthentication|maxauthtries|allowusers) '
sudo systemctl restart ssh

# Negative test (must fail with Permission denied (publickey))
ssh -o PubkeyAuthentication=no labadmin@127.0.0.1

# Positive test (must succeed)
ssh -i ~/.ssh/id_ed25519_labadmin labadmin@127.0.0.1
```

### 4. Host Firewall Configuration (UFW)
Enforce a strict default-deny policy for incoming traffic, allowing `OpenSSH` **before** enabling the firewall to prevent lockout:

```bash
sudo ufw default deny incoming
sudo ufw default allow outgoing
sudo ufw allow OpenSSH
sudo ufw allow 8088/tcp comment 'Nginx Reverse Proxy Lab'
sudo ufw enable
sudo ufw status verbose
```

### 5. Brute-Force Protection (Fail2ban)
Install Fail2ban along with `python3-systemd` so the `[sshd]` jail reads directly from `systemd-journald`:

```bash
sudo apt install fail2ban python3-systemd -y
```

Create `/etc/fail2ban/jail.d/sshd.local` (archived at [configs/fail2ban-sshd.local](configs/fail2ban-sshd.local)):

```ini
[sshd]
enabled  = true
port     = ssh
backend  = systemd
maxretry = 3
findtime = 10m
bantime  = 1h
```

Enable, restart, and verify the jail:

```bash
sudo systemctl enable --now fail2ban
sudo systemctl restart fail2ban
sudo fail2ban-client status sshd
```

### 6. Nginx Reverse Proxy Setup
Install Nginx, disable the default port-80 site to avoid colliding with `apache2`, and configure a hardened reverse proxy on port `8088` ([configs/nginx-reverse-proxy.conf](configs/nginx-reverse-proxy.conf)):

```bash
sudo apt install nginx -y
sudo rm -f /etc/nginx/sites-enabled/default
```

`/etc/nginx/sites-available/app-proxy`:

```nginx
server {
    listen 8088;
    listen [::]:8088;
    server_name localhost;

    server_tokens off;

    add_header X-Content-Type-Options "nosniff" always;
    add_header X-Frame-Options "SAMEORIGIN" always;
    add_header Referrer-Policy "strict-origin-when-cross-origin" always;

    location / {
        proxy_pass http://127.0.0.1:3000;
        proxy_http_version 1.1;
        proxy_set_header Upgrade $http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host $host;
        proxy_set_header X-Real-IP $remote_addr;
        proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto $scheme;
        proxy_cache_bypass $http_upgrade;
    }
}
```

Enable, test, and start Nginx, then verify both `502 Bad Gateway` (backend stopped) and `200 OK` (dummy backend running on `127.0.0.1:3000`):

```bash
sudo ln -sf /etc/nginx/sites-available/app-proxy /etc/nginx/sites-enabled/app-proxy
sudo nginx -t
sudo systemctl enable --now nginx
sudo systemctl restart nginx

# Start dummy loopback backend in a second terminal:
python3 -m http.server 3000 --bind 127.0.0.1

# Verify proxy headers & status:
curl -I http://localhost:8088
```

---

## 📸 Verification & Evidence

| Service | Verification Command | Evidence |
|---|---|---|
| **UFW Firewall** | `sudo ufw status verbose` | ![UFW Status](screenshoots/ufw-config.png) |
| **Fail2ban** | `sudo fail2ban-client status sshd` | ![Fail2ban Status](screenshoots/fail2ban-status-sshd.png) |
| **Nginx Proxy (502 — Backend Stopped)** | `curl -I http://localhost:8088` | ![Nginx 502 Bad Gateway](screenshoots/reverse-proxy-BadPath.png) |
| **Nginx Proxy (200 — Backend Running)** | `curl -I http://localhost:8088` | ![Nginx 200 OK](screenshoots/test-reverse-proxy-haapyPath.png) |

---

## 🔍 Troubleshooting & Lessons Learned

- **Resolving Port 80 Conflict (`apache2` vs. `nginx`):** Running `sudo ss -tulpn 'sport = :80'` upfront revealed `apache2` already owned port `80`. Rather than disrupting existing local services or clashing with common `:8080` dev servers, removing `/etc/nginx/sites-enabled/default` and binding Nginx to port `8088` kept both services isolated cleanly.
- **OpenSSH Drop-in Precedence (*First-Match Wins*):** Unlike Nginx or `sysctl`, OpenSSH evaluates directives using the first match it reads. Placing rules in `/etc/ssh/sshd_config.d/01-hardening.conf` and verifying effective values via `sudo sshd -T` guarantees no default include overrides our hardening policy, while keeping `/etc/ssh/sshd_config` untouched for clean package upgrades.
- **Fail2ban `backend = systemd` on Modern Ubuntu/Mint:** Newer Ubuntu-based systems log SSH events to `systemd-journald` rather than `/var/log/auth.log`. Installing `python3-systemd` and setting `backend = systemd` in `/etc/fail2ban/jail.d/sshd.local` prevents jail startup failures (`Have not found any log file for sshd jail`).
- **UFW vs. Docker `iptables` Bypass:** During baseline network inspection, active Docker bridges (`docker0`, `br-*`) and containers bound to `0.0.0.0` (e.g., Postgres/Redis) were observed. Because Docker inserts `iptables` rules ahead of UFW, published container ports can bypass UFW unless explicitly bound to localhost (e.g., `-p 127.0.0.1:5432:5432`).
- **Diagnosing Nginx `502 Bad Gateway`:** Intentionally testing `curl -I http://localhost:8088` before starting the backend confirmed `502 Bad Gateway` (Nginx healthy, upstream unreachable), which immediately resolved to `200 OK` once the backend bound to `127.0.0.1:3000`.

---

## 👨‍💻 Author

**Achmad Soewardi**
Software Engineering Student | Aspiring IT Infrastructure & Cloud Engineer
- GitHub: [https://github.com/achmadsoewrdi](https://github.com/achmadsoewrdi)
- LinkedIn: [https://www.linkedin.com/in/achmdsoewrdi/](https://www.linkedin.com/in/achmdsoewrdi/)
