---
title: Adapter API
archetype: reference
---

# Adapter API

A module `effective.adapters.<type>` returning:

| Field | |
|---|---|
| `views` | pane names, in `<Tab>` order |
| `schema` | accepted recipe keys, each with its JSON Schema; others show a warning |
| `resolve(ctx)` | returns `{ [view] = { lines = text } }`, or `{ error = message }` for a view |

A view may add `sections`, a list of `{ row, label, jump = { file, line, readonly } }` with 0-based rows, for
`o` and `<CR>`.

| `ctx` | |
|---|---|
| `string(key, default)`, `list(key)` | read the recipe |
| `file(path)` | absolute path; must exist; watched |
| `watch(path)` | refresh when this file, or anything in this folder, is saved |
| `run(cmd)` | stdout; stops with the tool's own message on failure |
| `system(cmd)` | `{ code, stdout, stderr }` |
| `fail(fmt, ...)`, `warn(msg)` | stop with an error; show a warning |
| `try(fn)` | build one view so that its failure does not affect the others |
| `tmpdir()` | folder deleted after `resolve` |
| `online` | true when the user allowed downloads |
| `path`, `dir`, `recipe` | the recipe's path, folder and parsed keys |
| `read(path)`, `write(path, text)`, `exists(path)` | files |

Commands run in the recipe's folder, without blocking, for at most 60 seconds.
