#!/usr/bin/env bash
# Checks the repository without a cluster: shell scripts, playbook syntax and the rendered manifests.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

shellcheck install.sh uninstall.sh scripts/*.sh tests/*.sh
ansible-playbook -i inventories/example.yml site.yml --syntax-check

# The role includes its task files at run time, which the syntax check above does not look into.
mkdir -p tests/output
{
  printf -- '- hosts: k3s\n  tasks:\n'
  for file in "$PWD"/roles/k3s-argocd/tasks/*.yml; do
    [[ "$file" == */main.yml ]] || printf -- '    - ansible.builtin.import_tasks: "%s"\n' "$file"
  done
} > tests/output/tasks.yml
ansible-playbook -i inventories/example.yml tests/output/tasks.yml --syntax-check

render() {
  local profile="$1"; shift
  ansible-playbook -i inventories/example.yml tests/render.yml -e "profile=$profile" "$@" \
    > "tests/output/$profile.log" 2>&1 || { tail -n 40 "tests/output/$profile.log"; return 1; }
  python3 tests/check_rendered.py "tests/output/$profile.json"
}

pids=()
render example & pids+=($!)
render minimal -e @tests/profiles/minimal.yml & pids+=($!)
render full -e @tests/profiles/full.yml & pids+=($!)

failed=0
for pid in "${pids[@]}"; do wait "$pid" || failed=1; done
exit "$failed"
