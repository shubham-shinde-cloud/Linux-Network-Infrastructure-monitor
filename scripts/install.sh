#!/usr/bin/env bash
# ==============================================================================
# Script      : install.sh
# Description : Lightweight setup helper for CentOS Stream 9
# Author      : Shubham Shinde (shubham-shinde-cloud)
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PROJECT_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"

echo "=== Linux-Network-Infrastructure-Monitor Setup ==="

# 1. Create runtime directories
mkdir -p "${PROJECT_ROOT}/reports" "${PROJECT_ROOT}/logs"
chmod +x "${PROJECT_ROOT}/scripts/net-infra-monitor.sh"
if [[ -f "${PROJECT_ROOT}/tests/test-monitor.sh" ]]; then
    chmod +x "${PROJECT_ROOT}/tests/test-monitor.sh"
fi

# 2. Initialize config/monitor.conf from example if absent
if [[ ! -f "${PROJECT_ROOT}/config/monitor.conf" ]]; then
    cp "${PROJECT_ROOT}/config/monitor.conf.example" "${PROJECT_ROOT}/config/monitor.conf"
    chmod 600 "${PROJECT_ROOT}/config/monitor.conf"
    echo "[OK] Created config/monitor.conf from monitor.conf.example"
else
    echo "[INFO] config/monitor.conf already exists; preserving current settings"
fi

# 3. Verify recommended CentOS Stream 9 tools
echo ""
echo "Checking recommended Linux/Network utilities:"
for tool in ip ss ping dig nc systemctl firewall-cmd df free awk; do
    if command -v "$tool" >/dev/null 2>&1; then
        printf "  [FOUND]   %s\n" "$tool"
    else
        printf "  [MISSING] %s\n" "$tool"
    fi
done

echo ""
echo "Optional cron job (run every 15 minutes as root):"
echo "  */15 * * * * ${PROJECT_ROOT}/scripts/net-infra-monitor.sh --quiet"
echo ""
echo "Setup complete."
