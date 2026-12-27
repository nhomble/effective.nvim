local M = {}

M.config = {
  width = 0.5, -- preview width as a fraction of the window it splits
}

---plugin/effective.lua and schema.lua spell this rule as patterns of their own.
function M.is_recipe(path)
  return vim.fs.basename(path):match("^effective%.ya?ml$") ~= nil or path:match("%.effective%.ya?ml$") ~= nil
end

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", M.config, opts or {})
end

function M.load_adapter(kind)
  local mod = "effective.adapters." .. kind
  local ok, adapter = pcall(require, mod)
  if not ok then
    if tostring(adapter):find(("module '%s' not found"):format(mod), 1, true) then
      return nil, ("no adapter installed for `type: %s`"):format(kind)
    end
    return nil, ("adapter `%s` failed to load: %s"):format(kind, adapter)
  end
  if type(adapter) ~= "table" or type(adapter.resolve) ~= "function" or type(adapter.views) ~= "table" or #adapter.views == 0 then
    return nil, ("adapter `%s` must return { views = { ... }, resolve = function }"):format(kind)
  end
  return adapter
end

---Every profile in a recipe file: one per YAML document, in order.
---@return { name: string, first: integer, line: integer, recipe: table }[]? profiles, string? err
function M.profiles(path)
  local file = vim.fs.basename(path)
  if not M.is_recipe(path) then
    return nil, "open an effective.yml first"
  end
  local f = io.open(path, "r")
  if not f then
    return nil, ("save %s first"):format(file)
  end
  local docs, err = require("effective.yaml").documents(f:read("*a"), true)
  f:close()
  if not docs then
    return nil, ("%s %s"):format(file, err)
  elseif #docs == 0 then
    return nil, ("%s is empty"):format(file)
  end
  local out, seen = {}, {}
  for i, doc in ipairs(docs) do
    local name = not vim.islist(doc.value) and type(doc.value) == "table" and doc.value.profile
    if type(name) ~= "string" or name == "" then
      return nil, ("%s: document %d (line %d) needs a `profile:` name"):format(file, i, doc.content)
    elseif seen[name] then
      return nil, ("%s: profile `%s` is defined twice"):format(file, name)
    end
    seen[name] = true
    out[i] = { name = name, first = doc.first, line = doc.content, recipe = doc.value }
  end
  return out
end

---One profile with its adapter, chosen by `type:`. `type: helm` loads
---`effective.adapters.helm`, which any installed plugin can provide.
---@param want string|integer profile name, or a line inside its document
function M.profile(path, want)
  local profiles, err = M.profiles(path)
  if not profiles then
    return nil, err
  end
  local found
  for _, p in ipairs(profiles) do
    if p.name == want or (type(want) == "number" and (not found or p.first <= want)) then
      found = p
    end
  end
  if not found then
    return nil, ("no profile `%s` in %s"):format(want, vim.fs.basename(path))
  end
  local kind = found.recipe.type
  if type(kind) ~= "string" then
    return nil, ("profile `%s` needs a `type:`, e.g. `type: helm`"):format(found.name)
  end
  found.adapter, err = M.load_adapter(kind)
  found.alone = #profiles == 1
  return found.adapter and found, err
end

local function profile_at_cursor()
  return M.profile(vim.api.nvim_buf_get_name(0), vim.api.nvim_win_get_cursor(0)[1])
end

function M.subcommands()
  local state = require("effective.view").current()
  local adapter = state and state.adapter or (profile_at_cursor() or {}).adapter
  return vim.list_extend(vim.list_extend({}, adapter and adapter.views or {}), { "refresh", "close" })
end

function M.command(arg)
  local view = require("effective.view")
  local state = view.current()
  if arg == "close" then
    return state and view.close(state)
  end
  if not vim.b.effective_key then
    local profile, err = profile_at_cursor()
    if not profile then
      return vim.notify("Effective: " .. err, vim.log.levels.WARN)
    end
    if state and state.profile ~= profile.name then
      state = view.switch(state, profile.name)
    end
    state = state or view.state_for(vim.api.nvim_buf_get_name(0), profile)
  end
  if arg == "refresh" then
    view.refresh(state, { online = true })
  elseif arg == "" or vim.tbl_contains(state.adapter.views, arg) then
    view.open(state, arg ~= "" and arg or nil)
  else
    vim.notify("Effective: unknown view " .. arg, vim.log.levels.WARN)
  end
end

return M
