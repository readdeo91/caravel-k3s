# Operations

The commands use `mycluster` as the name of the inventory and the cluster.

## Access

`kubectl` works on the control nodes for the SSH user with `sudo`, and for the user `kube`. To use it from your own
machine, copy `/etc/rancher/k3s/k3s.yaml` from a control node, replace `127.0.0.1` with `vip_endpoint_ip` and
keep the file private: it gives full access to the cluster.

The initial passwords are in the vault:

```bash
ansible-vault view secrets/mycluster.yml --vault-password-file .vault_pass
```

| Where | User | Password |
|---|---|---|
| Single sign-on (`caravel` realm) | `CARAVEL_ADMIN_USERNAME` | `CARAVEL_ADMIN_PASSWORD` |
| ArgoCD, without single sign-on | `admin` | in the comment above `ARGOCD_ADMIN_PASSWORD_BCRYPT` |
| Grafana, without single sign-on | `GRAFANA_DASHBOARD_ADMIN_USER` | `GRAFANA_DASHBOARD_ADMIN_PASSWORD` |
| Keycloak administration (`master` realm) | in the cluster | Secret `keycloak-initial-admin`, namespace `keycloak` |

Add people in Keycloak, in the `caravel` realm. The realm role `admin` makes them an administrator of the
dashboards.

## Trust the cluster's certificate authority

Without Let's Encrypt, export the certificate on a control node and import it into your system or browser:

```bash
sudo kubectl -n cert-manager get secret caravel-ca-secret -o jsonpath='{.data.ca\.crt}' | base64 -d > caravel-ca.crt
```

## Check the cluster

```bash
ansible 'k3s_control[0]' -i inventories/mycluster.yml -b -a "kubectl -n argocd get applications"
```

Every application should be `Synced` and `Healthy`. For one that is not:

```bash
sudo kubectl -n argocd describe application <name>
```

## Change and upgrade

The GitOps repository is generated. Do not edit `clusters/<name>/` in it by hand; the next run overwrites it. Change
the inventory or the role and run the playbook.

- **Applications**: each version is a default in `roles/k3s-argocd/defaults/main.yml`, named `<app>_install_version`.
  Override it in the inventory, or pull a newer version of this repository, and run with `--tags deploy_apps`.
  Renovate lists available updates as an issue in the GitOps repository. For that, the access token must also be
  allowed to write issues.
- **k3s**: change `k3s_install_version` and run with `--tags deploy_apps`. The upgrade controller then updates the
  control nodes one by one, and after them the workers. Go up one Kubernetes minor version at a time.

## Secrets

Secrets in Git are encrypted by [Sealed Secrets](https://github.com/bitnami-labs/sealed-secrets); only the cluster they were
sealed for can read them. After you change a value in the vault, seal it again:

| Tag | Seals |
|---|---|
| `seal_platform_oidc_secrets` | Single sign-on clients, Keycloak's database password |
| `seal_homepage_secrets` | Logins of the Homepage widgets |
| `seal_kargo_secret` | Kargo's admin login |
| `seal_velero_secrets` | S3 credentials of Velero and Longhorn |

```bash
ansible-playbook -i inventories/mycluster.yml site.yml --vault-password-file .vault_pass --tags seal_homepage_secrets
```

**Back up the sealing key.** A reinstalled cluster has a new one and cannot read what was sealed before:

```bash
sudo kubectl -n sealed-secrets get secret -l sealedsecrets.bitnami.com/sealed-secrets-key -o yaml > sealing-key.yaml
```

Whoever has this file can read every sealed secret, so store it like a password.

### The ArgoCD widget on the Homepage

The widget needs a token that only a running ArgoCD can create. With the
[argocd command line](https://argo-cd.readthedocs.io/en/stable/cli_installation/):

```bash
argocd login caravel.internal --grpc-web-root-path /argocd
argocd account generate-token --account homepage
```

Put the token into the vault as `HOMEPAGE_ARGOCD_TOKEN` and run the tag `seal_homepage_secrets`.

## Rebuild or remove

`./uninstall.sh -i inventories/mycluster.yml` removes k3s from all nodes and with it everything stored in the cluster.
To install again, keep `reseal_secrets: true` in the inventory and run `./install.sh -i inventories/mycluster.yml --reset`.

## Troubleshooting

| Symptom | Cause |
|---|---|
| "OS hostname does not match inventory name" | The inventory name must be the machine's hostname. The message contains the command that fixes it. |
| The playbook cannot clone the GitOps repository | Wrong URL or token, or the repository is empty. It needs at least one commit. |
| Browsers cannot find the dashboards | DNS: `<domain>` and `*.<domain>` must point to `traefik_lb_ip`. |
| `traefik_lb_ip` does not answer | The address is outside the nodes' subnet, in use, or outside `vip_lb_ip_range`. |
| "no key could decrypt secret" on a SealedSecret | The secret was sealed for an earlier cluster. Set `reseal_secrets: true`, run the playbook and then the `seal_*` tags. |
| Volumes stay "degraded" in Longhorn | More copies than storage nodes: lower `longhorn_replica_count` and the storage class. |
| Pods stay "Pending" with several volumes | Not enough disk space for Longhorn, or a storage class that does not exist. |
| Login fails with "invalid parameter: redirect_uri" | The domain changed after the realm was created. Correct the client's addresses in Keycloak. |
