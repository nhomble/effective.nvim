-- The `ctx` handed to an adapter's resolve(). Documented in docs/adapter-api.md.
local async = require("effective.async")

local M = {}

local TIMEOUT = 60 * 1000

function M.new(path, opts)
  local ctx = {
    path = path,
    dir = vim.fs.dirname(path),
    online = opts.online or false, -- true only when the user pressed R
    watched = {},
    warnings = {},
    fail = async.fail,
  }
  local tmp

  function ctx.watch(p)
    ctx.watched[#ctx.watched + 1] = p
    return p
  end

  function ctx.warn(msg)
    if not vim.tbl_contains(ctx.warnings, msg) then
      ctx.warnings[#ctx.warnings + 1] = msg
    end
  end

  function ctx.exists(p)
    return vim.uv.fs_stat(p) ~= nil
  end

  function ctx.read(p)
    local f, err = io.open(p, "rb")
    local s = f and f:read("*a")
    if f then
      f:close()
    end
    return s or async.fail("cannot read %s", err or p)
  end

  function ctx.write(p, text)
    local f = assert(io.open(p, "wb"))
    f:write(text)
    f:close()
  end

  ---Absolute path of something named in the recipe. Must exist; watched for changes.
  function ctx.file(rel)
    local p = vim.fs.normalize(rel)
    p = ctx.watch(vim.fs.normalize(vim.startswith(p, "/") and p or ctx.dir .. "/" .. p))
    if not ctx.exists(p) then
      async.fail("`%s`: not found", rel)
    end
    return p
  end

  ---Private directory, deleted when resolve() ends.
  function ctx.tmpdir()
    if not tmp then
      tmp = vim.fn.tempname()
      vim.fn.mkdir(tmp, "p", tonumber("700", 8))
    end
    return tmp
  end

  function ctx.cleanup()
    if tmp then
      vim.fn.delete(tmp, "rf")
    end
  end

  ---Run without blocking. Returns { code, stdout, stderr }.
  function ctx.system(cmd)
    if vim.fn.executable(cmd[1]) == 0 then
      async.fail("could not run `%s`. Is it installed and on PATH?", cmd[1])
    end
    local res = coroutine.yield(function(resume)
      vim.system(cmd, { text = true, cwd = ctx.dir, timeout = TIMEOUT }, vim.schedule_wrap(resume))
    end)
    if res.code == 124 then
      async.fail("`%s` took longer than %ds", cmd[1], TIMEOUT / 1000)
    end
    return res
  end

  ---Same, but returns stdout, and shows the command's own message if it fails.
  function ctx.run(cmd)
    local res = ctx.system(cmd)
    if res.code ~= 0 then
      local err = vim.trim(res.stderr)
      async.fail("%s", err ~= "" and err or ("%s: exit code %d"):format(cmd[1], res.code))
    end
    return res.stdout
  end

  ---Build one view so that its failure does not take down the others.
  function ctx.try(fn)
    local ok, view = pcall(fn)
    return ok and view or { error = async.message(view) }
  end

  function ctx.load(recipe, schema)
    ctx.recipe = recipe
    for key in pairs(recipe) do
      if key ~= "type" and key ~= "profile" and schema and not schema[key] then
        ctx.warn(("unknown recipe key `%s`"):format(key))
      end
    end
  end

  ---Recipe value as a string, or `default` when missing.
  function ctx.string(key, default)
    local v = ctx.recipe[key]
    if v == nil or v == vim.NIL then
      return default
    end
    return type(v) == "string" and v or async.fail("`%s` must be a single value", key)
  end

  ---Recipe value as a list of strings; empty when missing.
  function ctx.list(key)
    local v = ctx.recipe[key]
    if v == nil or v == vim.NIL then
      return {}
    end
    if type(v) ~= "table" or not vim.islist(v) then
      async.fail("`%s` must be a list", key)
    end
    for _, item in ipairs(v) do
      if type(item) ~= "string" then
        async.fail("`%s` must be a list of plain values", key)
      end
    end
    return v
  end

  return ctx
end

return M
