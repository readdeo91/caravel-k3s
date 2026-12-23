#!/usr/bin/env bash
# Creates secrets/<cluster_name>.yml with random values and encrypts it with ansible-vault.
#
#   ./scripts/generate-secrets.sh <cluster_name>
#
# Asks for the access token of the GitOps repository, or reads it from GIT_TOKEN. Creates .vault_pass
# with a random password when there is none.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."

[[ "${1:-}" =~ ^[a-z0-9][a-z0-9-]*$ ]] || { echo "Usage: $0 <cluster_name>   (lowercase letters, digits, dashes)" >&2; exit 2; }
target="secrets/$1.yml"
vault_pass="${VAULT_PASSWORD_FILE:-.vault_pass}"

[[ "$1" != example ]] || { echo "error: choose another name; secrets/example.yml is the template." >&2; exit 1; }
[[ ! -e "$target" ]] || { echo "error: $target already exists; edit it with ansible-vault edit $target" >&2; exit 1; }
for tool in ansible-vault openssl htpasswd; do
  command -v "$tool" >/dev/null || { echo "error: $tool is not installed (htpasswd is in apache2-utils on Debian, apache on Arch)." >&2; exit 1; }
done

token="${GIT_TOKEN:-}"
if [[ -z "$token" ]]; then
  read -r -s -p "Access token for the GitOps repository (read and write): " token
  echo
fi
[[ -n "$token" ]] || { echo "error: the token is empty." >&2; exit 1; }
[[ "$token" != *[\'$'\n']* ]] || { echo "error: the token contains a quote or a line break." >&2; exit 1; }

umask 077
if [[ ! -f "$vault_pass" ]]; then
  openssl rand -hex 32 > "$vault_pass"
  echo "Created $vault_pass. Keep a copy somewhere safe: without it the secrets cannot be read."
fi

random() { openssl rand -hex "$1"; }
# The password goes in on stdin, so it never shows up in the process list. Go programs expect $2a$.
# shellcheck disable=SC2016
bcrypt() { printf '%s' "$1" | htpasswd -niBC 10 "" | tr -d ':\n' | sed 's/\$2y/$2a/'; }

argocd_password="$(random 12)"
kargo_password="$(random 12)"
traefik_password="$(random 12)"

# Encrypted on the way to the disk; the plain text never becomes a file.
ansible-vault encrypt --vault-password-file "$vault_pass" --output "$target" <<YAML
---
# See secrets/example.yml for what each value is for, and for the optional ones.

K3S_TOKEN: '$(random 32)'

ARGOCD_REPO_USERNAME_SECRET: 'oauth'
ARGOCD_REPO_PASSWORD_SECRET: '$token'
ARGOCD_GIT_EMAIL: 'caravel@example.com'

# ArgoCD login: admin / $argocd_password
ARGOCD_ADMIN_PASSWORD_BCRYPT: '$(bcrypt "$argocd_password")'

# Single sign-on login
CARAVEL_ADMIN_USERNAME: 'admin'
CARAVEL_ADMIN_PASSWORD: '$(random 12)'

CARAVEL_ARGOCD_CLIENT_SECRET: '$(random 32)'
CARAVEL_GRAFANA_CLIENT_SECRET: '$(random 32)'
CARAVEL_OAUTH2_PROXY_CLIENT_SECRET: '$(random 32)'
CARAVEL_PGADMIN_CLIENT_SECRET: '$(random 32)'
CARAVEL_RUSTFS_CONSOLE_CLIENT_SECRET: '$(random 32)'
CARAVEL_OAUTH2_PROXY_COOKIE_SECRET: '$(random 16)'
KEYCLOAK_DB_PASSWORD: '$(random 16)'

GRAFANA_DASHBOARD_ADMIN_USER: 'admin'
GRAFANA_DASHBOARD_ADMIN_PASSWORD: '$(random 12)'

GRAFANA_HOMEPAGE_USER: 'homepage'
GRAFANA_HOMEPAGE_PASSWORD: '$(random 12)'

HOMEPAGE_TRAEFIK_USERNAME: 'homepage'
HOMEPAGE_TRAEFIK_PASSWORD: '$traefik_password'
TRAEFIK_API_AUTH_USERS: 'homepage:$(bcrypt "$traefik_password")'

# Kargo login: admin / $kargo_password
KARGO_ADMIN_PASSWORD_HASH: '$(bcrypt "$kargo_password")'
KARGO_ADMIN_TOKEN_SIGNING_KEY: '$(random 32)'
YAML

echo "Created $target. Show the passwords with:"
echo "  ansible-vault view $target --vault-password-file $vault_pass"
