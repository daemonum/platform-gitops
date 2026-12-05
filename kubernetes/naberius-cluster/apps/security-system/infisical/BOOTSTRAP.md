# Infisical bootstrap

Infisical itself is bootstrapped by the SOPS-encrypted Kubernetes Secret at
`apps/security-system/infisical/app/infisical-secrets.sops.yaml`.

Application secrets are synchronized from Infisical with Kubernetes Auth.
No Infisical client ID or client secret is stored in Git.

## First login

Before DNS and certificates are available, access Infisical locally:

```bash
kubectl -n security-system port-forward service/infisical 8080:8080
```

Open `http://127.0.0.1:8080` and create the initial administrator account.

## Project and environment

Create:

- Project slug: `platform`
- Environment slug: `prod`

## Kubernetes Auth

The repository creates these Kubernetes objects:

- ServiceAccount: `security-system/infisical-auth`
- ClusterRoleBinding: `infisical-token-reviewer`
- Reviewer token Secret: `security-system/infisical-token-reviewer-token`

Get the reviewer JWT:

```bash
kubectl -n security-system get secret infisical-token-reviewer-token \
  -o jsonpath='{.data.token}' | base64 --decode
```

Get the Kubernetes CA certificate:

```bash
kubectl -n security-system get configmap kube-root-ca.crt \
  -o jsonpath='{.data.ca\.crt}'
```

In Infisical, create a Machine Identity using Kubernetes Auth and configure:

- Kubernetes API URL: `https://kubernetes.default.svc:443`
- Reviewer JWT: output of the reviewer-token command
- CA certificate: output of the ConfigMap command
- Allowed namespace: `security-system`
- Allowed ServiceAccount: `infisical-auth`

Grant the identity read access to the `platform` project. Copy its identity ID and
set it as the `identityId` in `kubernetes/components/infisical-auth/kustomization.yaml`
(the single place it lives; every InfisicalSecret in the build inherits it).

## Secrets to create

Create these paths and case-sensitive keys in project `platform`, environment
`prod`:

- `/kubernetes/network-system/cert-manager`: `CLOUDFLARE_API_TOKEN`
- `/kubernetes/network-system/technitium`: `USERNAME`, `PASSWORD`
- `/kubernetes/security-system/authentik`: `SECRET_KEY`
- `/kubernetes/monitoring-system/grafana`: `ADMIN_PASSWORD`, `CLIENT_SECRET`
- `/kubernetes/download/sonarr`: `API_KEY`, `CLIENT_SECRET`
- `/kubernetes/download/radarr`: `API_KEY`, `CLIENT_SECRET`
- `/kubernetes/download/prowlarr`: `API_KEY`, `CLIENT_SECRET`
- `/kubernetes/flux-system/headlamp`: `CLIENT_SECRET`

Once the identity ID and secrets exist, Flux reconciliation causes the
Infisical operator to create the Kubernetes Secrets consumed by each workload.
