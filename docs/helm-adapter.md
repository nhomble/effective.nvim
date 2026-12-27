---
title: Helm adapter
archetype: reference
---

# Helm adapter

| Key | Type | Default | |
|---|---|---|---|
| `profile` | string | required | unique in the file |
| `type` | `helm` | required | |
| `chart` | path | `.` | folder containing `Chart.yaml` |
| `release` | string | `release-name` | |
| `namespace` | string | `default` | |
| `values` | list of path or `chart:<dependency>/<path>` | `[]` | `--values`, lowest precedence first |
| `set` | list of `key=value` | `[]` | `--set` |
| `setString` | list of `key=value` | `[]` | `--set-string` |
| `kubeVersion` | string | Helm's | `--kube-version` |
| `apiVersions` | list of string | `[]` | `--api-versions` |

Paths are relative to the recipe. `<dependency>` is a name or alias from `Chart.yaml`.
