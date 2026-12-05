# platform-gitops

> The desired state of a bare-metal Kubernetes platform. Flux reconciles this
> repository into the cluster — nothing is applied by hand, and no pipeline
> holds cluster credentials.

A single Talos Linux cluster running 9 namespaces of platform services:
networking, storage, observability, identity, policy enforcement, and
databases. Every workload is declared here as a Flux `Kustomization` and a
Helm chart pulled from an OCI registry.

## How delivery works

```mermaid
flowchart LR
    GIT["Git — this repo"] -->|"sync, 1m interval"| FLUX["Flux<br/>source + kustomize<br/>+ helm controllers"]
    FLUX -->|reconcile| CLUSTER["Talos cluster"]
    OCI[("OCI registries<br/>ghcr / quay")] -->|"charts by digest"| FLUX
    KYV["Kyverno<br/>admission"] -.->|"blocks unsigned<br/>or unsafe pods"| CLUSTER
```

Flux pulls. CI does not push. There is no cluster kubeconfig in any pipeline,
which means a compromised CI runner cannot reach the cluster — the blast
radius of the delivery system is a git commit, not a `kubectl apply`.

Renovate runs inside the cluster every day at 04:00 America/Chicago. It scans
the Flux, Kubernetes, and Helmfile manifests and opens GitLab merge requests
for dependency updates. Updates are never merged automatically.

## Repository layout

```
bootstrap/          Day-0 helmfile: CNI + Flux. Run once, on an empty cluster.
talos/              Talos machine config (cluster: naberius) + node patches.
apps/
  <namespace>/
    <component>/
      kustomization.yaml     Wires the stages below
      app.ks.yaml            Flux Kustomization — stage 1
      app/                   OCIRepository + HelmRelease
      config.ks.yaml         Flux Kustomization — stage 2, dependsOn stage 1
      config/                CRs the operator from stage 1 now understands
components/         Reusable kustomize components (cnpg, cnpg-restore, volsync, ...)
```

Every component follows the same shape, so knowing one means knowing all of
them. The stage names vary by what the component actually is —
`app`/`config`, `operator`/`plugins`, `app`/`policies`,
`operator`/`instance` — but the pattern is identical: install the controller,
wait for it to be healthy, *then* apply the custom resources that depend on
its CRDs.

That ordering is enforced by Flux `dependsOn`, not by luck or retry loops.

## What runs here

| Namespace | Components |
|---|---|
| `kube-system` | Cilium (CNI + kube-proxy replacement), metrics-server, reloader |
| `network-system` | Envoy Gateway, MetalLB (L2), cert-manager |
| `storage-system` | Piraeus (LINSTOR), snapshot-controller, VolSync |
| `foundry-system` | Foundry VTT (LINSTOR game data, NFS assets), private MCP and relay |
| `security-system` | Infisical and Kyverno |
| `monitoring-system` | kube-prometheus-stack, Grafana operator + instance, silence-operator, and node / kube-state / blackbox / speedtest exporters |
| `database-system` | CloudNativePG (+ barman-cloud backup plugin), Dragonfly |
| `flux-system` | Flux Operator, Flux Instance, Headlamp |
| `download`, `default` | Application workloads |

## Key decisions

| Decision | Chose | Over | Why |
|---|---|---|---|
| Bootstrap order | Cilium first, via helmfile | Flux installs the CNI | No CNI means no pods, which means Flux itself cannot schedule. The CNI has to exist before the thing that manages it. Flux adopts the release afterwards. |
| Bootstrap values | helmfile reads the same `helm-release.yaml` Flux uses | A separate day-0 values file | One source of truth. Day-0 and steady-state cannot drift apart, because they are literally the same file. |
| Chart sources | `OCIRepository` everywhere | `HelmRepository` / index.yaml | Content-addressed, digest-pinned, no chart-index staleness, same auth path as images. |
| Flux distribution | Flux Operator | `flux bootstrap` | The Flux install is itself declarative and version-pinned, rather than the output of a one-time CLI run nobody can reproduce. |
| Secrets | SOPS with age for Infisical bootstrap; Infisical for applications | Plaintext Kubernetes Secrets | Only Infisical's own startup credentials are encrypted in git. The operator authenticates with Kubernetes Auth and synchronizes application secrets from Infisical. |
| Component structure | Two-stage `dependsOn` | One flat Kustomization | Operators and their CRs cannot be applied in the same pass — the CRDs do not exist yet. Splitting the stages makes that dependency explicit instead of relying on reconcile retries. |
| Policy | Kyverno, `Enforce` | `Audit`-only / none | An advisory policy that nothing enforces is documentation, not a control. |

