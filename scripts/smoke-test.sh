#!/usr/bin/env bash
# End-to-end smoke test: boot an instance, attach a floating IP, and ping it.
#
# Requires:
#   * ./admin-openrc            (run `make openrc` first)
#   * the `openstack` CLI       (python3-openstackclient locally, or run on the
#                                control node which has it via the snap)
#   * the OpenStack API VIP reachable from where you run this (MetalLB range)
#
# Most defaults are auto-detected; override via env vars, e.g.:
#   NAME=test1 FLAVOR=m1.small ./scripts/smoke-test.sh
set -euo pipefail

cd "$(dirname "$0")/.."

OPENRC="${OPENRC:-./admin-openrc}"
NAME="${NAME:-smoke-test}"
KEY="${KEY:-smoke-key}"
EXTERNAL_NET="${EXTERNAL_NET:-}"
PRIVATE_NET="${PRIVATE_NET:-}"
FLAVOR="${FLAVOR:-}"

command -v openstack >/dev/null 2>&1 || {
  echo "ERROR: 'openstack' CLI not found. Install python3-openstackclient, or run this on" >&2
  echo "       the control node, or use 'make verify' (which uses 'sunbeam launch')." >&2
  exit 1
}
[[ -f "$OPENRC" ]] || { echo "ERROR: $OPENRC not found — run 'make openrc' first." >&2; exit 1; }

# shellcheck disable=SC1090
source "$OPENRC"

# --- Auto-detect resources if not overridden --------------------------------
IMAGE="$(openstack image list -f value -c Name | head -n1)"
[[ -n "$IMAGE" ]] || { echo "ERROR: no image in Glance. Run 'make verify' to seed one (sunbeam launch)." >&2; exit 1; }

if [[ -z "$FLAVOR" ]]; then
  FLAVOR="$(openstack flavor list -f value -c Name 2>/dev/null | grep -i -m1 'small' || true)"
  [[ -n "$FLAVOR" ]] || FLAVOR="$(openstack flavor list -f value -c Name | head -n1)"
fi
if [[ -z "$PRIVATE_NET" ]]; then
  PRIVATE_NET="$(openstack network list --internal -f value -c Name 2>/dev/null | head -n1)"
fi
if [[ -z "$EXTERNAL_NET" ]]; then
  EXTERNAL_NET="$(openstack network list --external -f value -c Name 2>/dev/null | head -n1)"
fi

echo "==> image=$IMAGE  flavor=$FLAVOR  private_net=$PRIVATE_NET  external_net=$EXTERNAL_NET"
[[ -n "$PRIVATE_NET"  ]] || { echo "ERROR: no internal network found." >&2; exit 1; }
[[ -n "$EXTERNAL_NET" ]] || { echo "ERROR: no external network found." >&2; exit 1; }

# --- Keypair ----------------------------------------------------------------
if ! openstack keypair show "$KEY" >/dev/null 2>&1; then
  TMPKEY="$(mktemp -u)"
  ssh-keygen -t ed25519 -N '' -f "$TMPKEY" >/dev/null
  openstack keypair create --public-key "${TMPKEY}.pub" "$KEY" >/dev/null
  echo "==> created keypair '$KEY' (private key at ${TMPKEY})"
fi

# --- Boot the instance ------------------------------------------------------
echo "==> booting instance '$NAME'..."
openstack server create \
  --image "$IMAGE" --flavor "$FLAVOR" --key-name "$KEY" \
  --network "$PRIVATE_NET" --wait "$NAME"

# --- Floating IP ------------------------------------------------------------
FIP="$(openstack floating ip create "$EXTERNAL_NET" -f value -c floating_ip_address)"
openstack server add floating ip "$NAME" "$FIP"
echo "==> '$NAME' floating IP: $FIP"

echo "==> waiting for ICMP reachability..."
for _ in $(seq 1 30); do
  if ping -c1 -W2 "$FIP" >/dev/null 2>&1; then
    echo "PING OK  ->  $FIP"
    echo "==> SUCCESS. Console log:  openstack console log show $NAME"
    exit 0
  fi
  sleep 5
done

echo "WARNING: no ping yet. Check security groups / external routing." >&2
echo "         Inspect with:  openstack console log show $NAME" >&2
exit 1
