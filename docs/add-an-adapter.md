---
title: Add an adapter
archetype: how-to
---

# Add an adapter

Create `lua/effective/adapters/<type>.lua` in your own plugin. Any installed plugin works; nothing needs
registering. This one adds `type: compose`:

```lua
return {
  views = { "config" },
  schema = {
    files = { type = "array" },
    envFiles = { type = "array" },
    profiles = { type = "array" },
  },
  resolve = function(ctx)
    local cmd = { "docker", "compose" }
    for _, f in ipairs(ctx.list("files")) do
      vim.list_extend(cmd, { "-f", ctx.file(f) })
    end
    for _, f in ipairs(ctx.list("envFiles")) do
      vim.list_extend(cmd, { "--env-file", ctx.file(f) })
    end
    for _, p in ipairs(ctx.list("profiles")) do
      vim.list_extend(cmd, { "--profile", p })
    end
    ctx.watch(ctx.dir) -- .env, and files pulled in by include/extends
    cmd[#cmd + 1] = "config"
    return { config = { lines = ctx.run(cmd) } }
  end,
}
```

For a tool that renders Kubernetes YAML, return `require("effective.manifests").view(text)` as the view to
get the resource picker. See the [adapter API](adapter-api.md).
