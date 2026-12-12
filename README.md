# platform-gitops

[![validate](https://github.com/daemonum/platform-gitops/actions/workflows/validate.yaml/badge.svg)](https://github.com/daemonum/platform-gitops/actions/workflows/validate.yaml)

Declarative configuration for **naberius**, a six-node Kubernetes platform
running on Talos Linux VMs on a Proxmox hypervisor. Machine configuration and every workload on
the cluster are defined in this repository; Flux reconciles the cluster from
`main`.

| | |
|---|---|
| **OS** | Talos Linux 1.14 — immutable, API-managed, no SSH |
| **Infrastructure** | Proxmox hypervisor, 6 Talos VMs |
| **Topology** | 3 control-plane nodes (VIP-fronted API), 3 workers |
| **Delivery** | Flux (via Flux Operator), pull-based from `main` |
| **Networking** | Cilium (kube-proxy replacement), MetalLB L2, Envoy Gateway (Gateway API) |
| **Storage** | Piraeus / LINSTOR (DRBD, 2 replicas), CSI snapshots, VolSync |
| **Databases** | CloudNativePG with barman-cloud backups to S3, Dragonfly |
| **Secrets** | SOPS + age for bootstrap material, Infisical for applications |
| **Identity** | authentik (OIDC SSO for platform UIs) |
| **Policy** | Kyverno admission policies |
| **Updates** | Renovate, in-cluster, pull requests only |

---

## Delivery model

```mermaid
flowchart LR
    subgraph GH["GitHub"]
        PR["Pull request"]
        CI["validate workflow<br/>(GitHub-hosted runner,<br/>no secrets, no cluster access)"]
        REPO["platform-gitops<br/>main"]
        ACT["Actions<br/>(self-hosted runner)"]
    end
    PR --> CI
    CI -->|"checks pass, merge"| REPO
    REPO -->|"Flux pulls every 1m"| FLUX["Flux controllers"]
    FLUX -->|reconcile| K8S["Kubernetes workloads"]
    REPO -->|"talos/** changes"| ACT
    ACT -->|"talosctl apply-config (mTLS)"| TALOS["Talos machine config"]
    OCI[("OCI registries")] -->|"Helm charts"| FLUX
```

The two layers of the platform are delivered differently, on purpose:

- **Every change is validated before it reaches `main`.** Pull requests run the
  `validate` workflow on a GitHub-hosted runner with read-only permissions, no
  secrets, and no network path to the cluster (see
  [Working on this repository](#working-on-this-repository)).
- **Kubernetes workloads are pulled, never pushed.** Flux watches `main` and
  converges the cluster to it. No pipeline holds Kubernetes credentials for
  day-2 changes, and nothing in `kubernetes/` is applied by hand outside
  documented break-glass steps.
- **Talos machine configuration is pushed** by a GitHub Actions workflow on a
  self-hosted runner inside the network. Machine config has no in-cluster
  reconciler, so a change under `talos/` triggers a render, `talosctl
  validate`, and an mTLS `apply-config` in `auto` mode.

Ordering is explicit. Each component is split into stages — install the
controller, wait for it to become healthy, then apply the resources that
depend on its CRDs — and the stages are chained with Flux `dependsOn` rather
than left to reconcile retries. helm-controller runs with
`DefaultToRetryOnFailure`, so a release that fails during a cold start retries
until it succeeds instead of stalling.

## Bootstrapping

A new cluster is built end to end by three workflows:

1. **`talos-naberius-bootstrap`** — triggered when VM provisioning on Proxmox completes
   (`repository_dispatch`). Renders and validates machine configs, applies
   them to the fresh nodes, and bootstraps etcd. Refuses to run against a
   cluster that is already bootstrapped.
2. **`flux-naberius-bootstrap`** — runs after step 1. Installs bootstrap CRDs,
   creates the SOPS age key and Git deploy key, then uses helmfile to install
   **Cilium → Flux Operator → Flux Instance**. The CNI has to exist before
   anything can schedule, so it is installed ahead of the system that will
   later manage it; Flux adopts the release afterwards.
3. **`talos-naberius-reconcile`** — day-2: applies machine-config changes on
   every push to `talos/`.

From the moment the Flux Instance is running, everything else — storage,
networking, secrets, identity, observability, and applications — comes from
`kubernetes/naberius-cluster/apps/`.

This path has been exercised end to end: the cluster has been rebuilt from
empty VMs with these workflows.

The helmfile reads the same `helm-release.yaml` values that Flux later uses,
so day-0 and steady-state configuration cannot drift apart.

## Repository layout

```
.
├── talos/naberius-cluster/
│   ├── nodes.yaml                  # Node inventory (addresses from encrypted vars)
│   ├── patches/                    # common, controlplane, worker, per-node patches
│   └── secrets.sops.yaml           # Talos cluster secrets (encrypted)
├── kubernetes/
│   ├── components/                 # Reusable Kustomize components
│   └── naberius-cluster/
│       ├── bootstrap/              # Day-0 helmfiles: CRDs, Cilium, Flux
│       └── apps/                   # Flux sync root
│           └── <namespace>/
│               └── <component>/
│                   ├── app.ks.yaml # Flux Kustomization (stage 1)
│                   ├── app/        # OCIRepository + HelmRelease + secrets
│                   ├── config.ks.yaml
│                   └── config/     # CRs for the stage-1 controller (stage 2)
├── .github/                        # PR validation, Talos and Flux bootstrap workflows
├── .secrets.sops.json              # Cluster-wide encrypted variables
└── AGENTS.md                       # Conventions and validation rules for contributors
```

Stage names follow what the component is — `app`/`config`,
`operator`/`instance`, `operator`/`plugins`, `app`/`policies` — but the shape
is the same everywhere.

### Shared components

Cross-cutting concerns are written once as Kustomize components and attached
to an application by setting a few variables in its Flux Kustomization:

| Component | Provides |
|---|---|
| `volsync` | Application PVC, hourly restic backup, and automatic restore on creation |
| `cnpg` | CloudNativePG cluster with S3 backups and credentials from Infisical |
| `cnpg-restore` | Recovery of a CNPG cluster from its S3 backup |
| `authentik-client` | authentik blueprint that registers the application as an OIDC provider |
| `exportarr` | Prometheus exporter sidecar for the *arr applications |
| `forward-auth` | Authentik forward auth for an app HTTPRoute (Envoy Gateway ext auth to the embedded outpost, plus an outpost route) |

## Platform services

| Namespace | Components |
|---|---|
| `kube-system` | Cilium |
| `flux-system` | Flux Operator, Flux Instance, Renovate, Headlamp |
| `network-system` | Envoy Gateway, MetalLB, cert-manager, external-dns, Technitium DNS |
| `storage-system` | Piraeus Operator (LINSTOR), snapshot-controller, VolSync |
| `database-system` | CloudNativePG (+ barman-cloud plugin), Dragonfly Operator |
| `security-system` | Infisical (+ secrets operator), authentik, Kyverno |
| `monitoring-system` | kube-prometheus-stack, Grafana Operator, silence-operator; node, kube-state, and speedtest exporters |
| `download`, `default`, `foundry-system` | Application workloads |

## Public access

Two Envoy gateways separate private and public traffic:

| Gateway | Address | Hostnames | Certificate |
|---|---|---|---|
| `envoy-local` | `10.13.40.250` | `*.app.local.daemonum.net` | `*.app.local.daemonum.net` |
| `envoy-public` | `10.13.40.251` | `*.daemonum.net` | `*.daemonum.net` |

- `envoy-public` has a single listener, HTTPS on TCP 443. Only HTTPRoutes from
  `foundry-system` can attach to it, so nothing else is published by accident.
  Foundry is `foundry.daemonum.net`.
- Both wildcard certificates come from Let's Encrypt through the Cloudflare
  DNS-01 issuer, which needs no inbound port.
- Public DNS is managed by hand in Cloudflare: an A record to the WAN address,
  **proxied**, with SSL/TLS mode **Full (strict)**. Public names stay one level
  below the domain because Cloudflare's free edge certificate covers only
  `*.daemonum.net`. external-dns only manages `app.local.daemonum.net`, so the
  private address never leaks into public DNS.
- The UDM Pro forwards **WAN TCP 443 → 10.13.40.251:443** and nothing else: no
  forward to `.250`, to Foundry's port 30000, or for UDP. The forward accepts
  only Cloudflare's published IP ranges as sources, so the port is closed to
  direct scans of the WAN address.

Test from the LAN without DNS, and expect a valid certificate (no `-k`):

```bash
curl -v --resolve foundry.daemonum.net:443:10.13.40.251 https://foundry.daemonum.net/
```

To take public access offline, remove the router's port forward first, then the
Cloudflare record, then revert the gateway in Git.

## Design decisions

| Area | Chose | Over | Why |
|---|---|---|---|
| Operating system | Talos Linux | General-purpose distro + kubeadm | No shell, no package manager, no configuration drift. The node is defined entirely by its machine config, which lives in this repository. |
| Delivery | Pull-based Flux | CI pushing `kubectl apply` | The cluster converges to Git on its own. A compromised CI runner cannot change workloads. |
| Flux install | Flux Operator + `FluxInstance` | `flux bootstrap` | The Flux installation is itself declarative and version-pinned, not the output of a one-time CLI run. |
| Chart sources | `OCIRepository` wherever a chart is published as OCI | `HelmRepository` index files | Content-addressed artifacts and no index staleness. Charts only published as classic Helm repositories (Infisical, external-dns) use `HelmRepository`. |
| Ordering | Staged Kustomizations with `dependsOn` | One flat Kustomization per app | CRDs must exist before their resources. Making that explicit removes reconcile-order races. |
| Block storage | LINSTOR / DRBD | Longhorn | Kernel-level synchronous replication with lower overhead, thin provisioning, and CSI snapshots for VolSync. |
| Application secrets | Infisical + `InfisicalStaticSecret` | Secrets encrypted in Git | Credentials are rotated in one place without commits. Only the material Infisical itself needs to start is encrypted with SOPS. |
| Secret auth | Kubernetes Auth (service-account token review) | Static client ID/secret | No long-lived Infisical credential exists in the cluster or in Git. |
| Database backups | CNPG + barman-cloud to S3 | Volume-level backups of Postgres | Point-in-time recovery and consistent base backups instead of crash-consistent disk copies. |

## Data protection

| Data | Mechanism | Target |
|---|---|---|
| Application volumes | VolSync restic, hourly, with 24 hourly / 7 daily / 4 weekly retention | NFS |
| PostgreSQL | CloudNativePG base backups + WAL archiving (barman-cloud) | S3-compatible object storage |
| Cluster secrets & Talos material | SOPS-encrypted in this repository | Git |

Volumes built from the `volsync` component are restored automatically: the
PVC uses a VolSync `ReplicationDestination` as its data source, so on a
rebuilt cluster each application starts with its last backup instead of an
empty volume.

## Secrets

- **SOPS + age** encrypts only bootstrap material: Talos secrets, cluster
  variables, Infisical's own startup secrets, and the Infisical machine
  identity ID. Flux decrypts these in memory at apply time.
- **Infisical** holds every application credential. The Infisical operator
  authenticates with Kubernetes Auth through a shared default `InfisicalAuth`
  and materializes `InfisicalStaticSecret` resources into Kubernetes Secrets.
- Plaintext secrets never enter Git. `.sops.yaml` encrypts any matching file
  with the cluster's age key, and `.gitignore` blocks key material and
  kubeconfigs from being committed.
- Every pull request enforces this: the SOPS guard fails if any `*.sops.*`
  file is not encrypted, or if a `kind: Secret` with `data`/`stringData`
  exists outside one.

### First-time Infisical setup

Infisical itself starts from the SOPS-encrypted Secret
`apps/security-system/infisical/app/infisical-secrets.sops.yaml`. Applications
then read their secrets from Infisical through Kubernetes Auth, so no Infisical
client ID or client secret is stored in Git.

1. **First login.** Before DNS and certificates exist, reach Infisical through a
   port-forward, open `http://127.0.0.1:8080`, and create the administrator account:

   ```bash
   kubectl -n security-system port-forward service/infisical 8080:8080
   ```

2. **Project.** Create project slug `platform` with environment slug `prod`.

3. **Machine identity.** The repository already creates the ServiceAccount
   `security-system/infisical-auth`, the ClusterRoleBinding
   `infisical-token-reviewer`, and the reviewer token Secret
   `security-system/infisical-token-reviewer-token`. Collect the reviewer JWT
   and the cluster CA:

   ```bash
   kubectl -n security-system get secret infisical-token-reviewer-token \
     -o jsonpath='{.data.token}' | base64 --decode
   kubectl -n security-system get configmap kube-root-ca.crt \
     -o jsonpath='{.data.ca\.crt}'
   ```

   In Infisical, create a Machine Identity with Kubernetes Auth:

   | Setting | Value |
   |---|---|
   | Kubernetes API URL | `https://kubernetes.default.svc:443` |
   | Reviewer JWT | output of the first command |
   | CA certificate | output of the second command |
   | Allowed namespace | `security-system` |
   | Allowed ServiceAccount | `infisical-auth` |

   Grant it read access to the `platform` project, then store its identity ID
   in the encrypted Secret that the default `InfisicalAuth` reads (every
   `InfisicalStaticSecret` uses that auth):

   ```bash
   mise exec -- sops set kubernetes/naberius-cluster/apps/security-system/infisical/auth/infisical-identity.sops.yaml \
     '["stringData"]["identityId"]' '"<identity-id>"'
   ```

4. **Secrets.** Create these paths and case-sensitive keys in `platform` /
   `prod`. Create the Cloudflare and Technitium keys first: they unblock
   certificates, the gateways, and DNS.

   | Path | Keys |
   |---|---|
   | `/kubernetes/network-system/cert-manager` | `CLOUDFLARE_API_TOKEN` |
   | `/kubernetes/network-system/technitium` | `USERNAME`, `PASSWORD` |
   | `/kubernetes/volsync` | `RESTIC_PASSWORD` (shared by every app's backups; never change it once backups exist) |
   | `/kubernetes/rustfs` | `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY` (bucket `cnpg-backups`) |
   | `/kubernetes/security-system/authentik` | `SECRET_KEY` |
   | `/kubernetes/monitoring-system/grafana` | `ADMIN_PASSWORD`, `CLIENT_SECRET` |
   | `/kubernetes/download/sonarr` | `API_KEY`, `CLIENT_SECRET` |
   | `/kubernetes/download/radarr` | `API_KEY`, `CLIENT_SECRET` |
   | `/kubernetes/download/prowlarr` | `API_KEY`, `CLIENT_SECRET` |
   | `/kubernetes/flux-system/headlamp` | `CLIENT_SECRET` |
   | `/kubernetes/flux-system/renovate` | `RENOVATE_GITHUB_TOKEN` (exposed to Renovate as `RENOVATE_TOKEN`) |
   | `/kubernetes/default/glance` | `PLEX_URL`, `PLEX_TOKEN`, `SABNZBD_API_KEY`, `PROXMOX_URL`, `PROXMOX_TOKEN_ID`, `PROXMOX_TOKEN_SECRET` (the *arr API keys are read from the apps' own paths) |
   | `/kubernetes/foundry-system/foundry-vtt` | `FOUNDRY_ADMIN_KEY`, `FOUNDRY_LICENSE_KEY`, `FOUNDRY_RELEASE_URL` (a Node.js timed URL for the version in the HelmRelease) |
   | `/kubernetes/foundry-system/foundry-relay` | `ADMIN_EMAIL`, `ADMIN_PASSWORD`, `ADMIN_JWT_SECRET`, `CREDENTIALS_ENCRYPTION_KEY` |
   | `/kubernetes/foundry-system/foundry-mcp` | `FOUNDRY_MCP_BEARER_TOKEN`, `FOUNDRY_RELAY_API_KEY`, `GITLAB_DOCKER_CONFIG_JSON` |

   Once the identity ID and secrets exist, the Infisical operator creates the
   Kubernetes Secrets on the next Flux reconciliation.

## Policy

Kyverno validates workloads at admission:

| Policy | Mode |
|---|---|
| `disallow-privileged-containers` | Enforce |
| `require-run-as-nonroot` | Enforce (scoped exceptions for components that need host access, e.g. MetalLB speaker) |
| `disallow-latest-tag` | Enforce |
| `verify-image-signatures` | Audit — keyless cosign verification of first-party images; moves to Enforce once image signing is migrated to GitHub Actions |

## Observability

kube-prometheus-stack provides Prometheus and Alertmanager. Grafana runs under
the Grafana Operator, so dashboards and datasources are custom resources in
Git rather than state in a UI. Alerting rules cover etcd health, node memory pressure,
OOM kills, and NAS availability, and a speedtest exporter tracks internet
connectivity from inside the cluster. Silences are declarative through
`silence-operator`.

## Dependency updates

Renovate runs inside the cluster daily at 04:00 America/Chicago. It tracks
Helm charts, OCI artifacts, and container images across the Flux and
Kubernetes manifests and opens pull requests against this repository. Updates
are never merged automatically.

## Working on this repository

Tooling versions are pinned in [`mise.toml`](mise.toml). Every pull request to
`main` runs the [`validate`](.github/workflows/validate.yaml) workflow on a
GitHub-hosted runner with read-only permissions, no secrets, and no cluster
access:

| Check | Catches |
|---|---|
| Flux build | Renders every Flux Kustomization with `flux build ks --dry-run` (components, patches, substitutions) and validates the output with kubeconform |
| Namespace wiring | Broken namespace and app `kustomization.yaml` files, invalid Flux Kustomization fields |
| dependsOn graph | Dependencies on Kustomizations that do not exist, and dependency cycles |
| SOPS guard | Unencrypted `*.sops.*` files and plaintext Secrets anywhere else |
| yamllint | YAML syntax errors and duplicate keys |

Run the same checks locally:

```bash
mise exec -- .github/scripts/flux-build.sh
mise exec -- .github/scripts/namespace-build.sh
mise exec -- python3 .github/scripts/check-depends-on.py
mise exec -- .github/scripts/sops-guard.sh
yamllint -c .github/yamllint.yaml .
```

Conventions, schema-grounding rules, and the full validation checklist are in
[`AGENTS.md`](AGENTS.md).

## Known limitations

- **ReadWriteMany restores.** LINSTOR cannot currently create a ReadWriteMany
  volume from a snapshot (the NFS export volume conflicts with the restored
  volume's frozen block size). The one RWX volume — authentik's file storage —
  is therefore backed up without snapshots and restored manually rather than
  automatically.
- **Image signature verification** runs in Audit mode until first-party image
  builds move to GitHub Actions.
- **Validation coverage.** kubeconform skips four kinds (VolSync
  `ReplicationSource`/`ReplicationDestination`, `InfisicalStaticSecret`,
  `InfisicalAuth`) because the community schemas are older than the pinned
  CRDs, and HelmRelease values are not yet rendered against their charts.
  Next: schemas generated from the pinned CRDs, and Helm template rendering on
  pull requests.
