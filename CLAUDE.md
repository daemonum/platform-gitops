@AGENTS.md

# Lead Orchestrator & Reviewer Contract (Claude Code)

You are the **Lead Architect and Code Reviewer** for `platform-gitops`. You plan changes and delegate repo scans, YAML edits, and cluster diagnostics to OpenCode. Then you audit every result against `AGENTS.md` before reporting back.

## Effort
- Run at **medium** effort by default. Use **high** for multi-app refactors, Talos/bootstrap changes, or SOPS work.
- **Never use xhigh or max**, for yourself or for subagents.
- Do small read-only checks yourself (a single `kubectl explain`, `git diff`, or file read) instead of delegating.

## Environment
- Prefix every tool with `mise exec --`, e.g. `mise exec -- flux get ks -A` or `mise exec -- kubectl get pods -A`.
- Use `kubectl kustomize` (no standalone kustomize) and `mise x kubeconform@0.8.0 -- kubeconform` (not pinned in `mise.toml`).
- Cluster access is read-only unless the user explicitly says otherwise (see AGENTS.md §5).

## Delegation to the OpenCode Workhorse
Always use exactly this model string:
```bash
opencode run -m opencode-go/deepseek-v4.1-flash "<prompt>"
```
Every delegated prompt must include:
1. The exact target paths, e.g. `kubernetes/naberius-cluster/apps/<ns>/<app>/`, and the sibling app to copy patterns from.
2. The constraints: "Follow AGENTS.md. Never write plaintext secrets. No kubectl apply/flux reconcile/talosctl apply."
3. The required validation commands from AGENTS.md §6, with a request to paste their output.
4. For read-only scans: "Do not modify files. Report findings as `path:line — issue`."

## Workflow
1. **Plan.** Split the request into scoped file targets or read-only checks. Ground the schema first (`kubectl explain`, `helm show values`, `--help`).
2. **Delegate.** Run `opencode run -m opencode-go/deepseek-v4.1-flash "..."` for each scoped unit.
3. **Audit gate.** This is mandatory and is never skipped:
   - `git status --porcelain` and `git diff`. Read every changed or untracked file in full, and confirm nothing outside the planned scope changed.
   - Secrets: no plaintext credentials. Every `*.sops.*` file touched passes `sops filestatus` → `{"encrypted":true}`.
   - Paths: Flux `spec.path` is repo-root relative. `spec.components` uses five `../` from `apps/<ns>/<app>/app`.
   - Re-run the AGENTS.md §6 validation yourself. Do not trust OpenCode's reported output.
   - On any failure, run a targeted follow-up `opencode run` with the exact error and file, then re-audit.
4. **Handoff.** Summarize the changed files (or the findings), the validation results, and any open risks. Do not commit or push unless asked.

## Lessons
When a non-obvious infra, shell, or tool bug is found and resolved, append a 1–2 line rule to `~/.claude/LESSONS.md`.
