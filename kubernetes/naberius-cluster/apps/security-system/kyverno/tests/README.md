# Kyverno CEL policy tests

Run from the repo root:

```bash
mise x kyverno@1.19.1 -- kyverno test kubernetes/naberius-cluster/apps/security-system/kyverno/tests
```

The image signature policy (`ivpol-verify-image-signatures.yaml`) is not covered
here because verifying signatures requires network access to the registry and
Rekor. CI does not run these tests.
