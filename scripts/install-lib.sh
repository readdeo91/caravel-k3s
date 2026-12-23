# shellcheck shell=bash
# Helper functions for install.sh. Sourced, not run. Expects INVENTORY, STATEFILE and VAULT_ARGS.

die() { echo "error: $*" >&2; exit 1; }

# ansible-playbook exits 0 when it cannot parse the inventory or when a play matches no host, so a typo
# would look like a finished install. Check that the inventory resolves to control nodes first.
preflight_inventory() {
  local err json
  err="$(mktemp)"
  json="$(ansible-inventory -i "$INVENTORY" --list 2>"$err")" || true
  if grep -q 'Unable to parse' "$err"; then
    sed 's/^/  /' "$err" >&2
    rm -f "$err"
    die "$INVENTORY could not be parsed."
  fi
  rm -f "$err"

  printf '%s' "$json" | python3 -c '
import json, sys
inv = json.load(sys.stdin)
control = (inv.get("k3s_control") or {}).get("hosts") or []
workers = (inv.get("k3s_workers") or {}).get("hosts") or []
if "k3s" not in inv or not control:
    sys.exit("error: the inventory needs a k3s group and at least one host in k3s_control.")
print("==> %d control node(s): %s; %d worker(s)" % (len(control), ", ".join(control), len(workers)))
'
}

# inventory_var <name> [default]: the value a variable has on the first control node.
inventory_var() {
  ansible-inventory -i "$INVENTORY" --list 2>/dev/null | python3 -c '
import json, sys
inv = json.load(sys.stdin)
host = inv["k3s_control"]["hosts"][0]
value = inv["_meta"]["hostvars"].get(host, {}).get(sys.argv[1], sys.argv[2])
print(str(value).lower() if isinstance(value, bool) else value)
' "$1" "${2:-}"
}

# Run a command on the first control node and print only its output. Never fails.
on_control() {
  ansible 'k3s_control[0]' -i "$INVENTORY" -b -m ansible.builtin.shell -a "$*" </dev/null 2>/dev/null \
    | grep -vE '\|[[:space:]]+(CHANGED|SUCCESS|FAILED|UNREACHABLE)[[:space:]]+\|' || true
}

playbook() {
  ansible-playbook -i "$INVENTORY" site.yml "${VAULT_ARGS[@]}" "$@"
}

# ---- stages ----------------------------------------------------------------------------------------
# A stage is written to the state file only after it succeeded, so the next run resumes at the one that
# failed.

stage_should_run() {
  if [[ -f "$STATEFILE" ]] && grep -qxF "$1" "$STATEFILE"; then
    echo "==> [$1] already done, skipping. Use --reset to start over."
    return 1
  fi
  return 0
}

stage_complete() {
  echo "$1" >> "$STATEFILE"
  echo "==> [$1] done."
}

stage_banner() {
  printf '\n================================================================================\n'
  printf '  %s\n' "$1"
  printf '================================================================================\n\n'
}

SKIP_NEXT_PAUSE=false

# Wait for ENTER between stages, unless --yes was given.
pause() {
  [[ "$ASSUME_YES" == true ]] && return 0
  if [[ "$SKIP_NEXT_PAUSE" == true ]]; then SKIP_NEXT_PAUSE=false; return 0; fi
  read -r -p "==> $1 Press ENTER to continue, Ctrl-C to stop. " _ </dev/tty || true
}

WAIT_SKIPPED=false

# Sleep for $1 seconds. Returns 1 when a key was pressed.
sleep_or_key() {
  local rc=0 _key
  read -r -s -n 1 -t "$1" _key 2>/dev/null </dev/tty || rc=$?
  [[ "$WAIT_SKIPPED" == true || "$rc" -eq 0 ]] && return 1
  [[ "$rc" -gt 128 ]] || sleep "$1"        # not a timeout: there is no terminal
  return 0
}

# Print the state of the ArgoCD applications until all are Synced and Healthy. Any key, Ctrl-C or the
# timeout ends the wait; the install then goes on, because ArgoCD keeps working in the background.
# Arguments: applications not to wait for, because a later stage creates what they need to start.
wait_for_argocd() {
  [[ "$ARGOCD_WAIT" == true ]] || return 0
  local deadline table pending="" later=" $* "
  deadline=$(( $(date +%s) + ARGOCD_WAIT_TIMEOUT ))
  WAIT_SKIPPED=false
  trap 'WAIT_SKIPPED=true' INT
  printf '\n==> Waiting for ArgoCD, at most %ss. Press any key to go on without waiting.\n' "$ARGOCD_WAIT_TIMEOUT"
  while [[ "$WAIT_SKIPPED" == false ]]; do
    table="$(on_control "kubectl -n argocd get applications -o custom-columns=NAME:.metadata.name,SYNC:.status.sync.status,HEALTH:.status.health.status --no-headers 2>/dev/null | sort")"
    printf '\n--- %s\n' "$(date +%H:%M:%S)"
    if [[ -z "$table" ]]; then
      echo "  no applications yet"
    else
      awk '{print "  " $0}' <<< "$table"
      pending="$(awk -v later="$later" '($2 != "Synced" || $3 != "Healthy") && !index(later, " " $1 " ") {printf "%s ", $1}' <<< "$table")"
      if [[ -z "$pending" ]]; then
        trap - INT
        echo "==> All applications are Synced and Healthy.${1:+ A later stage completes: $*}"
        return 0
      fi
    fi
    if (( $(date +%s) >= deadline )); then
      trap - INT
      echo "==> Still not ready after ${ARGOCD_WAIT_TIMEOUT}s: ${pending:-unknown}. Going on." >&2
      return 0
    fi
    sleep_or_key "$ARGOCD_POLL_INTERVAL" || break
  done
  trap - INT
  SKIP_NEXT_PAUSE=true
  echo "==> Going on without waiting. Not ready yet: ${pending:-unknown}"
}
