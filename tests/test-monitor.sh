#!/usr/bin/env bash
# ==============================================================================
# Test Suite  : test-monitor.sh
# Description : Automated tests for Linux-Network-Infrastructure-Monitor
# Author      : Shubham Shinde (shubham-shinde-cloud)
# ==============================================================================

set -uo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
MONITOR_SCRIPT="${PROJECT_ROOT}/scripts/net-infra-monitor.sh"
INSTALL_SCRIPT="${PROJECT_ROOT}/scripts/install.sh"
EXAMPLE_CONF="${PROJECT_ROOT}/config/monitor.conf.example"

PASS_COUNT=0
FAIL_COUNT=0
TOTAL_COUNT=0

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

assert_eq() {
    local expected="$1"
    local actual="$2"
    local name="$3"
    TOTAL_COUNT=$((TOTAL_COUNT + 1))
    if [[ "$expected" == "$actual" ]]; then
        printf "  [PASS] %s\n" "$name"
        PASS_COUNT=$((PASS_COUNT + 1))
    else
        printf "  [FAIL] %s (expected '%s', got '%s')\n" "$name" "$expected" "$actual"
        FAIL_COUNT=$((FAIL_COUNT + 1))
    fi
}

assert_contains() {
    local haystack="$1"
    local needle="$2"
    local name="$3"
    TOTAL_COUNT=$((TOTAL_COUNT + 1))
    if printf '%s' "$haystack" | grep -qF "$needle"; then
        printf "  [PASS] %s\n" "$name"
        PASS_COUNT=$((PASS_COUNT + 1))
    else
        printf "  [FAIL] %s (missing '%s')\n" "$name" "$needle"
        FAIL_COUNT=$((FAIL_COUNT + 1))
    fi
}

create_mock_env() {
    local mode="$1" # healthy | critical
    local mock_bin="${TMP_DIR}/mock_bin_${mode}"
    mkdir -p "$mock_bin"

    cat > "${mock_bin}/free" <<'EOF'
#!/usr/bin/env bash
echo "               total        used        free      shared  buff/cache   available"
echo "Mem:            8000        3200        2400         100        2400        4800"
EOF

    if [[ "$mode" == "healthy" ]]; then
        cat > "${mock_bin}/df" <<'EOF'
#!/usr/bin/env bash
echo "Filesystem      Size  Used Avail Use% Mounted on"
echo "/dev/sda1        30G   12G   18G  40% /"
EOF
        cat > "${mock_bin}/systemctl" <<'EOF'
#!/usr/bin/env bash
echo "active"
EOF
        cat > "${mock_bin}/firewall-cmd" <<'EOF'
#!/usr/bin/env bash
case "$1" in
  --state) echo "running" ;;
  --get-active-zones) echo "public" ;;
  --list-services) echo "ssh cockpit" ;;
  --list-ports) echo "80/tcp" ;;
esac
EOF
        cat > "${mock_bin}/ping" <<'EOF'
#!/usr/bin/env bash
echo "2 packets transmitted, 2 received, 0% packet loss"
echo "rtt min/avg/max/mdev = 0.030/0.045/0.060/0.015 ms"
EOF
        cat > "${mock_bin}/nc" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
    else
        cat > "${mock_bin}/df" <<'EOF'
#!/usr/bin/env bash
echo "Filesystem      Size  Used Avail Use% Mounted on"
echo "/dev/sda1        30G   29G    1G  96% /"
EOF
        cat > "${mock_bin}/systemctl" <<'EOF'
#!/usr/bin/env bash
if [[ "$2" == "sshd" ]]; then echo "inactive"; else echo "active"; fi
EOF
        cat > "${mock_bin}/firewall-cmd" <<'EOF'
#!/usr/bin/env bash
echo "not running"
exit 252
EOF
        cat > "${mock_bin}/ping" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
        cat > "${mock_bin}/nc" <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
    fi

    cat > "${mock_bin}/ip" <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == "-br" ]]; then
  echo "lo               UNKNOWN        127.0.0.1/8 ::1/128"
  echo "ens192           UP             192.168.10.25/24"
