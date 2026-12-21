#!/usr/bin/env bash

# Shared helper functions for Layer 3 deployment
# Executed on private EC2 instances through AWS SSM

set -euo pipefail

export DEBIAN_FRONTEND=noninteractive
export PATH="$PATH:/snap/bin:/usr/local/bin"

# Logging function
log() {
  echo "[$(date -u +%H:%M:%S)] $*"
}

# Wait for EC2 initialization
wait_for_boot() {
  if command -v cloud-init >/dev/null 2>&1; then
    cloud-init status --wait >/dev/null 2>&1 || true
  fi

  while fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1; do
    sleep 2
  done
}

# Install missing Ubuntu packages
apt_install() {
  local missing=()

  for pkg in "$@"; do
    dpkg -s "$pkg" >/dev/null 2>&1 || missing+=("$pkg")
  done

  if [ "${#missing[@]}" -gt 0 ]; then
    log "Installing packages: ${missing[*]}"

    apt-get -o DPkg::Lock::Timeout=300 update -y

    apt-get -o DPkg::Lock::Timeout=300 install -y "${missing[@]}"
  fi
}