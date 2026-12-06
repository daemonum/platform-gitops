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
store it in the SOPS-encrypted Secret the operator's default `InfisicalAuth` reads
(the single place it lives; every InfisicalStaticSecret uses that auth):

```bash
mise exec -- sops set kubernetes/naberius-cluster/apps/security-system/infisical/operator/infisical-identity.sops.yaml \
  '["stringData"]["identityId"]' '"<identity-id>"'
```

## Secrets to create

Create these paths and case-sensitive keys in project `platform`, environment
`prod`:

Bootstrap order: the Cloudflare and Technitium keys first (they unblock certificates,
the gateway and DNS), then the rest.

- `/kubernetes/network-system/cert-manager`: `CLOUDFLARE_API_TOKEN`
- `/kubernetes/network-system/technitium`: `USERNAME`, `PASSWORD`
- `/kubernetes/volsync`: `RESTIC_PASSWORD` (one shared restic password for every app's VolSync backups; never change it once backups exist)
- `/kubernetes/rustfs`: `S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY` (RustFS, bucket `cnpg-backups`)
- `/kubernetes/security-system/authentik`: `SECRET_KEY`
- `/kubernetes/monitoring-system/grafana`: `ADMIN_PASSWORD`, `CLIENT_SECRET`
- `/kubernetes/download/sonarr`: `API_KEY`, `CLIENT_SECRET`
- `/kubernetes/download/radarr`: `API_KEY`, `CLIENT_SECRET`
- `/kubernetes/download/prowlarr`: `API_KEY`, `CLIENT_SECRET`
- `/kubernetes/flux-system/headlamp`: `CLIENT_SECRET`
- `/kubernetes/flux-system/renovate`: `RENOVATE_GITHUB_TOKEN` (exposed to Renovate as `RENOVATE_TOKEN`)
- `/kubernetes/default/glance`: `PLEX_URL`, `PLEX_TOKEN`, `SABNZBD_API_KEY`, `PROXMOX_URL`, `PROXMOX_TOKEN_ID`, `PROXMOX_TOKEN_SECRET` (the *arr API keys are read from the apps' own folders)
- `/kubernetes/foundry-system/foundry-vtt`: `FOUNDRY_ADMIN_KEY`, `FOUNDRY_LICENSE_KEY`, `FOUNDRY_RELEASE_URL`
- `/kubernetes/foundry-system/foundry-relay`: `ADMIN_EMAIL`, `ADMIN_PASSWORD`, `ADMIN_JWT_SECRET`, `CREDENTIALS_ENCRYPTION_KEY`
- `/kubernetes/foundry-system/foundry-mcp`: `FOUNDRY_MCP_BEARER_TOKEN`, `FOUNDRY_RELAY_API_KEY`, `GITLAB_DOCKER_CONFIG_JSON`

Once the identity ID and secrets exist, Flux reconciliation causes the
Infisical operator to create the Kubernetes Secrets consumed by each workload.
