# caravel-k3s

[![CI](https://github.com/readdeo91/caravel-k3s/actions/workflows/ci.yml/badge.svg)](https://github.com/readdeo91/caravel-k3s/actions/workflows/ci.yml)

An Ansible playbook that turns one or more Debian, Ubuntu or Arch machines into a Kubernetes cluster managed through
Git. It installs [k3s](https://k3s.io) and [Argo CD](https://argo-cd.readthedocs.io), writes the configuration of
everything else into your own Git repository, and lets Argo CD deploy it from there.

It suits home labs, small teams and self-hosted projects: one machine is enough to start, and the same
configuration grows to a highly available cluster.

## What you get

| Area | Always installed | On in the example inventory | Optional |
|---|---|---|---|
| Delivery | Argo CD, Sealed Secrets, Renovate | Reloader | Kargo, Argo Rollouts |
| Network | kube-vip, Traefik, cert-manager with its own CA | | Let's Encrypt, Cilium, web application firewall |
| Storage and data | local volumes | Longhorn, Postgres (CloudNativePG) | Backups to S3 or NFS, Velero |
| Login | | Keycloak and oauth2-proxy: one login for all dashboards | |
| Monitoring | | Prometheus, Grafana, Alertmanager, Homepage | Loki, OpenTelemetry |
| Security | Secrets encrypted in etcd and in Git | | Kyverno, Trivy, Tetragon, KubeArmor, network policies |
| Maintenance | Rolling k3s upgrades | | Automatic node reboots, descheduler |

## How it works

```mermaid
flowchart LR
    you[Inventory and vault] --> ansible[Ansible playbook]
    ansible -->|installs| cluster[k3s and Argo CD]
    ansible -->|writes manifests| platform[(Your platform repository)]
    platform -->|Argo CD deploys| cluster
    apps[(Your application repository)] -->|Argo CD deploys| cluster
```

- **This repository** holds the playbook. You configure it with an inventory and an encrypted secrets file.
- **The platform repository** is a private Git repository of yours. The playbook generates its contents.
- **The application repository** holds what you run on the cluster. Start it from
  [caravel-apps-manifest-template](https://github.com/readdeo91/caravel-apps-manifest-template).

## Requirements

**Nodes**

- Debian, Ubuntu or Arch Linux, freshly installed, with SSH key access and a user with passwordless `sudo`.
- For the example inventory: 4 CPU cores, 16 GB of memory and 100 GB of disk are a comfortable size. Two nodes with 4
  cores, 6 GB of memory and 60 GB of disk each also run all of it. Smaller machines work with fewer applications
  switched on.
- amd64 for the example inventory. arm64 works without Postgres, Keycloak and KubeArmor, whose images exist for
  amd64 only.

**Network**

- One unused address for the Kubernetes API and a small unused range for services, in the nodes' subnet.
- A domain, public or internal, that you can point to the cluster in your DNS or hosts file.

**Your computer**

- `ansible-core` 2.19 or newer, `openssl` and `htpasswd` (package `apache2-utils` on Debian and Ubuntu, `apache` on Arch).

**Git**

- A new **private** repository with at least one commit (let the host create a README) on GitHub, GitLab, Gitea or Forgejo, and
  an access token that can read and write it.

## Quick start

1. **Get the playbook and its collections.**

   ```bash
   git clone https://github.com/readdeo91/caravel-k3s.git
   cd caravel-k3s
   ansible-galaxy collection install -r requirements.yml
   ```

2. **Describe your cluster.** Copy the example and change the lines marked `CHANGE`: the node, the domain, the
   addresses and the URL of your platform repository.

   ```bash
   cp inventories/example.yml inventories/mycluster.yml
   ```

3. **Create the secrets.** The script asks for the access token, generates every password and encrypts the result.

   ```bash
   ./scripts/generate-secrets.sh mycluster
   ```

   It also creates `.vault_pass`, the key to these secrets. Keep a copy of it outside this folder.

4. **Install.**

   ```bash
   ./install.sh -i inventories/mycluster.yml
   ```

   The installer works in five stages, shows what Argo CD is doing and asks before it goes on. If something fails, fix
   it and run the same command again: it continues at the stage that failed.

5. **Log in.** Point `caravel.internal` and `*.caravel.internal` (or your own domain) to `traefik_lb_ip` and open
   `https://home.caravel.internal`. The passwords are in the vault:

   ```bash
   ansible-vault view secrets/mycluster.yml --vault-password-file .vault_pass
   ```

   Browsers warn about the certificate until you
   [trust the cluster's certificate authority](docs/operations.md#trust-the-clusters-certificate-authority) or switch to
   [Let's Encrypt](docs/configuration.md#certificates).

## Documentation

- [Configuration](docs/configuration.md): every setting, more nodes, storage, certificates, several clusters
- [Operations](docs/operations.md): access, upgrades, secrets, rebuilding, troubleshooting

## Repository layout

```
inventories/example.yml     template for your inventory
secrets/example.yml         every secret the playbook reads, explained
scripts/                    secrets generator and installer functions
site.yml                    the playbook
install.sh, uninstall.sh    staged install, removal
roles/k3s-argocd/
  defaults/main.yml         all settings, with versions and explanations
  tasks/                    installation steps, in order
  templates/<app>/          the manifests written to the platform repository
tests/                      checks that need no cluster
```

## Contributing

Issues and pull requests are welcome. Run the checks before you open one; they need `shellcheck` and no cluster:

```bash
./tests/run.sh
```

They cover shell scripts, playbook syntax and whether all manifests render to valid YAML. They do not install a
cluster, so please say in the pull request how you tested a change to the install itself.

## Credits and licence

The role is based on [ansible-k3s-argocd-renovate](https://github.com/reefland/ansible-k3s-argocd-renovate) by Richard
Durso. That project also documents two features this one keeps but does not cover in its guides: ZFS volumes and TrueNAS
storage through democratic-csi.

The original project does not state a licence, so this repository cannot grant one for the parts that come from it.
