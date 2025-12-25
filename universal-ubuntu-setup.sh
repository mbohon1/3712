#!/usr/bin/env bash
set -euo pipefail

# =========================
# Universal Ubuntu Setup
# - Non-interactive apt upgrade (no dialogs)
# - Install zip/unzip/curl/wget
# - Auto swap (based on RAM, max 4G)
# - Force SSH Port to 3712
# =========================

PORT="${PORT:-3712}"
TZ="${TZ:-Asia/Ho_Chi_Minh}"
SWAP_MAX_MB="${SWAP_MAX_MB:-4096}"     # cap swap at 4GB
SWAPFILE="${SWAPFILE:-/swapfile}"

log(){ echo -e "[setup] $*"; }

require_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    log "Please run as root (or use sudo)."
    exit 1
  fi
}

set_noninteractive() {
  export DEBIAN_FRONTEND=noninteractive
  export NEEDRESTART_MODE=a
  export NEEDRESTART_SUSPEND=1
}

apt_update_upgrade() {
  log "apt update/upgrade (non-interactive)..."
  apt update -y
  apt -y -o Dpkg::Options::="--force-confdef" \
         -o Dpkg::Options::="--force-confold" upgrade
}

install_base_tools() {
  log "Installing base tools: curl wget zip unzip..."
  apt install -y curl wget zip unzip
}

set_timezone() {
  log "Setting timezone: ${TZ} (ignore errors if unavailable)..."
  timedatectl set-timezone "${TZ}" 2>/dev/null || true
}

calc_swap_mb() {
  local ram_mb swap_mb
  ram_mb="$(free -m | awk '/^Mem:/{print $2}')"

  # Rule:
  # <=1GB RAM  -> 2GB swap
  # <=2GB RAM  -> 4GB swap
  # >2GB RAM   -> 4GB swap (cap)
  if [[ "${ram_mb}" -le 1024 ]]; then
    swap_mb=2048
  else
    swap_mb=4096
  fi

  # cap
  if [[ "${swap_mb}" -gt "${SWAP_MAX_MB}" ]]; then
    swap_mb="${SWAP_MAX_MB}"
  fi

  echo "${swap_mb}"
}

ensure_swap() {
  if swapon --show | grep -qE '^\S+'; then
    log "Swap already enabled. Skipping."
    return 0
  fi

  local swap_mb
  swap_mb="$(calc_swap_mb)"
  log "Creating swap: ${swap_mb}MB at ${SWAPFILE} ..."

  # create swapfile
  (fallocate -l "${swap_mb}M" "${SWAPFILE}" 2>/dev/null) || dd if=/dev/zero of="${SWAPFILE}" bs=1M count="${swap_mb}" status=none
  chmod 600 "${SWAPFILE}"
  mkswap "${SWAPFILE}" >/dev/null
  swapon "${SWAPFILE}"

  # persist
  if ! grep -qE "^${SWAPFILE}[[:space:]]" /etc/fstab; then
    echo "${SWAPFILE} none swap sw 0 0" >> /etc/fstab
  fi

  # swappiness
  sysctl -w vm.swappiness=10 >/dev/null || true
  if ! grep -qE '^vm\.swappiness=' /etc/sysctl.conf; then
    echo "vm.swappiness=10" >> /etc/sysctl.conf
  fi

  log "Swap created and enabled."
}

force_ssh_port() {
  log "Forcing SSH Port = ${PORT} ..."
  local cfg="/etc/ssh/sshd_config"

  if [[ ! -f "${cfg}" ]]; then
    log "ERROR: ${cfg} not found."
    exit 1
  fi

  # Replace existing Port line (commented or not), otherwise append
  if grep -qE "^[#[:space:]]*Port[[:space:]]+" "${cfg}"; then
    sed -i -E "s/^[#[:space:]]*Port[[:space:]]+.*/Port ${PORT}/" "${cfg}"
  else
    echo "Port ${PORT}" >> "${cfg}"
  fi

  # Restart service name differs across distros
  systemctl restart ssh 2>/dev/null || systemctl restart sshd 2>/dev/null || true
}

print_summary() {
  echo "==================== SUMMARY ===================="
  echo "SSH Port lines:"
  grep -nE "^[#[:space:]]*Port[[:space:]]+" /etc/ssh/sshd_config | head -n 5 || true
  echo
  echo "Swap:"
  swapon --show || true
  echo "================================================="
  echo "IMPORTANT: Before you logout, test new SSH:"
  echo "  ssh -p ${PORT} root@YOUR_SERVER_IP"
}

main() {
  require_root
  set_noninteractive
  apt_update_upgrade
  install_base_tools
  set_timezone
  ensure_swap
  force_ssh_port
  print_summary
  log "Done."
}

main "$@"
