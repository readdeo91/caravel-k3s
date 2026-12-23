#!/usr/bin/env bash
# Installs a cluster in stages, or continues an install that stopped. See --help.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

usage() {
  cat <<'USAGE'
Usage: ./install.sh -i inventories/<name>.yml [options] [-- ansible-playbook options]

  -i, --inventory FILE   inventory of the cluster (required)
  -y, --yes              do not stop for confirmation between the stages
      --no-monitoring    leave out Prometheus, Grafana and Alertmanager
      --no-wait          do not wait for ArgoCD between the stages
      --reset            forget which stages were done and run all of them again
  -h, --help             show this text

Options after "--" are passed to the first stage's ansible-playbook, for example: -- --diff

Environment:
  VAULT_PASSWORD_FILE    default .vault_pass; Ansible asks for the password when the file is missing
  ARGOCD_WAIT_TIMEOUT    seconds to wait for ArgoCD per stage, default 900
USAGE
}

INVENTORY=""
ASSUME_YES=false
MONITORING=true
ARGOCD_WAIT=true
RESET=false
ARGOCD_WAIT_TIMEOUT="${ARGOCD_WAIT_TIMEOUT:-900}"
ARGOCD_POLL_INTERVAL="${ARGOCD_POLL_INTERVAL:-15}"
VAULT_PASSWORD_FILE="${VAULT_PASSWORD_FILE:-.vault_pass}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    -i|--inventory) INVENTORY="${2:-}"; shift $(( $# > 1 ? 2 : 1 )) ;;
    -y|--yes) ASSUME_YES=true; shift ;;
    --no-monitoring) MONITORING=false; shift ;;
    --no-wait) ARGOCD_WAIT=false; shift ;;
    --reset) RESET=true; shift ;;
    -h|--help) usage; exit 0 ;;
    --) shift; break ;;
    *) echo "error: unknown option $1" >&2; usage >&2; exit 2 ;;
  esac
done

# shellcheck source=scripts/install-lib.sh
source scripts/install-lib.sh

[[ -n "$INVENTORY" ]] || { usage >&2; exit 2; }
[[ -f "$INVENTORY" ]] || die "$INVENTORY does not exist. Start with: cp inventories/example.yml $INVENTORY"
command -v ansible-playbook >/dev/null || die "ansible-playbook is not installed."
preflight_inventory

CLUSTER="$(inventory_var cluster_name)"
[[ -n "$CLUSTER" ]] || die "cluster_name is not set in $INVENTORY."
DOMAIN="$(inventory_var k3s_cluster_ingress_name)"
[[ -n "$DOMAIN" ]] || die "k3s_cluster_ingress_name is not set in $INVENTORY."

SECRETS_FILE="secrets/$CLUSTER.yml"
[[ -f "$SECRETS_FILE" ]] || die "$SECRETS_FILE does not exist. Create it with: ./scripts/generate-secrets.sh $CLUSTER"
# shellcheck disable=SC2016
[[ "$(head -n 1 "$SECRETS_FILE")" == '$ANSIBLE_VAULT'* ]] \
  || die "$SECRETS_FILE is not encrypted. Run: ansible-vault encrypt $SECRETS_FILE"

if [[ -f "$VAULT_PASSWORD_FILE" ]]; then
  VAULT_ARGS=(--vault-password-file "$VAULT_PASSWORD_FILE")
else
  VAULT_ARGS=(--ask-vault-pass)
fi

STATEFILE=".install-state-$CLUSTER"
[[ "$RESET" == true ]] && rm -f "$STATEFILE"

SSO="$(inventory_var keycloak_caravel_realm_enabled false)"
HOMEPAGE="$(inventory_var homepage_enabled false)"
KARGO="$(inventory_var kargo_enabled false)"
LONGHORN="$(inventory_var longhorn_enabled false)"

# Applications that cannot start before a later stage has created their secrets.
NEEDS_APP_SECRETS=()
[[ "$KARGO" == true ]] && NEEDS_APP_SECRETS+=(kargo)
NEEDS_SSO=()
[[ "$SSO" == true ]] && NEEDS_SSO+=(keycloak-instance oauth2-proxy)

if stage_should_run base; then
  stage_banner "1/5  k3s, ArgoCD and the platform applications"
  playbook "$@"
  stage_complete base
  wait_for_argocd "${NEEDS_SSO[@]}" "${NEEDS_APP_SECRETS[@]}"
fi

if stage_should_run sso; then
  if [[ "$SSO" == true ]]; then
    pause "Next: single sign-on."
    stage_banner "2/5  Single sign-on: client secrets and the Keycloak realm"
    playbook --tags seal_platform_oidc_secrets
    # The namespaces that need the cluster's CA certificate exist only since the first stage. The login
    # proxy does not start without the certificate, so this comes before the wait.
    playbook --tags distribute_keycloak_ca
    wait_for_argocd "${NEEDS_APP_SECRETS[@]}"
  fi
  stage_complete sso
fi

if stage_should_run users; then
  if [[ "$SSO" == true ]]; then
    pause "Next: the first user."
    stage_banner "3/5  First user in Keycloak"
    playbook --tags create_admin_users
  fi
  stage_complete users
fi

if stage_should_run app-secrets; then
  tags=()
  [[ "$HOMEPAGE" == true ]] && tags+=(seal_homepage_secrets)
  [[ "$KARGO" == true ]] && tags+=(seal_kargo_secret)
  if [[ ${#tags[@]} -gt 0 ]]; then
    pause "Next: secrets of the applications."
    stage_banner "4/5  Application secrets"
    playbook --tags "$(IFS=,; echo "${tags[*]}")"
  fi
  stage_complete app-secrets
fi

if [[ "$MONITORING" == true ]] && stage_should_run monitoring; then
  pause "Next: monitoring."
  stage_banner "5/5  Prometheus, Grafana and Alertmanager"
  # Grafana cannot start before its OIDC secret exists, which can only be sealed once the monitoring
  # namespace exists. So: install, seal, and only then create users in Grafana.
  playbook --tags install_prometheus_operator --skip-tags provision_grafana_users
  [[ "$SSO" == true ]] && playbook --tags seal_platform_oidc_secrets
  playbook --tags provision_grafana_users
  stage_complete monitoring
  wait_for_argocd
fi

stage_banner "Cluster $CLUSTER is installed"
echo "  ArgoCD      https://$DOMAIN/argocd"
echo "  Traefik     https://$DOMAIN/dashboard/"
[[ "$HOMEPAGE" == true ]] && echo "  Homepage    https://home.$DOMAIN"
[[ "$SSO" == true ]] && echo "  Keycloak    https://keycloak.$DOMAIN"
[[ "$LONGHORN" == true ]] && echo "  Longhorn    https://$DOMAIN/longhorn"
[[ "$MONITORING" == true ]] && echo "  Grafana     https://$DOMAIN/grafana"
[[ "$KARGO" == true ]] && echo "  Kargo       https://kargo.$DOMAIN"
echo
echo "  The passwords are in the vault:"
echo "  ansible-vault view $SECRETS_FILE"
