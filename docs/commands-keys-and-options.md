---
title: Commands, keys and options
archetype: reference
---

# Commands, keys and options

## Commands

| Command | |
|---|---|
| `:Effective` | preview the profile under the cursor |
| `:Effective manifests`, `:Effective values` | open that view |
| `:Effective refresh` | refresh, allowing downloads |
| `:Effective close` | close the preview |

## Keys in the preview

| Key | |
|---|---|
| `<Tab>` | switch view |
| `p` | switch profile |
| `d` | diff against another profile |
| `o` | pick a resource |
| `<CR>` | open the template behind this resource |
| `r` | refresh |
| `R` | refresh, allowing downloads |
| `q` | close the preview or diff |
| `g?` | help |

The plugin sets no global key maps.

## Options

| Option | | Default |
|---|---|---|
| `width` | preview width, as a fraction of the split window | `0.5` |

Highlight groups: `EffectiveHeader`, `EffectiveWarn`, `EffectiveError`. The `User EffectiveRefreshed`
autocommand fires after each refresh.
