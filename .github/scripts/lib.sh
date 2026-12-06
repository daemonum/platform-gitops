# shellcheck shell=bash
# Shared helpers for the PR validation scripts. Source it; do not execute it.
# Tools (flux, kubectl, sops, yq) come from mise.toml; kubeconform is not pinned
# there, so it always runs through `mise x kubeconform@0.8.0`.

# shellcheck disable=SC2034 # used by the scripts that source this file
APPS_DIR="kubernetes/naberius-cluster/apps"

# Kinds whose community schemas (datreeio CRDs-catalog) are older than the
# controllers we run and reject valid specs:
#   ReplicationSource/ReplicationDestination: reject restic.moverVolumes.
#   InfisicalStaticSecret: v1beta1 schema predates operator chart 0.11.20.
#   InfisicalAuth: schema requires spec.infisicalConnectionRef; the 0.11.20
#     CRD requires only spec.method (the operator falls back to "default").
# Phase 2: validate them against JSON schemas generated from the pinned CRDs.
KUBECONFORM_SKIP="ReplicationSource,ReplicationDestination,InfisicalStaticSecret,InfisicalAuth"

kc() {
  mise x kubeconform@0.8.0 -- kubeconform -strict -summary -ignore-missing-schemas \
    -skip "$KUBECONFORM_SKIP" \
    -schema-location default \
    -schema-location 'https://raw.githubusercontent.com/datreeio/CRDs-catalog/main/{{.Group}}/{{.ResourceKind}}_{{.ResourceAPIVersion}}.json' \
    "$@"
}

# SOPS-encrypted manifests carry a top-level `sops:` key that strict schema
# validation rejects. Drop them; the SOPS guard checks those files instead.
drop_sops_docs() {
  yq ea 'select(has("sops") | not)' -
}

# Tracked files plus untracked files that are not ignored (CI sees only the
# former; locally this also covers files not yet added).
repo_files() {
  git ls-files -z --cached --others --exclude-standard | sort -zu
}

# GitHub Actions annotation when running in CI, plain text otherwise.
error() {
  if [[ -n "${GITHUB_ACTIONS:-}" ]]; then
    echo "::error::$*"
  else
    echo "ERROR: $*" >&2
  fi
}

group() {
  if [[ -n "${GITHUB_ACTIONS:-}" ]]; then echo "::group::$*"; else echo "== $*"; fi
}
endgroup() {
  if [[ -n "${GITHUB_ACTIONS:-}" ]]; then echo "::endgroup::"; fi
}
