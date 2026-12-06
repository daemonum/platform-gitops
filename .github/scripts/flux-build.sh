#!/usr/bin/env bash
# Check 1: render every Flux Kustomization the way kustomize-controller does
# (`flux build ks --dry-run`: components, patches, postBuild substitution) and
# validate the result with kubeconform. Needs no cluster and no SOPS key.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
source .github/scripts/lib.sh

out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
failed=0
count=0

while IFS= read -r -d '' file; do
  dir_ns="$(cut -d/ -f4 <<<"$file")" # apps/<ns>/<app>/x.ks.yaml
  # One TSV row per Flux Kustomization document in the file (yq e: per document).
  rows="$(yq e -o=tsv '
    select(.kind == "Kustomization" and (.apiVersion // "" | test("^kustomize\.toolkit\.fluxcd\.io/")))
    | [.metadata.name // "", .metadata.namespace // "flux-system", .spec.path // ""]' "$file")" || {
    error "$file: cannot parse YAML"; failed=1; continue
  }
  [[ -z "$rows" ]] && continue

  while IFS=$'\t' read -r name ns path; do
    count=$((count + 1))
    if [[ -z "$name" || -z "$path" ]]; then
      error "$file: Kustomization '${name:-<unnamed>}' has no metadata.name or spec.path"; failed=1; continue
    fi
    path="${path#./}"
    if [[ ! -d "$path" ]]; then
      error "$file: Kustomization '$name' spec.path '$path' does not exist (must be repo-root relative)"; failed=1; continue
    fi

    rendered="$out/${dir_ns}__${name}.yaml"
    if ! flux build ks "$name" --namespace="$ns" --path "$path" \
        --kustomization-file "$file" --dry-run 2>"$out/stderr" \
        | drop_sops_docs >"$rendered"; then
      error "$file: flux build of Kustomization '$name' failed"
      sed 's/^/    /' "$out/stderr" >&2
      rm -f "$rendered"; failed=1; continue
    fi
    # Deprecation warnings (e.g. patchesStrategicMerge) are not failures.
    echo "rendered $dir_ns/$name ($path)"
    grep -v '^$' "$out/stderr" | sed 's/^/    /' || true
  done <<<"$rows"
done < <(find "$APPS_DIR" -name '*.ks.yaml' -print0 | sort -z)

rm -f "$out/stderr"
echo "flux build: $count Kustomizations"
[[ $count -gt 0 ]] || { error "no Flux Kustomizations found under $APPS_DIR"; exit 1; }

group "kubeconform (rendered Kustomizations)"
kc "$out" || failed=1
endgroup

exit "$failed"
