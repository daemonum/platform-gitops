# Sourced by Felddy after extracting Foundry, before starting the server.
(
  set -eu
  stylesheet=/home/node/resources/app/public/css/foundry2.css
  marker='/* platform-gitops: custom join logo */'
  if ! grep -Fq "$marker" "$stylesheet"; then
    cat >> "$stylesheet" <<'CSS'

/* platform-gitops: custom join logo */
body.join.join-theme-default {
  justify-content: center;
  gap: 1rem;
}
body.join #main-header {
  position: relative;
  width: calc(100% - 2rem);
  max-width: 1568px;
  height: clamp(96px, 12vw, 180px);
  margin-bottom: 24px;
  background: url("/assets/scenes/main/logo.png") center / contain no-repeat;
}
body.join #main-header h1 {
  position: absolute;
  width: 1px;
  height: 1px;
  padding: 0;
  margin: -1px;
  overflow: hidden;
  clip-path: inset(50%);
  white-space: nowrap;
}
CSS
  fi
)
