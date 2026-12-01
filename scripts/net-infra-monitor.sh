#!/usr/bin/env bash
# ==============================================================================
# Script      : net-infra-monitor.sh
# Description : Lightweight Linux & Network Infrastructure Monitor for CentOS Stream 9
# Author      : Shubham Shinde (shubham-shinde-cloud)
# License     : MIT
# ==============================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
DEFAULT_CONFIG="${PROJECT_ROOT}/config/monitor.conf"
EXAMPLE_CONFIG="${PROJECT_ROOT}/config/monitor.conf.example"

# Default settings (overridden by config file and CLI flags)
CPU_WARN_THRESHOLD=75
CPU_CRIT_THRESHOLD=90
MEM_WARN_THRESHOLD=80
MEM_CRIT_THRESHOLD=92
DISK_WARN_THRESHOLD=85
DISK_CRIT_THRESHOLD=95
NETWORK_INTERFACES="auto"
PING_TARGETS="127.0.0.1 8.8.8.8"
PING_COUNT=2
PING_TIMEOUT=2
DNS_TEST_DOMAINS="google.com cloudflare.com"
PORT_CHECK_TARGETS="127.0.0.1:22"
SERVICES_TO_CHECK="sshd NetworkManager firewalld chronyd crond"
REPORT_DIR="${PROJECT_ROOT}/reports"
LOG_FILE="${PROJECT_ROOT}/logs/net-infra-monitor.log"
HTML_REPORT_NAME="server-health-report.html"

CONFIG_FILE=""
OUTPUT_HTML=""
QUIET=false
SIMULATE=false

# Counters and collected report rows (pipe-delimited: category|check|details|status)
OK_COUNT=0
WARN_COUNT=0
CRIT_COUNT=0
INFO_COUNT=0
CHECK_ROWS=()

# Summary metrics for HTML KPI cards
METRIC_CPU="N/A"
METRIC_MEM="N/A"
METRIC_DISK_MAX="N/A"
METRIC_FW_STATE="Unknown"

# Terminal colors when stdout is a TTY
if [[ -t 1 ]]; then
    C_RED='\033[0;31m'
    C_YELLOW='\033[1;33m'
    C_GREEN='\033[0;32m'
    C_CYAN='\033[0;36m'
    C_BOLD='\033[1m'
    C_NC='\033[0m'
else
    C_RED='' C_YELLOW='' C_GREEN='' C_CYAN='' C_BOLD='' C_NC=''
fi

# ------------------------------------------------------------------------------
# Usage & Logging
# ------------------------------------------------------------------------------
usage() {
    cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Linux & Network Infrastructure Monitor (CentOS Stream 9)

Options:
  -c, --config FILE   Path to configuration file (default: config/monitor.conf)
  -o, --output FILE   Output HTML report path (default: <REPORT_DIR>/<HTML_REPORT_NAME>)
  -s, --simulate      Run with simulated CentOS Stream 9 sample data (for local/CI demo)
  -q, --quiet         Suppress terminal output (still writes HTML report and log)
  -h, --help          Show this help message and exit

Exit Codes:
  0  Healthy   (all checks OK/INFO)
  1  Warning   (one or more WARN thresholds reached)
  2  Critical  (one or more CRIT thresholds or service failures)
  3  Error     (invalid arguments or missing configuration)
EOF
}

log_event() {
    local level="$1"
    local message="$2"
    local log_dir
    log_dir="$(dirname "$LOG_FILE")"
    if mkdir -p "$log_dir" 2>/dev/null && [[ -w "$log_dir" ]]; then
        printf '[%s] [%s] %s\n' "$(date -u '+%Y-%m-%d %H:%M:%S UTC')" "$level" "$message" >> "$LOG_FILE" 2>/dev/null || true
    fi
}

html_escape() {
    local str="$1"
    str="${str//&/&amp;}"
    str="${str//</&lt;}"
    str="${str//>/&gt;}"
    str="${str//\"/&quot;}"
    printf '%s' "$str"
}

