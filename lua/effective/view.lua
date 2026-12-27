-- Preview panes. Knows nothing about any tool: adapters return lines, and this
-- draws them. The adapter contract is documented in docs/adapter-api.md.
local async = require("effective.async")
local context = require("effective.context")

local M = {}
local ns = vim.api.nvim_create_namespace("effective")
local group = vim.api.nvim_create_augroup("effective", { clear = true })
local states = {} ---@type table<string, table>

vim.api.nvim_set_hl(0, "EffectiveHeader", { link = "Title", default = true })
vim.api.nvim_set_hl(0, "EffectiveWarn", { link = "DiagnosticWarn", default = true })
vim.api.nvim_set_hl(0, "EffectiveError", { link = "DiagnosticError", default = true })

local function real(path)
  return vim.uv.fs_realpath(path) or vim.fs.normalize(path)
end

function M.state_for(path, profile)
  local file = real(path)
  local key = file .. "#" .. profile.name
  if not states[key] then
    -- `path` keeps the name the user opened: a link's target may be named differently.
    states[key] = {
      key = key, file = file, path = path, profile = profile.name, line = profile.line, alone = profile.alone,
      adapter = profile.adapter, bufs = {}, watch = { file },
    }
  end
  return states[key]
end

---State of the current pane or, from a recipe, of the profile shown in this tab.
function M.current()
  local owner = vim.b.effective_key
  if owner then
    return states[owner]
  end
  local file = real(vim.api.nvim_buf_get_name(0))
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local state = states[vim.b[vim.api.nvim_win_get_buf(win)].effective_key or ""]
    if state and state.file == file then
      return state
    end
  end
end

