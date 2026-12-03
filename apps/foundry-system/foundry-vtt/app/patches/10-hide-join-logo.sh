# Sourced by Felddy after extracting Foundry, before starting the server.
# Keep the rule outside Foundry's cascade layers so it overrides the theme.
(
  set -eu
  stylesheet=/home/node/resources/app/public/css/foundry2.css
  marker='/* platform-gitops: hide join-page dice */'
  if ! grep -Fq "$marker" "$stylesheet"; then
    cat >> "$stylesheet" <<'CSS'

/* platform-gitops: hide join-page dice */
body.join #main-header {
  background: none;
}
CSS
  fi
)