record_check() {
    local category="$1"
    local check_name="$2"
    local detail="$3"
    local status="$4"

    # Replace any pipe chars in detail to keep internal delimiter clean
    local safe_detail="${detail//|//}"
    CHECK_ROWS+=("${category}|${check_name}|${safe_detail}|${status}")
    log_event "$status" "${category} - ${check_name}: ${safe_detail}"

    local color="$C_NC"
    case "$status" in
        OK)   ((OK_COUNT++)); color="$C_GREEN" ;;
        WARN) ((WARN_COUNT++)); color="$C_YELLOW" ;;
        CRIT) ((CRIT_COUNT++)); color="$C_RED" ;;
        INFO) ((INFO_COUNT++)); color="$C_CYAN" ;;
    esac

    if [[ "$QUIET" == "false" ]]; then
        printf "  %-14s %-24s %-42s ${color}[%-4s]${C_NC}\n" \
            "[$category]" "$check_name" "$safe_detail" "$status"
    fi
}

evaluate_threshold() {
    local value="$1"
    local warn="$2"
    local crit="$3"
    if [[ "$value" -ge "$crit" ]]; then
        echo "CRIT"
    elif [[ "$value" -ge "$warn" ]]; then
        echo "WARN"
    else
        echo "OK"
    fi
}

# ------------------------------------------------------------------------------
# 1. CPU, RAM, and Disk Monitoring
# ------------------------------------------------------------------------------
check_cpu() {
    local cpu_pct=""
    if [[ "$SIMULATE" == "true" ]]; then
        cpu_pct=28
        METRIC_CPU="${cpu_pct}%"
        record_check "SYSTEM" "CPU Utilization" "${cpu_pct}% (Warn:${CPU_WARN_THRESHOLD}% Crit:${CPU_CRIT_THRESHOLD}%) [SIMULATED]" \
            "$(evaluate_threshold "$cpu_pct" "$CPU_WARN_THRESHOLD" "$CPU_CRIT_THRESHOLD")"
        return
    fi

    if [[ -r /proc/stat ]]; then
        local s1 s2
        s1=$(awk '/^cpu / {print $2,$3,$4,$5,$6,$7,$8}' /proc/stat)
        sleep 0.2
        s2=$(awk '/^cpu / {print $2,$3,$4,$5,$6,$7,$8}' /proc/stat)
        cpu_pct=$(awk -v a="$s1" -v b="$s2" 'BEGIN {
            split(a,x," "); split(b,y," ");
            t1=x[1]+x[2]+x[3]+x[4]+x[5]+x[6]+x[7];
            t2=y[1]+y[2]+y[3]+y[4]+y[5]+y[6]+y[7];
            dt=t2-t1; di=y[4]-x[4];
            if (dt>0) printf "%d", (100*(dt-di)/dt); else print 0
        }')
    elif command -v top >/dev/null 2>&1; then
        cpu_pct=$(top -bn1 2>/dev/null | awk -F'[, ]+' '/Cpu\(s\)/ {for(i=1;i<=NF;i++) if($i ~ /id/) printf "%d", 100-$(i-1); exit}')
    fi

    if [[ "$cpu_pct" =~ ^[0-9]+$ ]]; then
        METRIC_CPU="${cpu_pct}%"
        record_check "SYSTEM" "CPU Utilization" "${cpu_pct}% (Warn:${CPU_WARN_THRESHOLD}% Crit:${CPU_CRIT_THRESHOLD}%)" \
            "$(evaluate_threshold "$cpu_pct" "$CPU_WARN_THRESHOLD" "$CPU_CRIT_THRESHOLD")"
    else
        record_check "SYSTEM" "CPU Utilization" "Unable to read /proc/stat or top" "INFO"
    fi
}

check_memory() {
    local mem_pct=""
    local mem_detail=""
    if [[ "$SIMULATE" == "true" ]]; then
        mem_pct=54
        mem_detail="54% used (4.3Gi / 8.0Gi) [SIMULATED]"
        METRIC_MEM="${mem_pct}%"
        record_check "SYSTEM" "Memory (RAM)" "$mem_detail" \
            "$(evaluate_threshold "$mem_pct" "$MEM_WARN_THRESHOLD" "$MEM_CRIT_THRESHOLD")"
        return
    fi

    if command -v free >/dev/null 2>&1; then
        local free_line
        free_line=$(free -m 2>/dev/null | awk '/^Mem:/ {printf "%d %d %d", $2, $3, ($2>0 ? int($3*100/$2) : 0)}')
        if [[ -n "$free_line" ]]; then
            local total_mb used_mb
            read -r total_mb used_mb mem_pct <<< "$free_line"
            mem_detail="${mem_pct}% used (${used_mb}MiB / ${total_mb}MiB)"
        fi
    elif [[ -r /proc/meminfo ]]; then
        mem_pct=$(awk '/MemTotal/{t=$2} /MemAvailable/{a=$2} END{if(t>0) printf "%d", (t-a)*100/t}' /proc/meminfo)
        mem_detail="${mem_pct}% used"
    fi

    if [[ "$mem_pct" =~ ^[0-9]+$ ]]; then
        METRIC_MEM="${mem_pct}%"
        record_check "SYSTEM" "Memory (RAM)" "$mem_detail" \
            "$(evaluate_threshold "$mem_pct" "$MEM_WARN_THRESHOLD" "$MEM_CRIT_THRESHOLD")"
    else
        record_check "SYSTEM" "Memory (RAM)" "Unable to read free or /proc/meminfo" "INFO"
    fi
}