local function windows(state)
  local wins = {}
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    if vim.b[vim.api.nvim_win_get_buf(win)].effective_key == state.key then
      wins[#wins + 1] = win
    end
  end
  return wins
end

local function source_window(state)
  local fallback
  for _, win in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
    local buf = vim.api.nvim_win_get_buf(win)
    if not vim.b[buf].effective_key and vim.api.nvim_win_get_config(win).relative == "" then
      if real(vim.api.nvim_buf_get_name(buf)) == state.file then
        return win
      end
      if vim.bo[buf].buftype == "" then
        fallback = fallback or win
      end
    end
  end
  return fallback
end

local function jump(state, target)
  if not target or not target.file then
    vim.notify("Effective: no source for this resource", vim.log.levels.INFO)
    return
  end
  local win = source_window(state)
  if win then
    vim.api.nvim_set_current_win(win)
  else
    vim.cmd("topleft vsplit")
  end
  vim.cmd("normal! m'")
  vim.cmd.edit(vim.fn.fnameescape(target.file))
  if target.readonly then
    vim.bo.readonly = true
    vim.bo.modifiable = false
  end
  if target.line then
    pcall(vim.api.nvim_win_set_cursor, 0, { target.line, 0 })
    vim.cmd("normal! zz")
  end
end

---The view under the cursor, and how many header lines are above its text.
local function current_view(state)
  local view = state.result and state.result.views[vim.b.effective_view]
  if view and view.lines then
    return view, vim.api.nvim_buf_line_count(0) - #view.lines
  end
end

local function on_enter(state)
  local view, header = current_view(state)
  local row, found = vim.api.nvim_win_get_cursor(0)[1] - 1 - (header or 0), nil
  if not view or row < 0 then
    return
  end
  for _, section in ipairs(view.sections or {}) do
    if section.row <= row then
      found = section
    end
  end
  jump(state, found and found.jump)
end

local function on_pick(state)
  local view, header = current_view(state)
  if not view or not view.sections or #view.sections == 0 then
    vim.notify("Effective: nothing to pick in this view", vim.log.levels.INFO)
    return
  end
  local win = vim.api.nvim_get_current_win()
  vim.ui.select(view.sections, {
    prompt = "Resource",
    format_item = function(s)
      return s.label
    end,
  }, function(choice)
    if choice and vim.api.nvim_win_is_valid(win) then
      vim.api.nvim_win_set_cursor(win, { choice.row + 1 + header, 0 })
      vim.api.nvim_win_call(win, function()
        vim.cmd("normal! zt")
      end)
    end
  end)
end

local function next_view(state, name)
  local views = state.adapter.views
  for i, v in ipairs(views) do
    if v == name then
      return views[i % #views + 1]
    end
  end
end

local function draw(state, name)
  local buf = state.bufs[name]
  if not (buf and vim.api.nvim_buf_is_valid(buf)) then
    return
  end
  local result = state.result
  local view = result and result.views[name]
  local tab = #state.adapter.views > 1 and ("<Tab> %s, "):format(next_view(state, name)) or ""
  local keys = tab .. (state.alone and "" or "p profile, d diff, ")
  local busy = state.running and "   refreshing..." or ""
  local head = { { ("%s: %s   %sg? help%s"):format(name, state.profile, keys, busy), "EffectiveHeader" } }
  for _, w in ipairs(result and result.warnings or {}) do
    head[#head + 1] = { "warning: " .. w, "EffectiveWarn" }
  end
  local body = {}
  if view and view.error then
    for line in vim.gsplit(vim.trim(view.error), "\n") do
      head[#head + 1] = { "error: " .. line, "EffectiveError" }
    end
  elseif view then
    body = view.lines
  end
  for _, h in ipairs(head) do
    h[1] = "# " .. h[1]
  end
  local lines = vim.tbl_map(function(h)
    return (h[1]:gsub("\n", " "))
  end, head)
  vim.list_extend(lines, body)

  local saved = {}
  for _, win in ipairs(vim.fn.win_findbuf(buf)) do
    saved[win] = vim.api.nvim_win_call(win, vim.fn.winsaveview)
  end
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  vim.bo[buf].modifiable = false
  for win, pos in pairs(saved) do
    vim.api.nvim_win_call(win, function()
      vim.fn.winrestview(pos)
    end)
  end

  vim.api.nvim_buf_clear_namespace(buf, ns, 0, -1)
  for i, h in ipairs(head) do
    vim.api.nvim_buf_set_extmark(buf, ns, i - 1, 0, { line_hl_group = h[2] })
  end
  if vim.t.effective_diff then
    vim.cmd("diffupdate")
  end
end

local function draw_all(state)
  for name in pairs(state.bufs) do
    draw(state, name)
  end
end

local function ensure_buf(state, name)
  local buf = state.bufs[name]
  if buf and vim.api.nvim_buf_is_valid(buf) then
    if vim.api.nvim_buf_is_loaded(buf) then
      return buf
    end
    -- :bdelete strips its options and keys; start over.
    vim.api.nvim_buf_delete(buf, { force = true })
  end
  buf = vim.api.nvim_create_buf(false, true)
  state.bufs[name] = buf
  vim.api.nvim_buf_set_name(buf, ("effective://%s/%s"):format(state.key, name))
  vim.b[buf].effective_key = state.key
  vim.b[buf].effective_view = name
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].modifiable = false

  -- Highlight without setting the filetype, which would attach language servers.
  if not pcall(vim.treesitter.start, buf, "yaml") then
    vim.bo[buf].syntax = "yaml"
  end

  local function in_diff()
    return vim.t.effective_diff ~= nil
  end
  local keys = {
    { "<Tab>", "switch view", function()
      (in_diff() and M.show_diff or function(n) M.open(state, n) end)(next_view(state, name))
    end },
    { "<CR>", "go to the template behind this resource", function() on_enter(state) end },
    { "o", "pick a resource", function() on_pick(state) end },
    { "p", "switch to another profile", function()
      M.pick_profile(state, "Profile", function(other) M.switch(state, other) end)
    end },
    { "d", "diff against another profile", function()
      M.pick_profile(state, "Diff against", function(other) M.diff(state, other) end)
    end },
    { "r", "refresh", function() M.refresh(state) end },
    { "R", "refresh, allowing downloads", function() M.refresh(state, { online = true }) end },
    { "q", "close", function()
      if in_diff() then
        M.close_diff()
      else
        M.close(state)
      end
    end },
  }
  local help = vim.tbl_map(function(k) return ("%-6s %s"):format(k[1], k[2]) end, keys)
  keys[#keys + 1] = { "g?", "help", function()
    vim.lsp.util.open_floating_preview(help, "", { border = "rounded", focus_id = "effective" })
  end }
  for _, k in ipairs(keys) do
    vim.keymap.set("n", k[1], k[3], { buffer = buf, nowait = true, desc = "Effective: " .. k[2] })
  end
  return buf
end

local function show(state, name, win)
  local buf = ensure_buf(state, name)
  vim.api.nvim_win_set_buf(win, buf)
  for opt, value in pairs({ wrap = false, number = false, relativenumber = false, signcolumn = "no", spell = false }) do
    vim.api.nvim_set_option_value(opt, value, { win = win, scope = "local" })
  end
  draw(state, name)
end

---Show one view, reusing the pane if it is already open. Focus stays put.
function M.open(state, name)
  local wins = windows(state)
  local cur = vim.api.nvim_get_current_win()
  local win = vim.tbl_contains(wins, cur) and cur or wins[1]
  name = name or (win and vim.b[vim.api.nvim_win_get_buf(win)].effective_view) or state.adapter.views[1]
  if not win then
    local width = math.floor(vim.api.nvim_win_get_width(cur) * require("effective").config.width)
    win = vim.api.nvim_open_win(0, false, { split = "right", win = cur, width = width })
  end
  show(state, name, win)
  M.ensure(state)
end

function M.ensure(state)
  if (not state.result or state.stale) and not state.running then
    M.refresh(state)
  end
end

function M.close(state)
  for _, win in ipairs(windows(state)) do
    if not pcall(vim.api.nvim_win_close, win, true) then
      vim.api.nvim_win_call(win, vim.cmd.enew) -- last window
    end
  end
  for _, buf in pairs(state.bufs) do
    pcall(vim.api.nvim_buf_delete, buf, { force = true })
  end
  states[state.key], state.running = nil, nil
end

local function visible(state)
  for _, buf in pairs(state.bufs) do
    if #vim.fn.win_findbuf(buf) > 0 then
      return true
    end
  end
end

---Choose another profile from the same file. With only one, take it.
function M.pick_profile(state, prompt, fn)
  if vim.t.effective_diff then
    return vim.notify("Effective: press q to leave the diff first", vim.log.levels.INFO)
  end
  local profiles, err = require("effective").profiles(state.path)
  if not profiles then
    return vim.notify("Effective: " .. err, vim.log.levels.WARN)
  end
  local others = {}
  for _, p in ipairs(profiles) do
    if p.name ~= state.profile then
      others[#others + 1] = p.name
    end
  end
  if #others == 0 then
    vim.notify("Effective: this file has no other profile", vim.log.levels.INFO)
  elseif #others == 1 then
    fn(others[1])
  else
    vim.ui.select(others, { prompt = prompt }, function(name)
      if name then
        fn(name)
      end
    end)
  end
end

---State for another profile, or nil after telling the user why not.
local function other_state(state, name)
  local profile, err = require("effective").profile(state.path, name)
  if not profile then
    vim.notify("Effective: " .. err, vim.log.levels.WARN)
    return nil
  end
  return M.state_for(state.path, profile)
end

---Show another profile in the panes of this one.
---@return table? state the new one
function M.switch(state, name)
  local new = other_state(state, name)
  if not new then
    return
  end
  local source = source_window(state)
  for _, win in ipairs(windows(state)) do
    local shown = vim.b[vim.api.nvim_win_get_buf(win)].effective_view
    show(new, vim.tbl_contains(new.adapter.views, shown) and shown or new.adapter.views[1], win)
  end
  -- Keep the recipe beside the pane in step, unless the user is moving in it.
  if source and source ~= vim.api.nvim_get_current_win() and real(vim.api.nvim_buf_get_name(vim.api.nvim_win_get_buf(source))) == state.file then
    pcall(vim.api.nvim_win_set_cursor, source, { new.line, 0 })
    vim.api.nvim_win_call(source, function()
      vim.cmd("normal! zt")
    end)
  end
  if not visible(state) then
    M.close(state)
  end
  M.ensure(new)
  return new
end

---The two states compared in this tab, if it is a diff tab.
function M.diff_states()
  local keys = vim.t.effective_diff
  return keys and vim.tbl_map(function(key)
    return states[key]
  end, keys)
end

function M.show_diff(name)
  local wins = vim.api.nvim_tabpage_list_wins(0)
  for i, state in ipairs(M.diff_states()) do
    vim.api.nvim_win_call(wins[i], function()
      vim.cmd("diffoff")
      show(state, name, wins[i])
      vim.cmd("diffthis")
    end)
  end
end

---Compare the current view of two profiles in a new tab.
function M.diff(state, against)
  local other = other_state(state, against)
  if not other then
    return
  end
  local name = vim.b.effective_view
  if other.adapter ~= state.adapter then
    return vim.notify("Effective: cannot diff two different types", vim.log.levels.WARN)
  end
  vim.cmd("tab split")
  vim.cmd("rightbelow vsplit")
  vim.t.effective_diff = { state.key, other.key }
  M.show_diff(name)
  M.ensure(state)
  M.ensure(other)
end

function M.close_diff()
  local compared = M.diff_states()
  vim.cmd("tabclose")
  for _, state in ipairs(compared) do
    if not visible(state) then
      M.close(state)
    end
  end
end

---Catch adapter mistakes here, with a clear message, rather than while drawing.
local function check(views, adapter)
  for _, name in ipairs(adapter.views) do
    local view = type(views) == "table" and views[name]
    if type(view) ~= "table" or not (view.error or view.lines) then
      async.fail("adapter view `%s` needs `lines` or `error`", name)
    end
    if type(view.lines) == "string" then
      view.lines = vim.split((view.lines:gsub("%s+$", "")), "\n")
    end
  end
  return views
end

function M.refresh(state, opts)
  local profile, problem = require("effective").profile(state.path, state.profile)
  if profile and profile.adapter ~= state.adapter then -- `type:` was edited
    local shown = #windows(state) > 0
    M.close(state)
    if shown then
      M.open(M.state_for(state.path, profile))
    end
    return
  end
  local ctx = context.new(state.path, opts or {})
  state.running, state.stale = ctx, false
  draw_all(state)
  async.run(function()
    if problem then
      async.fail(problem)
    end
    state.line, state.alone = profile.line, profile.alone
    ctx.load(profile.recipe, state.adapter.schema)
    return check(state.adapter.resolve(ctx), state.adapter)
  end, function(err, views)
    ctx.cleanup()
    if state.running ~= ctx then
      return -- superseded by a newer refresh, or closed
    end
    state.running = nil
    if err then
      views = {}
      for _, name in ipairs(state.adapter.views) do
        views[name] = { error = err }
      end
    end
    state.result = { views = views, warnings = ctx.warnings }
    state.watch = vim.tbl_map(real, ctx.watched)
    state.watch[#state.watch + 1] = state.file
    draw_all(state)
    vim.api.nvim_exec_autocmds("User", { pattern = "EffectiveRefreshed" })
  end)
end

vim.api.nvim_create_autocmd("BufWritePost", {
  group = group,
  callback = function(ev)
    local file = real(vim.api.nvim_buf_get_name(ev.buf))
    for _, state in pairs(states) do
      for _, w in ipairs(state.watch) do
        if file == w or vim.startswith(file, w .. "/") then
          if visible(state) then
            M.refresh(state)
          else
            state.stale = true -- refresh when it is next opened
          end
          break
        end
      end
    end
  end,
})

return M