elif [[ "$1" == "route" ]]; then
  echo "default via 192.168.10.1 dev ens192 proto static metric 100"
fi
EOF

    cat > "${mock_bin}/ss" <<'EOF'
#!/usr/bin/env bash
echo "LISTEN 0 128 0.0.0.0:22 0.0.0.0:*"
EOF

    cat > "${mock_bin}/dig" <<'EOF'
#!/usr/bin/env bash
echo "142.250.183.46"
EOF

    chmod +x "${mock_bin}"/*
    echo "$mock_bin"
}

echo "============================================================"
echo "  Linux-Network-Infrastructure-Monitor :: Test Suite"
echo "============================================================"

# 1. Syntax checks
bash -n "$MONITOR_SCRIPT"
assert_eq "0" "$?" "Syntax check: net-infra-monitor.sh"

bash -n "$INSTALL_SCRIPT"
assert_eq "0" "$?" "Syntax check: install.sh"

bash -n "${SCRIPT_DIR}/test-monitor.sh"
assert_eq "0" "$?" "Syntax check: test-monitor.sh"

# 2. CLI flags
help_out="$(bash "$MONITOR_SCRIPT" --help 2>&1)"
assert_eq "0" "$?" "CLI --help exits 0"
assert_contains "$help_out" "Usage:" "CLI --help prints usage"

bash "$MONITOR_SCRIPT" --unknown-flag >/dev/null 2>&1
assert_eq "3" "$?" "CLI unknown flag exits 3"

bash "$MONITOR_SCRIPT" --config "${TMP_DIR}/missing.conf" >/dev/null 2>&1
assert_eq "3" "$?" "CLI missing config exits 3"

# 3. Simulated mode + HTML verification
SIM_HTML="${TMP_DIR}/sim-report.html"
bash "$MONITOR_SCRIPT" --simulate --quiet --output "$SIM_HTML"
assert_eq "0" "$?" "Simulated run exits 0"

sim_content="$(cat "$SIM_HTML")"
assert_contains "$sim_content" "STATUS: HEALTHY" "Simulated HTML shows HEALTHY"
assert_contains "$sim_content" "Interface ens192" "Simulated HTML contains network interface"
assert_contains "$sim_content" "firewalld State" "Simulated HTML contains firewalld check"
assert_contains "$sim_content" "Resolve google.com" "Simulated HTML contains DNS check"

# 4. Mocked CentOS Stream 9 environment - Healthy
MOCK_HEALTHY="$(create_mock_env healthy)"
HEALTHY_HTML="${TMP_DIR}/healthy.html"
PATH="${MOCK_HEALTHY}:/usr/bin:/bin" bash "$MONITOR_SCRIPT" --config "$EXAMPLE_CONF" --quiet --output "$HEALTHY_HTML"
assert_eq "0" "$?" "Mocked CentOS healthy environment exits 0"
healthy_content="$(cat "$HEALTHY_HTML")"
assert_contains "$healthy_content" "192.168.10.25/24" "Mocked healthy parses IP address"
assert_contains "$healthy_content" "running (zone: public)" "Mocked healthy parses firewalld zone"

# 5. Mocked CentOS Stream 9 environment - Critical failure detection
MOCK_CRIT="$(create_mock_env critical)"
CRIT_HTML="${TMP_DIR}/critical.html"
PATH="${MOCK_CRIT}:/usr/bin:/bin" bash "$MONITOR_SCRIPT" --config "$EXAMPLE_CONF" --quiet --output "$CRIT_HTML"
assert_eq "2" "$?" "Mocked CentOS critical environment exits 2"
crit_content="$(cat "$CRIT_HTML")"
assert_contains "$crit_content" "STATUS: CRITICAL" "Mocked critical HTML shows CRITICAL"
assert_contains "$crit_content" "pill-CRIT" "Mocked critical HTML renders CRIT badge"

echo "============================================================"
echo "  RESULTS: ${PASS_COUNT}/${TOTAL_COUNT} tests passed (${FAIL_COUNT} failed)"
echo "============================================================"

[[ "$FAIL_COUNT" -eq 0 ]] && exit 0 || exit 1