## Supply chain

Kyverno runs four `ClusterPolicy` resources in `Enforce` mode — the admission
webhook rejects the request rather than logging it:

- **`verify-image-signatures`** — images under `registry.gitlab.com/daemonum/*`
  must carry a valid keyless cosign signature whose certificate identity
  matches this org's GitLab CI pipelines, verified against Fulcio and Rekor. This is
  the enforcement end of the signing performed in
  [`pipeline-delivery`](https://gitlab.com/daemonum/pipeline-delivery) — an
  unsigned image, or one signed by anything other than that workflow, cannot
  be admitted.
- **`disallow-privileged-containers`** — no privileged containers, including
  init and ephemeral containers.
- **`require-run-as-nonroot`** — `runAsNonRoot: true`, at pod or container level.
- **`disallow-latest-tag`** — every image needs an explicit, non-`latest` tag,
  so what is running is always traceable to a specific build.

## Observability

`kube-prometheus-stack` provides Prometheus and Alertmanager; Grafana is
managed by the Grafana Operator so dashboards are CRs in git rather than
clicked into a UI.

Alerting is not limited to the cluster. `PrometheusRule` definitions cover
etcd health, node conditions, OOM kills, and NAS availability, and dedicated
exporters also monitor external connectivity via blackbox and speedtest
probes. Silences are declarative too, via `silence-operator`, so a
maintenance window is a commit rather than a click that nobody remembers
making.

## Networking and access

Cilium provides the CNI and replaces kube-proxy. MetalLB provides dedicated
L2 addresses for private Envoy (`10.13.40.250`) and the public Foundry
gateway (`10.13.40.251`). Gateway API `HTTPRoute` resources route to services.
The Foundry deployment adds its public application route; see the
[deployment and rollback guide](apps/network-system/envoy-gateway/PUBLIC_GATEWAY.md)
for validation status and the separate DNS/router steps.
Foundry storage, required secrets, policy boundaries, and rollout checks are
documented in the [Foundry deployment guide](apps/foundry-system/foundry-vtt/README.md).

cert-manager issues certificates from Let's Encrypt using a DNS-01 solver
against Cloudflare. The Infisical operator synchronizes its API token into a
Kubernetes Secret.

## Secrets

Bootstrap Secrets are encrypted with SOPS and age. Flux's
`kustomize-controller` decrypts them in memory using the `sops-age` Secret in
`flux-system`. Plaintext secret values must never be committed. Infisical is
available for application secrets after the platform is running.

Renovate reads `RENOVATE_TOKEN` from the Infisical project `platform`,
environment `prod`, path `/kubernetes/flux-system/renovate`. It accepts a
GitLab personal, project, or group access token with the `api` scope. The
token's identity needs Developer access to `daemonum/platform-gitops` so it
can create branches and merge requests.

## Bootstrapping a cluster

Day 0, on an empty Talos cluster:

```bash
helmfile --file bootstrap/helmfile.yaml apply
```

That installs Cilium, then the Flux Operator, then a Flux Instance. From that
point the cluster reconciles `apps/` from git on a 1-minute interval and
nothing further is applied by hand.

## Related repositories

| Repository | Role |
|---|---|
| [`terraform-proxmox`](https://gitlab.com/daemonum/terraform-proxmox) | Provisions the VMs this cluster runs on |
| [`ansible-platform`](https://gitlab.com/daemonum/ansible-platform) | OS configuration and cluster bootstrap |
| [`pipeline-delivery`](https://gitlab.com/daemonum/pipeline-delivery) | Builds, signs, and publishes images — the identity Kyverno verifies here |
| [`terraform-azure`](https://gitlab.com/daemonum/terraform-azure) | The same platform patterns applied to AKS |
