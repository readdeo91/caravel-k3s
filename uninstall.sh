#!/usr/bin/env bash
# Removes k3s from every node of an inventory, workers first. Deletes the cluster and all data in it.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

[[ "${1:-}" == "-i" && -f "${2:-}" ]] || { echo "Usage: ./uninstall.sh -i inventories/<name>.yml" >&2; exit 2; }
INVENTORY="$2"

CLUSTER="$(ansible-inventory -i "$INVENTORY" --list | python3 -c '
import json, sys
inv = json.load(sys.stdin)
print(inv["_meta"]["hostvars"][inv["k3s_control"]["hosts"][0]]["cluster_name"])')"

ansible k3s -i "$INVENTORY" --list-hosts
echo
echo "This deletes the cluster \"$CLUSTER\" and every volume that is stored on these nodes."
read -r -p "Type the cluster name to go on: " answer
[[ "$answer" == "$CLUSTER" ]] || { echo "Stopped, nothing was changed."; exit 1; }

run() {
  ansible "$1" -i "$INVENTORY" -b -m ansible.builtin.shell -a "if [ -x $2 ]; then $2; else echo 'k3s is not installed'; fi" || true
}
# The k3s scripts kill Longhorn's storage engine first and unmount its volumes afterwards, which then hangs
# forever. So stop k3s everywhere and disconnect the volumes while the engine still runs. Other iSCSI
# storage is left alone.
echo "Disconnecting Longhorn volumes"
ansible k3s -i "$INVENTORY" -b -m ansible.builtin.shell -a "
  systemctl stop k3s k3s-agent 2>/dev/null
  command -v iscsiadm >/dev/null || exit 0
  for target in \$(iscsiadm -m session 2>/dev/null | grep -o 'iqn.2019-10.io.longhorn:[^ ]*'); do
    timeout 60 iscsiadm -m node -T \$target --logout
  done
  true" || true

run k3s_workers /usr/local/bin/k3s-agent-uninstall.sh
run k3s_control /usr/local/bin/k3s-uninstall.sh
rm -f ".install-state-$CLUSTER"

echo
echo "k3s is removed. Longhorn's data directory stays on the nodes: /var/lib/longhorn, or the folder"
echo "under custom_storage_root_path. The manifests stay in the GitOps repository: clusters/$CLUSTER/"
