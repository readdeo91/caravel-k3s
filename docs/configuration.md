# Configuration

Everything that differs between clusters lives in two files:

| File | Contents |
|---|---|
| `inventories/<name>.yml` | Nodes and settings. No secrets. |
| `secrets/<cluster_name>.yml` | Secrets, encrypted with ansible-vault. |

Both are ignored by Git, so you can pull updates of this repository without conflicts. The settings below go
under `k3s.vars` in the inventory. A setting you leave out keeps the default shown here; the complete list,
version pins included, is [`roles/k3s-argocd/defaults/main.yml`](../roles/k3s-argocd/defaults/main.yml).

After a change, run the playbook again:

```bash
ansible-playbook -i inventories/mycluster.yml site.yml --vault-password-file .vault_pass
```

To deploy only the applications, add `--tags deploy_apps`. Switching an application off and running the playbook
removes it from the cluster.

## Cluster

| Setting | Default | Meaning |
|---|---|---|
| `cluster_name` | – | Folder in the GitOps repository and name of the vault file. Required. |
| `k3s_install_version` | `v1.36.2+k3s1` | k3s version. Set it explicitly: the upgrade controller moves every node to this version. |
| `k3s_cluster_ingress_name` | – | Domain of the dashboards. Required. |
| `embedded_etcd_enabled` | `false` | One control node uses SQLite. `true` uses etcd, which allows snapshots and adding control nodes later. Always on with more than one control node. |
| `k3s_cni` | `flannel` | `cilium` replaces flannel and kube-proxy. Choose before the first install; changing it means a reinstall. |
| `custom_storage_root_enabled` | `false` | Moves the k3s, kubelet and Longhorn data to `custom_storage_root_path` (`/srv`). Choose before the first install. |
| `k3s_audit_log_enabled` | `false` | Kubernetes API audit log on the control nodes. |
| `k3s_coredns_replicas` | `1` | Use `2` on a cluster with several nodes. |
| `target_os` | detected | `Debian` (also Ubuntu) or `Arch`. |

Per host, beside `ansible_host`:

| Setting | Meaning |
|---|---|
| `k3s_labels` | List of `key=value` node labels. |
| `k3s_taints` | List of `key=value:Effect` node taints. |

### More nodes

Three control nodes make the cluster highly available; use an odd number. Add workers under `k3s_workers`.

```yaml
k3s_control:
  hosts:
    node1: {ansible_host: 192.168.1.10}
    node2: {ansible_host: 192.168.1.11}
    node3: {ansible_host: 192.168.1.12}
```

With two or more nodes that store data, also set:

```yaml
longhorn_replica_count: 2
longhorn_default_storage_class: "longhorn-r2"
cloudnative_pg_cluster_instances: 2
k3s_coredns_replicas: 2
```

## Network

| Setting | Meaning |
|---|---|
| `vip_endpoint_ip` | Virtual address of the Kubernetes API. Required. |
| `vip_lb_ip_range` | Addresses for LoadBalancer services: `range-global: 10.0.0.200-10.0.0.220` or `cidr-global: 10.0.0.200/29`. Required. |
| `traefik_lb_ip` | Address of the ingress, inside that range. Required. |

All of them must be unused addresses in the nodes' subnet. `*.<k3s_cluster_ingress_name>` and
`<k3s_cluster_ingress_name>` itself must resolve to `traefik_lb_ip`.

## Certificates

