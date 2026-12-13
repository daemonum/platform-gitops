# platform-gitops — Agent Rules

GitOps repo for the **naberius** Talos cluster, reconciled by Flux Operator from `main`.

## 1. Layout
```
kubernetes/
  components/<name>/                 # Shared Kustomize components: authentik-client, cnpg, cnpg-restore, exportarr, forward-auth, volsync
  naberius-cluster/
    apps/                            # Flux sync root (FluxInstance sync.path)
      <namespace>/                   # namespace.yaml, grafana-folder.yaml, kustomization.yaml
        <app>/
          kustomization.yaml         # lists the *.ks.yaml files
          app.ks.yaml                # Flux Kustomization (also operator.ks.yaml, config.ks.yaml, exporter.ks.yaml ...)
          app/                       # oci-repository.yaml, helm-release.yaml, external-secret.yaml, ...
    bootstrap/                       # helmfile.yaml, crds/helmfile.yaml, templates/values.yaml.gotmpl
talos/naberius-cluster/              # nodes.yaml, patches/{common,controlplane}.yaml, patches/nodes/*.yaml, secrets.sops.yaml
.github/workflows/                   # talos-naberius-bootstrap, talos-naberius-reconcile, flux-naberius-bootstrap
.github/actions/render-talos-config/ # composite action used by the talos workflows
.secrets.sops.json                   # cluster-wide encrypted vars (versions, endpoints, keys)
```

### Conventions
- New app: add `<app>/` to the namespace `kustomization.yaml` `resources:`, then follow the sibling-app pattern (`app.ks.yaml` + `app/`).
- Flux Kustomization `spec.path` is repo-root relative: `./kubernetes/naberius-cluster/apps/<ns>/<app>/app`.
- Flux `spec.components` paths are relative to `spec.path`. From `apps/<ns>/<app>/app` it takes **five** levels: `./../../../../../components/<name>/`.
  Verify with `flux build ks ... --dry-run` (§6). A wrong depth fails only at reconcile time.
- `postBuild.substitute` provides `APP` and `NAMESPACE`. Components rely on `${APP}`/`${NAMESPACE}`, so keep both set.
- Helm charts come from `OCIRepository` (preferred) or `HelmRepository` + `HelmRelease` in `app/`.
- App secrets use `InfisicalStaticSecret` (`secrets.infisical.com/v1beta1`, in `external-secret.yaml`), not the deprecated v1alpha1 `InfisicalSecret` or ExternalSecrets Operator.
- An InfisicalStaticSecret sets no auth: it uses the default `InfisicalAuth`/`InfisicalConnection` in `security-system/infisical/auth/` (identity ID in `infisical-identity.sops.yaml`), applied by the `infisical-auth` Kustomization after the operator's CRDs exist. Apps that read secrets `dependsOn` `infisical-auth`. Each source sets `projectSlug: platform`, `environmentSlug: prod`, `secretPath`; templates use `engineVersion: v1` and `{{ .KEY.Value }}`, or `{{ (secretFrom "/path" "KEY").Value }}` to read a key from another source folder.

## 2. Secrets & SOPS
- `.sops.yaml` encrypts **any** `*.json` / `*.yaml` with a single age key. Only run `sops -e` on files that are meant to be secrets.
- Encrypted files must be named `*.sops.yaml` or `.secrets.sops.json`. Never write plaintext secrets anywhere, including commits, logs, and tool output.
- Read values with `mise exec -- sops -d <file>` only when strictly needed, and never echo the decrypted content back.
- Edit encrypted files in place with `mise exec -- sops <file>` or `sops set`. Never decrypt to a tracked path.
- Prefer Infisical (`InfisicalStaticSecret`) for app credentials. Use SOPS only for bootstrap/Talos material or secrets Infisical depends on.
- Versions in `.secrets.sops.json` (Talos, Kubernetes) must be full semver tags, e.g. `v1.14.7`.

## 3. Anti-Hallucination Schema Grounding
Never guess CRD fields, Helm values, Talos keys, or CLI flags. Verify first:
- Live CRDs: `mise exec -- kubectl explain <kind>.spec --recursive` (e.g. `helmrelease`, `kustomization.kustomize.toolkit.fluxcd.io`, `infisicalstaticsecret`).
- Helm values: `mise exec -- helm show values oci://<registry>/<chart> --version <ver>`.
- Talos config: `mise exec -- talosctl validate --mode metal --config <rendered.yaml>` (or the docs for the pinned version, 1.14.x).
- CLI flags: `mise exec -- <tool> <cmd> --help`.
- Repo patterns: copy from the nearest sibling app before writing anything new.

## 4. Tooling (mise.toml)
Pinned: `talosctl`, `sops`, `yq`, `kubectl`, `helm`, `helmfile`, `flux2`. Prefix commands with `mise exec --`.
There is no standalone `kustomize`, so use `kubectl kustomize`. `kubeconform` is not pinned, so run it via `mise x kubeconform@0.8.0 --`.
There is no OpenTofu/Terraform in this repo. If HCL is ever added: `tofu fmt -check && tofu validate && tflint`.

## 5. Hard Guardrails
- Read target files in one pass. Do not re-read files that have not changed.
- No imperative cluster mutations (`kubectl apply/delete/patch`, `flux reconcile --force`, `talosctl apply-config`, `helmfile sync`) unless explicitly instructed. Read-only `get/describe/logs/explain` is fine.
- Do not edit `.github/workflows/*` or `bootstrap/` unless asked. They run against the live cluster on a self-hosted runner.
- Never commit or push unless asked.

## 6. Mandatory Verification Before Done
Run these for every changed Kubernetes path (an app dir and its parent namespace dir):
```bash
kc() { mise x kubeconform@0.8.0 -- kubeconform -strict -summary -ignore-missing-schemas \
  -schema-location default \
  -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json'; }
A=kubernetes/naberius-cluster/apps/<ns>/<app>
mise exec -- kubectl kustomize $A/app | kc                                # app manifests
mise exec -- kubectl kustomize kubernetes/naberius-cluster/apps/<ns> | kc # *.ks.yaml wiring
mise exec -- flux build ks <app> --path $A/app --kustomization-file $A/app.ks.yaml --dry-run | kc  # components + substitution
```
- The `flux build` step is required whenever a `*.ks.yaml` has `components:` or you touch `kubernetes/components/`.
- Talos patches: render the patches, then run `talosctl validate`. CI renders them via `.github/actions/render-talos-config`.
- SOPS: `mise exec -- sops filestatus <file>` must report `{"encrypted":true}` for every `*.sops.*` file you touched.
- Report the commands you ran and their results. Do not claim success without output.
