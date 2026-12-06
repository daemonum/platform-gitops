#!/usr/bin/env python3
"""Check 3: the Flux Kustomization dependsOn graph.

Every Flux Kustomization is collected from the rendered namespace directories
(`kubectl kustomize apps/<ns>`), so its namespace is the one Flux applies
(the namespace kustomization.yaml overrides metadata.namespace). Fails if:
  * a dependsOn entry names a Kustomization that does not exist,
  * the graph has a cycle (including a self-dependency),
  * two Kustomizations share a namespace/name.
A *.ks.yaml document that is not wired into its namespace kustomization.yaml
(an app commented out on purpose) is only a warning: Flux never applies it, so
it is not part of the graph, and depending on it is an unresolved dependsOn.
Standard library only; YAML is parsed by yq (pinned in mise.toml).
"""
import json
import os
import subprocess
import sys
from pathlib import Path

APPS_DIR = Path("kubernetes/naberius-cluster/apps")
FLUX_API = "kustomize.toolkit.fluxcd.io/"
IN_CI = bool(os.environ.get("GITHUB_ACTIONS"))
errors = []


def error(msg):
    errors.append(msg)
    # Workflow commands are read from stdout.
    print(f"::error::{msg}", flush=True) if IN_CI else print(f"ERROR: {msg}", file=sys.stderr)


def yq_docs(data):
    """Parse multi-document YAML into a list of dicts via yq."""
    res = subprocess.run(
        ["yq", "ea", "-o=json", "-I=0", "."],
        input=data, capture_output=True, text=True, check=True,
    )
    return [json.loads(line) for line in res.stdout.splitlines() if line.strip()]


def warning(msg):
    print(f"::warning::{msg}", flush=True) if IN_CI else print(f"WARNING: {msg}", file=sys.stderr)


def is_flux_ks(doc):
    return (isinstance(doc, dict) and doc.get("kind") == "Kustomization"
            and str(doc.get("apiVersion", "")).startswith(FLUX_API))


def main():
    os.chdir(subprocess.run(["git", "rev-parse", "--show-toplevel"],
                            capture_output=True, text=True, check=True).stdout.strip())

    # namespace/name -> {"deps": [namespace/name, ...], "where": str}
    nodes = {}
    for ns_dir in sorted(p for p in APPS_DIR.iterdir() if p.is_dir()):
        res = subprocess.run(["kubectl", "kustomize", str(ns_dir)], capture_output=True, text=True)
        if res.returncode != 0:
            error(f"{ns_dir}: kubectl kustomize failed: {res.stderr.strip()}")
            continue
        for doc in filter(is_flux_ks, yq_docs(res.stdout)):
            meta = doc.get("metadata") or {}
            name = meta.get("name")
            ns = meta.get("namespace") or ns_dir.name
            key = f"{ns}/{name}"
            if key in nodes:
                error(f"duplicate Flux Kustomization {key} (in {ns_dir} and {nodes[key]['where']})")
                continue
            deps = []
            for dep in (doc.get("spec") or {}).get("dependsOn") or []:
                if not isinstance(dep, dict) or not dep.get("name"):
                    error(f"{key}: malformed dependsOn entry {dep!r}")
                    continue
                # Flux defaults dependsOn.namespace to the dependent's namespace.
                deps.append(f"{dep.get('namespace') or ns}/{dep['name']}")
            nodes[key] = {"deps": deps, "where": str(ns_dir)}

    if not nodes:
        error(f"no Flux Kustomizations found under {APPS_DIR}")
        return 1

    # Report *.ks.yaml documents that never reach Flux through their namespace directory.
    for ks_file in sorted(APPS_DIR.glob("*/**/*.ks.yaml")):
        ns = ks_file.relative_to(APPS_DIR).parts[0]
        for doc in filter(is_flux_ks, yq_docs(ks_file.read_text())):
            key = f"{ns}/{(doc.get('metadata') or {}).get('name')}"
            if key not in nodes:
                warning(f"{ks_file}: Kustomization {key} is not included by {APPS_DIR / ns}/kustomization.yaml "
                        f"(disabled, so Flux will not apply it)")

    for key, node in sorted(nodes.items()):
        for dep in node["deps"]:
            if dep not in nodes:
                error(f"{key} ({node['where']}): dependsOn {dep} does not exist")

    # Cycle detection: iterative DFS with white/grey/black colouring.
    WHITE, GREY, BLACK = 0, 1, 2
    color = dict.fromkeys(nodes, WHITE)
    reported = set()
    for root in sorted(nodes):
        if color[root] != WHITE:
            continue
        stack = [(root, iter(nodes[root]["deps"]))]
        path = [root]
        color[root] = GREY
        while stack:
            current, it = stack[-1]
            nxt = next(it, None)
            if nxt is None:
                color[current] = BLACK
                stack.pop()
                path.pop()
            elif nxt not in nodes:
                continue  # already reported as unresolved
            elif color[nxt] == GREY:
                cycle = path[path.index(nxt):] + [nxt]
                sig = frozenset(cycle)
                if sig not in reported:
                    reported.add(sig)
                    error("dependsOn cycle: " + " -> ".join(cycle))
            elif color[nxt] == WHITE:
                color[nxt] = GREY
                stack.append((nxt, iter(nodes[nxt]["deps"])))
                path.append(nxt)

    edges = sum(len(n["deps"]) for n in nodes.values())
    print(f"dependsOn graph: {len(nodes)} Kustomizations, {edges} edges, {len(errors)} error(s)")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
