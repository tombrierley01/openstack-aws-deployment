#!/usr/bin/env bash
# Copy the admin credentials (admin-openrc) from the control node to ./admin-openrc.
# The remote path is read from group_vars (openrc_remote_path), so it works
# regardless of your deploy_user. Run from the repo root or via `make openrc`.
set -euo pipefail

cd "$(dirname "$0")/.."

ansible control_primary -m ansible.builtin.fetch \
  -a 'src={{ openrc_remote_path }} dest=./admin-openrc flat=true'

echo "==> ./admin-openrc written. Use it with:  source ./admin-openrc"
