# CentOS Stream 9 — Essential L1 Network & Linux Admin Commands

Quick reference of the core commands used by `Linux-Network-Infrastructure-Monitor` and daily L1/Linux Support operations.

---

## 1. CPU, Memory & Disk

```bash
# Real-time CPU & process usage
top -bn1 | head -n 15

# Memory usage in MiB/GiB
free -h

# Disk space usage per mount (excluding virtual filesystems)
df -h -x tmpfs -x devtmpfs

# Find largest directories under /var
du -sh /var/* 2>/dev/null | sort -hr | head -n 10
```

## 2. Network Interfaces & Routing (`iproute2` / `nmcli`)

```bash
# Brief interface status and IP addresses
ip -br addr

# Interface packet/error counters
ip -s link

# Routing table & default gateway
ip route show

# NetworkManager connection status
nmcli device status
nmcli connection show
```

## 3. Connectivity & DNS Troubleshooting

```bash
# ICMP reachability test (2 packets, 2s timeout)
ping -c 2 -W 2 8.8.8.8

# Trace packet path
traceroute -n 8.8.8.8

# DNS resolution checks
dig +short google.com
nslookup google.com
cat /etc/resolv.conf
```

## 4. Ports & Sockets (`ss` / `nc`)

```bash
# List all listening TCP/UDP sockets with process names
ss -tulnp

# Test TCP port reachability (using netcat or curl)
nc -zv 127.0.0.1 22
```

## 5. Systemd Services & Logs

```bash
# Check status of core services
systemctl status sshd NetworkManager firewalld chronyd

# Check if a service is active
systemctl is-active sshd

# View recent service logs
journalctl -u sshd -n 50 --no-pager
```

## 6. Firewalld Management

```bash
# Check firewalld daemon state
sudo firewall-cmd --state

# View active zones and allowed rules
sudo firewall-cmd --get-active-zones
sudo firewall-cmd --list-all

# Permanently allow HTTP and reload
sudo firewall-cmd --permanent --add-service=http
sudo firewall-cmd --reload
```
