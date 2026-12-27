-- Gives yaml-language-server a schema for recipes: completion, hover and typo
-- checks, chosen for each document by its `type:`.
local M = {}

local attached = {}

---Installed adapters, plus any named in the buffer (their plugin may be lazy-loaded).
local function adapters(buf)
  local names, out = {}, {}
  for _, glob in ipairs({ "lua/effective/adapters/*.lua", "lua/effective/adapters/*/init.lua" }) do
    for _, path in ipairs(vim.api.nvim_get_runtime_file(glob, true)) do
      names[path:match("adapters/([%w_-]+)")] = true
    end
  end
  for _, line in ipairs(vim.api.nvim_buf_get_lines(buf, 0, -1, false)) do
    local name = line:match("^type:%s*[\"']?([%w_-]+)")
    if name then
      names[name] = true
    end
  end
  for name in pairs(names) do
    out[name] = require("effective").load_adapter(name)
  end
  return out
end

function M.build(buf)
  local kinds, rules = {}, {}
  for name, adapter in vim.spairs(adapters(buf)) do
    kinds[#kinds + 1] = name
    if adapter.schema then
      rules[#rules + 1] = {
        ["if"] = { required = { "type" }, properties = { type = { const = name } } },
        ["then"] = {
          properties = vim.tbl_extend("force", adapter.schema, { profile = true, type = true }),
          additionalProperties = false,
        },
      }
    end
  end
  return {
    type = "object",
    required = { "profile", "type" },
    properties = {
      profile = { type = { "string", "number" }, description = "Name of this profile. Unique in the file." },
      type = { enum = kinds, description = "Adapter that renders this profile." },
    },
    allOf = #rules > 0 and rules or nil,
  }
end

---vim.lsp.enable() skips buffers that are already open, and LSP plugins often
---load after the first file. Re-run Neovim's own attach step for this buffer
---until yamlls is there; it does nothing for servers already attached.
function M.ensure_server(buf, tries)
  tries = tries or 20
  if tries == 0 or not vim.api.nvim_buf_is_loaded(buf) or #vim.lsp.get_clients({ bufnr = buf, name = "yamlls" }) > 0 then
    return
  end
  if vim.fn.exists("#nvim.lsp.enable#FileType") == 1 then
    vim.api.nvim_exec_autocmds("FileType", { group = "nvim.lsp.enable", buffer = buf, modeline = false })
  end
  vim.defer_fn(function()
    M.ensure_server(buf, tries - 1)
  end, 250)
end

function M.attach(client, buf)
  if attached[client.id] then
    return
  end
  attached[client.id] = true
  local dir = vim.fn.stdpath("cache") .. "/effective.nvim"
  vim.fn.mkdir(dir, "p")
  -- Named by content: other Neovim instances may have other adapters.
  local json = vim.json.encode(M.build(buf))
  local path = ("%s/schema-%s.json"):format(dir, vim.fn.sha256(json):sub(1, 12))
  vim.fn.writefile({ json }, path)
  client.settings = vim.tbl_deep_extend("force", client.settings or {}, {
    yaml = { schemas = { [vim.uri_from_fname(path)] = { "effective.yml", "effective.yaml", "*.effective.yml", "*.effective.yaml" } } },
  })
  client:notify("workspace/didChangeConfiguration", { settings = client.settings })
end

return M
