# effective.nvim

See what each environment of your Helm chart really deploys.

The layers behind "prod" (platform values inside a packaged chart, your own files, a few `--set` flags)
usually live in a pipeline. Write them down once per profile, then preview, switch and diff in Neovim.

## Install

```lua
{ "nhomble/effective.nvim", opts = {} }
```

Do not lazy-load it: startup only registers two hooks and a command. Needs Neovim 0.11+, `helm`, `tar`, and the treesitter `yaml` parser (`:TSInstall yaml`).

## Use

Describe each environment as a YAML document in `effective.yml`:

```yaml
profile: dev
type: helm
chart: .
values:                             # lowest precedence first
  - chart:service/values/dev.yaml   # from inside a packaged dependency
  - values/dev.yaml
---
profile: prod
type: helm
chart: .
values:
  - chart:service/values/prod.yaml
  - values/prod.yaml
```

Run `:Effective` in a profile. In the preview, `p` switches profile, `d` diffs, `g?` shows all keys.

With `yaml-language-server` (`yamlls`) running, recipes get completion, hover and typo checks for their `type`.

Early version: downloading a missing chart from a registry (`R`) has not been tested against a real one yet.

## Docs

- [Helm adapter](docs/helm-adapter.md)
- [Commands, keys and options](docs/commands-keys-and-options.md)
- [Add an adapter](docs/add-an-adapter.md)
- [Adapter API](docs/adapter-api.md)

## License

[MIT](LICENSE)
