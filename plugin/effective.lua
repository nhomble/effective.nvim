if vim.g.loaded_effective then
  return
end
vim.g.loaded_effective = true

-- effective.yml, or <name>.effective.yml. Plain YAML, even inside a chart, where
-- Helm plugins would claim it as a template.
vim.filetype.add({
  pattern = {
    [".*[/.]effective%.ya?ml"] = { "yaml", { priority = 100 } },
  },
})

local group = vim.api.nvim_create_augroup("effective_schema", { clear = true })
vim.api.nvim_create_autocmd("FileType", {
  group = group,
  pattern = "yaml",
  callback = function(ev)
    if require("effective").is_recipe(vim.api.nvim_buf_get_name(ev.buf)) then
      vim.schedule(function()
        require("effective.schema").ensure_server(ev.buf)
      end)
    end
  end,
})
vim.api.nvim_create_autocmd("LspAttach", {
  group = group,
  callback = function(ev)
    local client = vim.lsp.get_client_by_id(ev.data.client_id)
    if client and client.name == "yamlls" and require("effective").is_recipe(vim.api.nvim_buf_get_name(ev.buf)) then
      require("effective.schema").attach(client, ev.buf)
    end
  end,
})

vim.api.nvim_create_user_command("Effective", function(o)
  require("effective").command(o.args)
end, {
  nargs = "?",
  desc = "Preview the effective config for this recipe",
  complete = function(lead)
    return vim.tbl_filter(function(s)
      return vim.startswith(s, lead)
    end, require("effective").subcommands())
  end,
})