By default the cluster creates its own certificate authority. Browsers warn until you trust it; see
[operations](operations.md#trust-the-clusters-certificate-authority).

For a public domain, use Let's Encrypt. It proves ownership over DNS, so the cluster does not have to be reachable
from the internet:

```yaml
k3s_cluster_ingress_name: "k8s.example.com"
lets_encrypt_enabled: true
le_dns_provider: "cloudflare"     # or netcup
le_staging: true                  # false once the staging certificate is issued
```

Put the credentials and the domain list into the vault; the names are in
[`secrets/example.yml`](../secrets/example.yml). Start with staging, because Let's Encrypt limits failed attempts on
its production server.

## Storage

| Setting | Default | Meaning |
|---|---|---|
| `longhorn_enabled` | `false` | Replicated volumes. Without it, volumes use the `local-path` class and stay on one node. |
| `longhorn_replica_count` | `3` | Copies of each volume. Not more than the number of storage nodes. |
| `longhorn_default_storage_class` | `longhorn-r2` | `longhorn-r1`, `-r2`, `-r3` by number of copies, or `longhorn-local` for one copy on the pod's own node. |
| `longhorn_backup_target` | – | Where the nightly backups go, for example `s3://bucket@us-east-1/` or `nfs://10.0.0.5:/backups`. |
| `longhorn_backup_s3_endpoint` | Velero's | Address of an S3 service other than AWS. |

An S3 target also needs its credentials in the vault, sealed with `--tags seal_velero_secrets`.

## Applications

| Setting | Application | Note |
|---|---|---|
| `homepage_enabled` | [Homepage](https://gethomepage.dev) start page | Add your own tiles with `homepage_extra_services`. |
| `cloudnative_pg_enabled` | [CloudNativePG](https://cloudnative-pg.io) and a shared Postgres | Needs an amd64 node. |
| `keycloak_operator_enabled`, `keycloak_enabled` | [Keycloak](https://www.keycloak.org) | Needs CloudNativePG. |
| `keycloak_caravel_realm_enabled` | The `caravel` realm: single sign-on for ArgoCD, Grafana and Kargo | Needs Keycloak. |
| `oauth2_proxy_enabled` | [oauth2-proxy](https://oauth2-proxy.github.io/oauth2-proxy/): the same login in front of Longhorn, Traefik, Prometheus, Alertmanager and Homepage | Needs the realm. |
| `kargo_enabled` | [Kargo](https://kargo.io) promotion pipelines | `kargo_git_credentials` gives projects write access to Git. |
| `loki_enabled`, `promtail_enabled` | [Loki](https://grafana.com/oss/loki/) logs in Grafana | Enable both. |
| `velero_enabled` | [Velero](https://velero.io) cluster backups to S3 | Needs `velero_s3_url`, `velero_s3_bucket` and credentials. |
| `reloader_enabled` | [Reloader](https://github.com/stakater/Reloader) restarts pods when their configuration changes | |
| `descheduler_enabled` | [Descheduler](https://github.com/kubernetes-sigs/descheduler) balances pods | Several nodes only. |
| `argo_rollouts_enabled` | [Argo Rollouts](https://argoproj.github.io/rollouts/) | |
| `otel_operator_enabled` | [OpenTelemetry operator](https://opentelemetry.io/docs/platforms/kubernetes/operator/) | |
| `intel_gpu_plugin_enabled` | Intel GPUs for pods | |

Without oauth2-proxy, the Longhorn, Traefik, Prometheus and Alertmanager pages have no login of their own. Leave them
that way only on a network where you trust everyone.

Prometheus, Grafana and Alertmanager are installed by `install.sh` unless you pass `--no-monitoring`:

| Setting | Default |
|---|---|
| `prometheus_storage_claim_size` | `50Gi` |
| `prometheus_retention_size` | `40GB` (the unit ends in `B`; keep it below the claim) |
| `alertmanager_storage_claim_size` | `3Gi` |

## Security

All optional and off by default.

| Setting | Meaning |
|---|---|
| `admission_policies_enabled` | Built-in admission policies: allowed image registries, no new cluster-admin bindings, LoadBalancer services only where expected. |
| `kyverno_enabled` | [Kyverno](https://kyverno.io) pod security policies. They only report until you name them in `kyverno_enforce_policies`. |
| `trivy_enabled` | [Trivy](https://github.com/aquasecurity/trivy-operator) scans images and configuration. |
| `tetragon_enabled` | [Tetragon](https://tetragon.io) runtime events. |
| `kubearmor_enabled` | [KubeArmor](https://kubearmor.io) runtime enforcement on amd64 nodes. Pods labelled `caravel.io/block-shell: "true"` cannot start a shell. |
| `network_policy_baseline_enabled` | Default-deny network policies in `network_policy_baseline_namespaces`. Needs Cilium; test with `cilium_policy_audit_mode: true` first. |
| `argocd_scoped_projects` | One ArgoCD project per component, limited to what that component needs. |
| `argocd_local_admin_enabled` | Default `true`. `false` turns off ArgoCD's own admin login; test the Keycloak login first. |
| `kured_enabled` | [Kured](https://kured.dev) restarts nodes one by one after operating system updates that need it. |
| `traefik_waf_enabled` | [Coraza](https://coraza.io) web application firewall as a Traefik middleware, logging only until `traefik_waf_rule_engine: "On"`. |

## Several clusters

One GitOps repository can hold any number of clusters. Give each its own inventory, `cluster_name` and vault file. Every
cluster reads and writes only `clusters/<cluster_name>/`, and has its own sealing key.