check_disk() {
    if [[ "$SIMULATE" == "true" ]]; then
        METRIC_DISK_MAX="61%"
        record_check "SYSTEM" "Disk /" "61% used (18G / 30G) [SIMULATED]" \
            "$(evaluate_threshold 61 "$DISK_WARN_THRESHOLD" "$DISK_CRIT_THRESHOLD")"
        record_check "SYSTEM" "Disk /var/log" "42% used (4.2G / 10G) [SIMULATED]" \
            "$(evaluate_threshold 42 "$DISK_WARN_THRESHOLD" "$DISK_CRIT_THRESHOLD")"
        return
    fi

    if ! command -v df >/dev/null 2>&1; then
        record_check "SYSTEM" "Disk Usage" "'df' command unavailable" "INFO"
        return
    fi

    local max_pct=0
    local found=false
    while IFS= read -r line; do
        local pct mount avail size
        size=$(echo "$line" | awk '{print $2}')
        avail=$(echo "$line" | awk '{print $4}')
        pct=$(echo "$line" | awk '{gsub(/%/,"",$5); print $5}')
        mount=$(echo "$line" | awk '{print $6}')
        if [[ "$pct" =~ ^[0-9]+$ ]]; then
            found=true
            [[ "$pct" -gt "$max_pct" ]] && max_pct="$pct"
            record_check "SYSTEM" "Disk ${mount}" "${pct}% used (Size:${size} Avail:${avail})" \
                "$(evaluate_threshold "$pct" "$DISK_WARN_THRESHOLD" "$DISK_CRIT_THRESHOLD")"
        fi
    done < <(df -P -h -x tmpfs -x devtmpfs 2>/dev/null | awk 'NR>1')

    if [[ "$found" == "true" ]]; then
        METRIC_DISK_MAX="${max_pct}%"
    else
        record_check "SYSTEM" "Disk Usage" "No mounted filesystems returned by df" "INFO"
    fi
}

# ------------------------------------------------------------------------------
# 2. IP Address and Network Interface Monitoring
# ------------------------------------------------------------------------------
check_network_interfaces() {
    if [[ "$SIMULATE" == "true" ]]; then
        record_check "NETWORK" "Interface ens192" "UP - 192.168.10.25/24 [SIMULATED]" "OK"
        record_check "NETWORK" "Default Gateway" "via 192.168.10.1 dev ens192 [SIMULATED]" "OK"
        return
    fi

    if command -v ip >/dev/null 2>&1; then
        local iface_output
        iface_output=$(ip -br addr 2>/dev/null | awk '$1 != "lo" {print $0}')
        if [[ -n "$iface_output" ]]; then
            while IFS= read -r line; do
                local ifname state addrs
                ifname=$(echo "$line" | awk '{print $1}')
                state=$(echo "$line" | awk '{print $2}')
                addrs=$(echo "$line" | awk '{$1=""; $2=""; sub(/^  /, ""); print $0}')
                if [[ "$NETWORK_INTERFACES" != "auto" ]] && [[ " $NETWORK_INTERFACES " != *" $ifname "* ]]; then
                    continue
                fi
                if [[ "$state" == "UP" ]]; then
                    record_check "NETWORK" "Interface ${ifname}" "UP - ${addrs:-no IP assigned}" "OK"
                else
                    record_check "NETWORK" "Interface ${ifname}" "State: ${state} (${addrs:-no IP})" "CRIT"
                fi
            done <<< "$iface_output"
        else
            record_check "NETWORK" "Interfaces" "No non-loopback interfaces found" "WARN"
        fi

        local def_gw
        def_gw=$(ip route show default 2>/dev/null | head -n1)
        if [[ -n "$def_gw" ]]; then
            record_check "NETWORK" "Default Route" "$def_gw" "OK"
        else
            record_check "NETWORK" "Default Route" "No default gateway configured" "WARN"
        fi
    else
        record_check "NETWORK" "Interfaces" "'ip' (iproute2) command unavailable" "INFO"
    fi
}

