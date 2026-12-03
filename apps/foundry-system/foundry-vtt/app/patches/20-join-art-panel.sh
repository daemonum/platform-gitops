# Sourced by Felddy after extracting Foundry, before starting the server.
(
  set -eu
  stylesheet=/home/node/resources/app/public/css/foundry2.css
  marker='/* platform-gitops: full-page join background */'
  if ! grep -Fq "$marker" "$stylesheet"; then
    cat >> "$stylesheet" <<'CSS'

/* platform-gitops: full-page join background */
body.join {
  background: url("/assets/scenes/main/background2.png") center / cover fixed no-repeat;
}
CSS
  fi
)
