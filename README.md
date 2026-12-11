# Linux-Network-Infrastructure-Monitor

[![Bash](https://img.shields.io/badge/Shell-Bash%205%2B-4EAA25?logo=gnubash&logoColor=white)](https://www.gnu.org/software/bash/)
[![Target OS](https://img.shields.io/badge/Target%20OS-CentOS%20Stream%209-932279?logo=centos&logoColor=white)](https://www.centos.org/centos-stream/)
[![CI](https://github.com/shubham-shinde-cloud/Linux-Network-Infrastructure-monitor/actions/workflows/ci.yml/badge.svg)](https://github.com/shubham-shinde-cloud/Linux-Network-Infrastructure-monitor/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)

A lightweight, practical, and secure Bash monitoring script for **CentOS Stream 9** servers. Built for **Network Engineer (L1)**, **Linux System Administrator**, and **Cloud Support** workflows to inspect system health, network interfaces, connectivity, ports, services, and `firewalld` posture in a single command—and output an automated HTML health report.

---

## 📋 Overview & Problem Statement

During L1 incident triage or routine Linux server checks, administrators often run half a dozen separate commands (`top`, `free`, `df`, `ip addr`, `ping`, `dig`, `ss`, `systemctl`, `firewall-cmd`) to verify host and network health.

`Linux-Network-Infrastructure-Monitor` consolidates those checks into one repeatable, configurable script that:
- Evaluates configurable **Warning** and **Critical** thresholds with standard exit codes (`0` = Healthy, `1` = Warning, `2` = Critical, `3` = Error)
- Produces a clean terminal summary and a self-contained **HTML health report**
- Requires **zero external dependencies** beyond standard CentOS Stream 9 utilities

---

## 🏗️ Architecture

```mermaid
flowchart TD
    CLI["CLI Flags & Config<br/>(--config, --output, --simulate, --quiet)"] --> Engine["net-infra-monitor.sh"]
    Engine --> Sys["1. System Resources<br/>/proc/stat, free, df"]
    Engine --> Net["2. Network Interfaces<br/>ip -br addr, ip route"]
    Engine --> Conn["3. Ping & DNS<br/>ping, dig / nslookup / getent"]
    Engine --> Port["4. Port & Socket Checks<br/>ss -tlnH, nc / /dev/tcp"]
    Engine --> Svc["5. Systemd Services<br/>systemctl is-active"]
    Engine --> Fw["6. Firewalld Posture<br/>firewall-cmd --state & rules"]

    Sys & Net & Conn & Port & Svc & Fw --> Eval["Threshold & Exit Code Evaluator<br/>0=OK | 1=WARN | 2=CRIT"]
    Eval --> Term["Color-Coded Terminal Output"]
    Eval --> Log["Event Log<br/>logs/net-infra-monitor.log"]
    Eval --> HTML["HTML Dashboard Report<br/>reports/server-health-report.html"]
```

---

## ✨ Key Features

1. **CPU, RAM & Disk Monitoring** — Reads `/proc/stat` (with `top` fallback), `free -m` (with `/proc/meminfo` fallback), and `df -P -h` per mount point against configurable warning/critical thresholds.
2. **IP Address & Interface Monitoring** — Checks non-loopback interface states (`UP`/`DOWN`), assigned IPv4/IPv6 addresses via `ip -br addr`, and default gateway presence via `ip route show default`.
3. **Ping & DNS Connectivity Checks** — Verifies ICMP reachability and average RTT to configured targets, plus DNS resolution via `dig`, `nslookup`, or `getent`.
4. **Port Connectivity Testing** — Enumerates listening TCP sockets (`ss -tlnH`) and verifies remote/local TCP port reachability (`nc` or Bash `/dev/tcp`).
5. **Linux Service Monitoring** — Checks `systemctl is-active` for `sshd`, `NetworkManager`, `firewalld`, `chronyd`, and `crond` (configurable).
6. **Firewalld Status Checking** — Verifies `firewall-cmd --state`, active zone, and allowed services/ports.
7. **Automated HTML Health Report** — Generates a responsive, HTML-escaped dark dashboard summarizing KPIs and every check status (`OK`, `WARN`, `CRIT`, `INFO`).

---

## 🛠️ Essential CentOS Stream 9 Commands Used

| Area | Command | Purpose |
|---|---|---|
| CPU / RAM / Disk | `free -h` / `df -h -x tmpfs -x devtmpfs` | Check memory pressure and filesystem usage |
| Interfaces & Routes | `ip -br addr` / `ip route show default` | Verify NIC link state, IPs, and default gateway |
| Reachability & DNS | `ping -c 2 -W 2 8.8.8.8` / `dig +short google.com` | Test ICMP connectivity and DNS resolution |
| Ports & Sockets | `ss -tlnH` / `nc -zv 127.0.0.1 22` | Inspect listening TCP ports and test connectivity |
| Services | `systemctl is-active sshd NetworkManager firewalld` | Confirm critical daemons are running |
| Firewall | `sudo firewall-cmd --state` / `--list-all` | Verify `firewalld` enforcement and active rules |

See [docs/CENTOS9-COMMANDS.md](docs/CENTOS9-COMMANDS.md) for the full L1 troubleshooting reference.

---

## 🚀 Installation & Usage

### 1. Setup

```bash
git clone https://github.com/shubham-shinde-cloud/Linux-Network-Infrastructure-monitor.git
cd Linux-Network-Infrastructure-monitor
bash scripts/install.sh
```

`install.sh` creates `reports/` and `logs/`, copies `config/monitor.conf.example` to `config/monitor.conf` (`chmod 600`), and checks which CentOS Stream 9 tools are installed.

### 2. Run on CentOS Stream 9

```bash
# Run with default config/monitor.conf
sudo bash scripts/net-infra-monitor.sh

# Specify custom config and HTML output path
sudo bash scripts/net-infra-monitor.sh -c config/monitor.conf -o /tmp/health.html

# Quiet mode (suitable for cron)
sudo bash scripts/net-infra-monitor.sh --quiet
```

### 3. Run in Simulation Mode (Demo / Non-CentOS Testing)

```bash
bash scripts/net-infra-monitor.sh --simulate --output reports/server-health-report.html
```

### CLI Options & Exit Codes

| Flag | Description |
|---|---|
| `-c, --config FILE` | Load custom configuration file |
| `-o, --output FILE` | Write HTML report to specified path |
| `-s, --simulate` | Run with simulated CentOS Stream 9 metrics |
| `-q, --quiet` | Suppress stdout (logs & HTML report still written) |
| `-h, --help` | Print usage and exit |

Exit Codes: `0` = Healthy, `1` = Warning, `2` = Critical, `3` = Config/CLI Error.

---

## 📸 Screenshots & Execution Evidence

All screenshots below were captured from actual local execution (see [screenshots/README.md](screenshots/README.md) for exact environment details).

### Terminal Health Check (`--simulate`)
![Terminal Health Check](screenshots/terminal-health-check.png)

### Automated HTML Health Report
![HTML Health Report Preview](screenshots/html-report-preview.png)

### Automated Test Suite Execution
![Terminal Test Suite](screenshots/terminal-test-suite.png)

---

## 🧪 Testing

Run the automated test suite:

```bash
bash tests/test-monitor.sh
```

**Verified locally (`18/18` tests passing):**
- `bash -n` syntax validation on all scripts
- CLI flag validation (`--help`, invalid option exit `3`, missing config exit `3`)
- Simulated execution (`--simulate`) and HTML report structure verification
- Mocked CentOS Stream 9 `PATH` environments testing real parsing of `ip`, `ss`, `systemctl`, `firewall-cmd`, `free`, `df`, `ping`, `dig`, and `nc` for both **Healthy (`0`)** and **Critical (`2`)** states

GitHub Actions CI ([`.github/workflows/ci.yml`](.github/workflows/ci.yml)) runs **ShellCheck**, the **test suite**, and a **secret scan** on pushes and pull requests.

---

## 🔐 Security & Limitations

- **No hardcoded secrets:** `config/monitor.conf` is excluded via `.gitignore` and created with `chmod 600` by `install.sh`.
- **HTML escaping:** Dynamic command output is escaped (`&`, `<`, `>`, `"`) before writing into the HTML report.
- **Scope:** Designed for single-host CentOS Stream 9 / RHEL-compatible Linux systems. Local verification was performed via Git Bash (`5.3.15`) using `--simulate` and mocked CentOS CLI utilities; live VM execution on CentOS Stream 9 is recommended before production cron scheduling.

---

## 📄 License

Licensed under the [MIT License](LICENSE) — Copyright (c) 2026 Shubham Shinde.