# ------------------------------------------------------------------------------
# 3. Ping and DNS Connectivity Checks
# ------------------------------------------------------------------------------
check_ping_and_dns() {
    if [[ "$SIMULATE" == "true" ]]; then
        record_check "PING" "ICMP 127.0.0.1" "0% loss, avg 0.04ms [SIMULATED]" "OK"
        record_check "PING" "ICMP 8.8.8.8" "0% loss, avg 14.2ms [SIMULATED]" "OK"
        record_check "DNS" "Resolve google.com" "142.250.183.46 [SIMULATED]" "OK"
        record_check "DNS" "Resolve cloudflare.com" "104.16.132.229 [SIMULATED]" "OK"
        return
    fi

    # Ping targets
    if command -v ping >/dev/null 2>&1; then
        for target in $PING_TARGETS; do
            local ping_out
            if ping_out=$(ping -c "$PING_COUNT" -W "$PING_TIMEOUT" "$target" 2>&1); then
                local rtt
                rtt=$(echo "$ping_out" | awk -F'/' '/rtt|round-trip/ {print $5 "ms"}' | head -n1)
                record_check "PING" "ICMP ${target}" "Reachable (${rtt:-OK})" "OK"
            else
                record_check "PING" "ICMP ${target}" "Unreachable / packet loss" "CRIT"
            fi
        done
    else
        record_check "PING" "ICMP Check" "'ping' command unavailable" "INFO"
    fi

    # DNS resolution checks
    for domain in $DNS_TEST_DOMAINS; do
        local resolved=""
        if command -v dig >/dev/null 2>&1; then
            resolved=$(dig +short +time=2 +tries=1 "$domain" 2>/dev/null | head -n1)
        elif command -v nslookup >/dev/null 2>&1; then
            resolved=$(nslookup "$domain" 2>/dev/null | awk '/^Address: / {print $2}' | tail -n1)
        elif command -v getent >/dev/null 2>&1; then
            resolved=$(getent hosts "$domain" 2>/dev/null | awk '{print $1}' | head -n1)
        fi

        if [[ -n "$resolved" ]]; then
            record_check "DNS" "Resolve ${domain}" "Resolved -> ${resolved}" "OK"
        else
            record_check "DNS" "Resolve ${domain}" "DNS resolution failed" "CRIT"
        fi
    done
}

# ------------------------------------------------------------------------------
# 4. Port Connectivity Testing
# ------------------------------------------------------------------------------
check_ports() {
    if [[ "$SIMULATE" == "true" ]]; then
        record_check "PORTS" "Listening Sockets" "TCP 22 (sshd), 80 (nginx), 323 (chronyd) [SIMULATED]" "OK"
        record_check "PORTS" "TCP 127.0.0.1:22" "Port reachable [SIMULATED]" "OK"
        record_check "PORTS" "TCP 127.0.0.1:80" "Port reachable [SIMULATED]" "OK"
        return
    fi

    if command -v ss >/dev/null 2>&1; then
        local listening_ports
        listening_ports=$(ss -tlnH 2>/dev/null | awk '{print $4}' | paste -sd ", " -)
        if [[ -n "$listening_ports" ]]; then
            record_check "PORTS" "Listening TCP" "${listening_ports:0:60}" "OK"
        else
            record_check "PORTS" "Listening TCP" "No listening TCP sockets reported" "INFO"
        fi
    else
        record_check "PORTS" "Listening TCP" "'ss' command unavailable" "INFO"
    fi

    for target in $PORT_CHECK_TARGETS; do
        local host="${target%%:*}"
        local port="${target##*:}"
        if [[ -z "$host" || -z "$port" || "$host" == "$port" ]]; then
            record_check "PORTS" "Target ${target}" "Invalid host:port format" "WARN"
            continue
        fi

        if command -v nc >/dev/null 2>&1; then
            if nc -z -w 2 "$host" "$port" >/dev/null 2>&1; then
                record_check "PORTS" "TCP ${target}" "Port reachable (nc)" "OK"
            else
                record_check "PORTS" "TCP ${target}" "Connection refused or timed out" "CRIT"
            fi
        elif command -v timeout >/dev/null 2>&1; then
            if timeout 2 bash -c "exec 3<>/dev/tcp/${host}/${port}" >/dev/null 2>&1; then
                record_check "PORTS" "TCP ${target}" "Port reachable (/dev/tcp)" "OK"
            else
                record_check "PORTS" "TCP ${target}" "Connection refused or timed out" "CRIT"
            fi
        else
            record_check "PORTS" "TCP ${target}" "Neither nc nor timeout available" "INFO"
        fi
    done
}

