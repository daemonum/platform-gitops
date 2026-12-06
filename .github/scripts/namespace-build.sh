#!/usr/bin/env bash
# Check 2: render each namespace directory (namespace.yaml, grafana folder and
# the *.ks.yaml wiring) with kubectl kustomize and validate it with kubeconform.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
source .github/scripts/lib.sh

out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
failed=0
count=0

for dir in "$APPS_DIR"/*/; do
  dir="${dir%/}"
  ns="$(basename "$dir")"
  if [[ ! -f "$dir/kustomization.yaml" ]]; then
    error "$dir: namespace directory has no kustomization.yaml"; failed=1; continue
  fi
  count=$((count + 1))
  if ! kubectl kustomize "$dir" 2>"$out/stderr" | drop_sops_docs >"$out/$ns.yaml"; then
    error "$dir: kubectl kustomize failed"
    sed 's/^/    /' "$out/stderr" >&2
    rm -f "$out/$ns.yaml"; failed=1; continue
  fi
  echo "rendered $dir"
done

rm -f "$out/stderr"
echo "kubectl kustomize: $count namespace directories"
[[ $count -gt 0 ]] || { error "no namespace directories found under $APPS_DIR"; exit 1; }

group "kubeconform (namespace wiring)"
kc "$out" || failed=1
endgroup

exit "$failed"
