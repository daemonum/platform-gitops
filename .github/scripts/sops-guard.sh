#!/usr/bin/env bash
# Check 4: SOPS guard. Needs no key: `sops filestatus` only inspects metadata.
#   a) every *.sops.{yaml,yml,json} file (incl. .secrets.sops.json) is encrypted;
#   b) no `kind: Secret` with data/stringData lives outside a *.sops.* file.
#      Data-less Secrets (e.g. service-account-token Secrets) are allowed.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
source .github/scripts/lib.sh

failed=0

is_sops_file() {
  case "$(basename "$1")" in
    .sops.yaml) return 1 ;; # the SOPS config itself
    *.sops.yaml | *.sops.yml | *.sops.json) return 0 ;;
    *) return 1 ;;
  esac
}

group "a) SOPS files are encrypted"
sops_count=0
while IFS= read -r -d '' f; do
  is_sops_file "$f" || continue
  sops_count=$((sops_count + 1))
  status="$(sops filestatus "$f" 2>&1)" || true
  if [[ "$status" == '{"encrypted":true}' ]]; then
    echo "encrypted  $f"
  else
    # Never print file contents here; filestatus output is metadata only, but
    # trim it to one line in case of parser errors quoting the input.
    error "$f: not SOPS-encrypted (sops filestatus: $(head -c 200 <<<"$status" | head -1))"
    failed=1
  fi
done < <(repo_files)
echo "$sops_count SOPS files checked"
endgroup

group "b) no plaintext Secrets outside *.sops.* files"
candidates=()
while IFS= read -r -d '' f; do
  is_sops_file "$f" && continue
  [[ "$(basename "$f")" == ".sops.yaml" ]] && continue
  case "$f" in *.yaml | *.yml | *.json) candidates+=("$f") ;; esac
done < <(repo_files)

# yq prints "file:doc-index: Secret <namespace>/<name>" for each offending
# document, never its values. Batched to keep the command line short.
offenders=""
for ((i = 0; i < ${#candidates[@]}; i += 200)); do
  if ! batch="$(yq ea '
      select(.kind == "Secret"
        and (((.data // {}) | length) > 0 or ((.stringData // {}) | length) > 0))
      | filename + ":" + (document_index | tostring) + ": Secret "
        + (.metadata.namespace // "-") + "/" + (.metadata.name // "<unnamed>")
      ' "${candidates[@]:i:200}" 2>&1)"; then
    error "yq failed to parse a YAML/JSON file: $(head -1 <<<"$batch")"
    failed=1
    continue
  fi
  offenders+="$batch"$'\n'
done
offenders="$(grep -v '^$' <<<"$offenders" || true)"
echo "${#candidates[@]} YAML/JSON files scanned"
if [[ -n "$offenders" ]]; then
  while IFS= read -r line; do
    error "$line has data/stringData outside a *.sops.* file: encrypt it (rename to *.sops.yaml) or use InfisicalStaticSecret"
  done <<<"$offenders"
  failed=1
fi
endgroup

exit "$failed"
