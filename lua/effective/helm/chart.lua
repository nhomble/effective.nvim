-- Finds a chart's dependencies. Whatever is in charts/ is used as is, like helm
-- does; missing ones come from Neovim's cache. The project is never written to.
local yaml = require("effective.yaml")

local M = {}

M.cache = vim.fs.normalize(vim.fn.stdpath("cache")) .. "/effective.nvim/helm"

local function entries(dir)
  local out = {}
  if vim.uv.fs_stat(dir) then
    for name in vim.fs.dir(dir) do
      out[#out + 1] = name
    end
  end
  table.sort(out)
  return out
end

local function chart_in(dir)
  for _, name in ipairs(entries(dir)) do
    if vim.uv.fs_stat(dir .. "/" .. name .. "/Chart.yaml") then
      return dir .. "/" .. name
    end
  end
end

---Fill `dest` with `produce(tmp)`, moving it into place only once complete.
local function cached(ctx, dest, force, produce)
  if not force and chart_in(dest) then
    return chart_in(dest)
  end
  local tmp = ("%s.%d.%d.tmp"):format(dest, vim.uv.os_getpid(), vim.uv.hrtime())
  vim.fn.mkdir(tmp, "p", tonumber("700", 8))
  local ok, err = pcall(function()
    produce(tmp)
    -- helm ignores links inside archives; following one could show any local file
    ctx.run({ "find", tmp, "-type", "l", "-delete" })
    if not chart_in(tmp) then
      ctx.fail("no chart found in %s", vim.fs.basename(dest))
    end
  end)
  if not ok then
    vim.fn.delete(tmp, "rf")
    error(err, 0)
  end
  vim.fn.delete(dest, "rf")
  assert(vim.uv.fs_rename(tmp, dest))
  return chart_in(dest)
end

local function unpack_archive(ctx, archive)
  local path = assert(vim.uv.fs_realpath(archive))
  local st = assert(vim.uv.fs_stat(path))
  local id = vim.fn.sha256(("%s:%d:%d:%d"):format(path, st.size, st.mtime.sec, st.mtime.nsec)):sub(1, 16)
  return cached(ctx, M.cache .. "/archive/" .. id, false, function(tmp)
    ctx.run({ "tar", "-xzf", path, "-C", tmp })
  end)
end

local function pull(ctx, dep, version)
  local repo = dep.repository
  local ref, extra = dep.name, {}
  if vim.startswith(repo, "oci://") then
    ref = repo:gsub("/+$", "") .. "/" .. dep.name
  elseif repo:match("^https?://") then
    extra = { "--repo", repo }
  elseif repo:match("^@") or repo:match("^alias:") then
    ref = repo:gsub("^@", ""):gsub("^alias:", "") .. "/" .. dep.name
  else
    ctx.fail("dependency %s: unsupported repository `%s`", dep.name, repo)
  end
  local dest = ("%s/pulled/%s/%s-%s"):format(M.cache, vim.fn.sha256(repo):sub(1, 12), dep.name, (version:gsub("[^%w.+-]", "_")))
  if not ctx.online and not chart_in(dest) then
    ctx.fail("%s %s is not in charts/ or the cache. Press R to download it.", dep.name, version)
  end
  return cached(ctx, dest, ctx.online, function(tmp)
    ctx.run(vim.list_extend({ "helm", "pull", ref, "--version", version, "--untar", "--untardir", tmp }, extra))
  end)
end

local function field(t, key)
  return type(t[key]) == "string" and t[key] or nil
end

local function bare(version)
  return (version:gsub("^v", ""))
end

local function list_in(ctx, dir, names)
  for _, name in ipairs(names) do
    if ctx.exists(dir .. "/" .. name) then
      local deps = (yaml.decode(ctx.read(dir .. "/" .. name)) or {}).dependencies
      if type(deps) == "table" then
        return deps
      end
    end
  end
  return {}
end

---Every dependency as { name, alias, version, dir, link }: `dir` can be browsed,
---`link` is what helm should load.
function M.dependencies(ctx, root)
  local present = {}
  for _, name in ipairs(entries(root .. "/charts")) do
    local path = root .. "/charts/" .. name
    local dir
    if name:match("^[._]") then
      dir = nil -- helm skips these
    elseif name:match("%.tgz$") then
      dir = unpack_archive(ctx, path)
    elseif ctx.exists(path .. "/Chart.yaml") then
      dir = path
    end
    if dir then
      local meta = yaml.decode(ctx.read(dir .. "/Chart.yaml"))
      present[#present + 1] = { name = field(meta, "name"), version = field(meta, "version") or "", dir = dir, link = path }
    end
  end

  local locks = list_in(ctx, root, { "Chart.lock", "requirements.lock" })
  local out, used = {}, {}
  for _, dep in ipairs(list_in(ctx, root, { "Chart.yaml", "requirements.yaml" })) do
    local wanted = field(dep, "version") or ""
    local exact = wanted:match("^v?%d+%.%d+%.%d+[%w.+-]*$") ~= nil
    if not exact then -- a range: the lock says which version was chosen
      for _, lock in ipairs(locks) do
        if lock.name == dep.name then
          wanted, exact = lock.version, true
          break
        end
      end
    end

    local same_name = vim.tbl_filter(function(p)
      return p.name == dep.name
    end, present)
    local found
    for _, p in ipairs(same_name) do
      if bare(p.version) == bare(wanted) or (not exact and #same_name == 1) then
        found = p
      end
    end
    if not found and #same_name > 1 then
      ctx.fail("charts/ has several versions of %s, but not %s", dep.name, wanted)
    elseif not found and same_name[1] then -- helm renders it anyway, so show that
      found = same_name[1]
      ctx.warn(("charts/ has %s %s, but Chart.yaml or Chart.lock wants %s"):format(dep.name, found.version, wanted))
    end
    if not found then
      local repo = field(dep, "repository") or ctx.fail("dependency %s is not in charts/ and has no repository", dep.name)
      local path = repo:match("^file://(.+)$")
      local dir
      if path then
        dir = vim.uv.fs_realpath(vim.startswith(path, "/") and path or root .. "/" .. path)
        if not dir or not ctx.exists(dir .. "/Chart.yaml") then
          ctx.fail("dependency %s: no chart at %s", dep.name, repo)
        end
        ctx.watch(dir)
      else
        if not exact then
          ctx.warn(("%s uses version range `%s` with no Chart.lock; your pipeline may pick another"):format(dep.name, wanted))
        end
        dir = pull(ctx, dep, wanted)
      end
      found = { name = dep.name, version = wanted, dir = dir, link = dir }
    end
    used[found] = true
    out[#out + 1] = vim.tbl_extend("force", found, { alias = field(dep, "alias") })
  end
  for _, p in ipairs(present) do -- helm also loads charts that are not declared
    if not used[p] then
      out[#out + 1] = p
    end
  end
  return out
end

function M.find(deps, key)
  for _, by in ipairs({ "alias", "name" }) do
    for _, dep in ipairs(deps) do
      if dep[by] == key then
        return dep
      end
    end
  end
end

---Assemble a chart helm can render, out of links. `bare_values` leaves out
---templates and schemas, so merged values show even when one of those is broken (in the chart or a
---direct dependency; deeper ones are linked whole).
function M.assemble(root, deps, dst, bare_values)
  local function link(from, to, skip)
    vim.fn.mkdir(to, "p")
    for _, name in ipairs(entries(from)) do
      if not skip[name] and not (bare_values and (name == "templates" or name == "values.schema.json")) then
        assert(vim.uv.fs_symlink(from .. "/" .. name, to .. "/" .. name))
      end
    end
  end
  link(root, dst, { charts = true, [".git"] = true })
  vim.fn.mkdir(dst .. "/charts", "p")
  local seen = {}
  for i, dep in ipairs(deps) do
    if not seen[dep.dir] then -- one chart can be listed twice under two aliases
      seen[dep.dir] = true
      -- Charts in charts/ keep their name, which .helmignore may mention.
      local name = vim.fs.basename(dep.link)
      local to = dst .. "/charts/" .. (vim.fs.dirname(dep.link) == root .. "/charts" and name or i .. "-" .. name)
      if bare_values then
        link(dep.dir, (to:gsub("%.tgz$", "")), {})
      else
        assert(vim.uv.fs_symlink(dep.link, to))
      end
    end
  end
end

return M