# ------------------------------------------------------------------------------
# 5. Linux Service Monitoring
# ------------------------------------------------------------------------------
check_services() {
    if [[ "$SIMULATE" == "true" ]]; then
        for svc in $SERVICES_TO_CHECK; do
            record_check "SERVICE" "$svc" "active (running) [SIMULATED]" "OK"
        done
        return
    fi

    if ! command -v systemctl >/dev/null 2>&1; then
        record_check "SERVICE" "systemd" "'systemctl' unavailable on this host" "INFO"
        return
    fi

    for svc in $SERVICES_TO_CHECK; do
        local state
        state=$(systemctl is-active "$svc" 2>/dev/null || true)
        if [[ "$state" == "active" ]]; then
            record_check "SERVICE" "$svc" "active (running)" "OK"
        elif [[ -z "$state" ]]; then
            record_check "SERVICE" "$svc" "not installed or unknown" "WARN"
        else
            record_check "SERVICE" "$svc" "state: ${state}" "CRIT"
        fi
    done
}

# ------------------------------------------------------------------------------
# 6. Firewalld Status Checking
# ------------------------------------------------------------------------------
check_firewalld() {
    if [[ "$SIMULATE" == "true" ]]; then
        METRIC_FW_STATE="running (public)"
        record_check "FIREWALL" "firewalld State" "running [SIMULATED]" "OK"
        record_check "FIREWALL" "Active Zone" "public | services: ssh cockpit dhcpv6-client [SIMULATED]" "OK"
        return
    fi

    if ! command -v firewall-cmd >/dev/null 2>&1; then
        METRIC_FW_STATE="Unavailable"
        record_check "FIREWALL" "firewalld" "'firewall-cmd' not found on this host" "INFO"
        return
    fi

    local fw_state
    fw_state=$(firewall-cmd --state 2>/dev/null || echo "not running")
    if [[ "$fw_state" == "running" ]]; then
        local zone services ports
        zone=$(firewall-cmd --get-active-zones 2>/dev/null | head -n1 || echo "default")
        services=$(firewall-cmd --list-services 2>/dev/null || echo "none")
        ports=$(firewall-cmd --list-ports 2>/dev/null || echo "none")
        METRIC_FW_STATE="running (${zone})"
        record_check "FIREWALL" "firewalld State" "running (zone: ${zone})" "OK"
        record_check "FIREWALL" "Allowed Rules" "services: ${services} | ports: ${ports:-none}" "OK"
    else
        METRIC_FW_STATE="inactive"
        record_check "FIREWALL" "firewalld State" "NOT running (${fw_state})" "CRIT"
    fi
}

# ------------------------------------------------------------------------------
# 7. Automated HTML Report Generation
# ------------------------------------------------------------------------------
generate_html_report() {
    local output_path="$1"
    local exit_code="$2"
    local hostname_str os_str gen_time overall_label overall_color

    hostname_str="$(hostname 2>/dev/null || echo 'centos9-node')"
    if [[ "$SIMULATE" == "true" ]]; then
        hostname_str="centos9-lab-01.local (Simulated)"
        os_str="CentOS Stream 9 (Simulated Mode)"
    elif [[ -r /etc/os-release ]]; then
        os_str="$(awk -F= '/^PRETTY_NAME=/{gsub(/"/,"",$2); print $2}' /etc/os-release)"
    else
        os_str="$(uname -s 2>/dev/null || echo 'Linux')"
    fi
    gen_time="$(date -u '+%Y-%m-%d %H:%M:%S UTC')"

    if [[ "$exit_code" -eq 2 ]]; then
        overall_label="CRITICAL"
        overall_color="#ef4444"
    elif [[ "$exit_code" -eq 1 ]]; then
        overall_label="WARNING"
        overall_color="#f59e0b"
    else
        overall_label="HEALTHY"
        overall_color="#10b981"
    fi

    mkdir -p "$(dirname "$output_path")" 2>/dev/null || {
        echo "Error: Cannot create report directory $(dirname "$output_path")" >&2
        exit 3
    }

    {
        cat <<EOF
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Linux &amp; Network Infrastructure Health Report</title>
<style>
  :root { --bg: #0f172a; --card: #1e293b; --border: #334155; --text: #e2e8f0; --muted: #94a3b8; }
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body { font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif; background: var(--bg); color: var(--text); padding: 28px; line-height: 1.5; }
  .container { max-width: 1080px; margin: 0 auto; }
  header { display: flex; justify-content: space-between; align-items: center; flex-wrap: wrap; gap: 16px; background: var(--card); border: 1px solid var(--border); border-radius: 12px; padding: 20px 24px; margin-bottom: 20px; }
  h1 { font-size: 1.4rem; color: #38bdf8; }
  .meta { font-size: 0.85rem; color: var(--muted); margin-top: 4px; }
  .overall-badge { padding: 8px 18px; border-radius: 999px; font-weight: 700; font-size: 0.9rem; background: ${overall_color}22; color: ${overall_color}; border: 1px solid ${overall_color}; }
  .grid { display: grid; grid-template-columns: repeat(auto-fit, minmax(200px, 1fr)); gap: 14px; margin-bottom: 22px; }
  .kpi { background: var(--card); border: 1px solid var(--border); border-radius: 10px; padding: 16px; }
  .kpi-label { font-size: 0.78rem; text-transform: uppercase; letter-spacing: 0.05em; color: var(--muted); }
  .kpi-val { font-size: 1.5rem; font-weight: 700; margin-top: 4px; color: #f8fafc; }
  .summary-bar { display: flex; gap: 18px; flex-wrap: wrap; margin-bottom: 18px; font-size: 0.9rem; }
  .table-wrap { background: var(--card); border: 1px solid var(--border); border-radius: 12px; overflow: hidden; }
  table { width: 100%; border-collapse: collapse; font-size: 0.9rem; }
  th, td { padding: 11px 16px; text-align: left; border-bottom: 1px solid var(--border); }
  th { background: #0b1220; color: #94a3b8; font-weight: 600; text-transform: uppercase; font-size: 0.75rem; letter-spacing: 0.05em; }
  tr:last-child td { border-bottom: none; }
  .pill { display: inline-block; padding: 2px 10px; border-radius: 999px; font-size: 0.75rem; font-weight: 700; }
  .pill-OK   { background: #10b98122; color: #34d399; border: 1px solid #10b98155; }
  .pill-WARN { background: #f59e0b22; color: #fbbf24; border: 1px solid #f59e0b55; }
  .pill-CRIT { background: #ef444422; color: #f87171; border: 1px solid #ef444455; }
  .pill-INFO { background: #38bdf822; color: #38bdf8; border: 1px solid #38bdf855; }
  footer { margin-top: 18px; text-align: center; font-size: 0.8rem; color: var(--muted); }
</style>
</head>
<body>
<div class="container">
  <header>
    <div>
      <h1>Linux &amp; Network Infrastructure Health Report</h1>
      <div class="meta">Host: $(html_escape "$hostname_str") &bull; OS: $(html_escape "$os_str") &bull; Generated: $(html_escape "$gen_time")</div>
    </div>
    <div class="overall-badge">STATUS: ${overall_label}</div>
  </header>

  <div class="grid">
    <div class="kpi"><div class="kpi-label">CPU Usage</div><div class="kpi-val">$(html_escape "$METRIC_CPU")</div></div>
    <div class="kpi"><div class="kpi-label">Memory Usage</div><div class="kpi-val">$(html_escape "$METRIC_MEM")</div></div>
    <div class="kpi"><div class="kpi-label">Max Disk Usage</div><div class="kpi-val">$(html_escape "$METRIC_DISK_MAX")</div></div>
    <div class="kpi"><div class="kpi-label">Firewalld</div><div class="kpi-val" style="font-size:1.1rem;padding-top:6px;">$(html_escape "$METRIC_FW_STATE")</div></div>
  </div>

  <div class="summary-bar">
    <span><strong>OK:</strong> ${OK_COUNT}</span>
    <span><strong>Warnings:</strong> ${WARN_COUNT}</span>
    <span><strong>Critical:</strong> ${CRIT_COUNT}</span>
    <span><strong>Info:</strong> ${INFO_COUNT}</span>
    <span><strong>Exit Code:</strong> ${exit_code}</span>
  </div>

  <div class="table-wrap">
    <table>
      <thead>
        <tr><th>Category</th><th>Check</th><th>Details</th><th>Status</th></tr>
      </thead>
      <tbody>
EOF
        local row cat chk det st
        for row in "${CHECK_ROWS[@]}"; do
            IFS='|' read -r cat chk det st <<< "$row"
            printf '        <tr><td>%s</td><td><strong>%s</strong></td><td><code>%s</code></td><td><span class="pill pill-%s">%s</span></td></tr>\n' \
                "$(html_escape "$cat")" "$(html_escape "$chk")" "$(html_escape "$det")" "$(html_escape "$st")" "$(html_escape "$st")"
        done

        cat <<EOF
      </tbody>
    </table>
  </div>

  <footer>Generated by Linux-Network-Infrastructure-Monitor &bull; CentOS Stream 9 Monitoring Toolkit</footer>
</div>
</body>
</html>
EOF
    } > "$output_path"
}

# ------------------------------------------------------------------------------
# CLI Parsing & Main
# ------------------------------------------------------------------------------
parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            -c|--config)
                [[ -z "${2:-}" ]] && { echo "Error: --config requires a file path" >&2; exit 3; }
                CONFIG_FILE="$2"
                shift 2
                ;;
            -o|--output)
                [[ -z "${2:-}" ]] && { echo "Error: --output requires a file path" >&2; exit 3; }
                OUTPUT_HTML="$2"
                shift 2
                ;;
            -s|--simulate)
                SIMULATE=true
                shift
                ;;
            -q|--quiet)
                QUIET=true
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                echo "Error: Unknown option '$1'. Use --help for usage." >&2
                exit 3
                ;;
        esac
    done
}

main() {
    parse_args "$@"

    if [[ -n "$CONFIG_FILE" ]]; then
        if [[ ! -f "$CONFIG_FILE" ]]; then
            echo "Error: Configuration file not found: $CONFIG_FILE" >&2
            exit 3
        fi
        # shellcheck disable=SC1090
        source "$CONFIG_FILE"
    elif [[ -f "$DEFAULT_CONFIG" ]]; then
        # shellcheck disable=SC1090
        source "$DEFAULT_CONFIG"
    elif [[ -f "$EXAMPLE_CONFIG" ]]; then
        # shellcheck disable=SC1090
        source "$EXAMPLE_CONFIG"
    fi

    local html_target="${OUTPUT_HTML:-${REPORT_DIR}/${HTML_REPORT_NAME}}"

    if [[ "$QUIET" == "false" ]]; then
        echo "=========================================================================================="
        echo -e "${C_BOLD}  LINUX & NETWORK INFRASTRUCTURE MONITOR${C_NC}"
        echo "  Host: $(hostname 2>/dev/null || echo 'localhost') | Time: $(date -u '+%Y-%m-%d %H:%M:%S UTC') | Simulate: ${SIMULATE}"
        echo "=========================================================================================="
    fi

    check_cpu
    check_memory
    check_disk
    check_network_interfaces
    check_ping_and_dns
    check_ports
    check_services
    check_firewalld

    local exit_code=0
    if [[ "$CRIT_COUNT" -gt 0 ]]; then
        exit_code=2
    elif [[ "$WARN_COUNT" -gt 0 ]]; then
        exit_code=1
    fi

    generate_html_report "$html_target" "$exit_code"

    if [[ "$QUIET" == "false" ]]; then
        echo "=========================================================================================="
        echo "  SUMMARY -> OK: ${OK_COUNT} | WARN: ${WARN_COUNT} | CRIT: ${CRIT_COUNT} | INFO: ${INFO_COUNT} | Exit: ${exit_code}"
        echo "  HTML Report -> ${html_target}"
        echo "=========================================================================================="
    fi

    exit "$exit_code"
}

main "$@"
