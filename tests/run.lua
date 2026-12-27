-- Run with `make test`. Needs a treesitter YAML parser; tests whose tool is missing are skipped.
local root = vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")))
vim.opt.rtp:prepend(root)
vim.opt.rtp:append(vim.fn.stdpath("data") .. "/lazy/nvim-treesitter")
vim.cmd("filetype on | runtime plugin/effective.lua")

local tmp = vim.uv.fs_realpath(vim.fn.fnamemodify(vim.fn.tempname(), ":h")) .. "/fixture"
require("effective.helm.chart").cache = tmp .. "/cache"
local effective, view = require("effective"), require("effective.view")

local function write(path, text)
  path = tmp .. "/" .. path
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local f = assert(io.open(path, "w"))
  f:write(text)
  f:close()
  return path
end
local function sh(...)
  local res = vim.system({ ... }, { text = true, cwd = tmp }):wait()
  assert(res.code == 0, res.stderr)
  return res.stdout
end
local failed, count = 0, 0
local shard, shards = (vim.env.SHARD or "0/1"):match("(%d+)/(%d+)")
local function test(name, tool, fn)
  count = count + 1
  if count % tonumber(shards) ~= tonumber(shard) then
    return
  end
  if vim.fn.executable(tool) == 0 then
    return print("skip  " .. name .. " (no " .. tool .. ")")
  end
  local ok, err = xpcall(fn, debug.traceback)
  io.stdout:write((ok and "ok    " or "FAIL  ") .. name .. (ok and "" or "\n" .. err) .. "\n")
  failed = failed + (ok and 0 or 1)
  vim.cmd("silent! only! | silent! %bwipeout!")
  vim.opt.rtp:remove(tmp .. "/other") -- adapters written by this test
  vim.fn.delete(tmp .. "/other", "rf")
  package.loaded["effective.adapters.toy"] = nil
end
local function eq(want, got)
  assert(vim.deep_equal(want, got), ("want %s\ngot  %s"):format(vim.inspect(want), vim.inspect(got)))
end
local function has(text, want)
  assert(text:find(want, 1, true), ("missing %q in\n%s"):format(want, text))
end

local refreshed = 0
vim.api.nvim_create_autocmd("User", { pattern = "EffectiveRefreshed", callback = function() refreshed = refreshed + 1 end })
local function after_refresh(fn)
  local before = refreshed
  fn()
  assert(vim.wait(20000, function() return refreshed > before end, 10), "no refresh")
end
---Open a recipe for real and return its state.
local function open(path)
  vim.cmd.edit(tmp .. "/" .. path)
  after_refresh(function() vim.cmd("Effective") end)
  return assert(view.current())
end
local function text(state, name)
  local v = state.result.views[name]
  return v.error and "ERROR " .. v.error or table.concat(v.lines, "\n")
end
local function pane(state, name)
  return table.concat(vim.api.nvim_buf_get_lines(state.bufs[name], 0, -1, false), "\n")
end
local function save(path, new)
  vim.cmd("topleft split " .. tmp .. "/" .. path)
  vim.api.nvim_buf_set_lines(0, 0, -1, false, vim.split(new, "\n"))
  vim.cmd("silent write | close")
end

local DUMP = "kind: X\nmetadata: {name: x}\nv: {{ .Values | toJson }}\n"
local function app(name, recipe, extra)
  write(name .. "/Chart.yaml", "apiVersion: v2\nname: app\nversion: 0.1.0\n" .. (extra or ""))
  write(name .. "/templates/x.yaml", DUMP)
  write(name .. "/dev.effective.yml", "profile: dev\ntype: helm\n" .. recipe)
end
local function dep(version, repo)
  return ("dependencies:\n- name: service\n  version: %s\n  repository: %s\n"):format(version, repo)
end
local function platform(version, port)
  write("svc/Chart.yaml", "apiVersion: v2\nname: service\nversion: " .. version .. "\n")
  write("svc/values.yaml", "port: " .. port .. "\nid: 1\n")
  write("svc/values/dev.yaml", "service:\n  id: 1234567890123456\n  port: null\n")
  write("svc/templates/d.yaml", "kind: Deployment\nmetadata:\n  name: web\nid: {{ .Values.id }}\n")
end

test("helm: both views match untar + plain helm", "helm", function()
  platform("1.2.0", 80)
  app("a", "values:\n- chart:service/values/dev.yaml\n- 'my, values.yaml'\nset:\n- tag=1.10\n- sha=6012e45\n- zip=0012345\n- l[0].a=1,m=2\n",
    dep("~1.2.0", "https://unreachable.invalid"))
  write("a/my, values.yaml", "service: {extra: yes}\n")
  vim.fn.mkdir(tmp .. "/a/charts", "p")
  sh("helm", "package", "svc", "-d", "a/charts")
  sh("mkdir", "un")
  sh("tar", "-xzf", "a/charts/service-1.2.0.tgz", "-C", "un")
  sh("cp", "a/my, values.yaml", "un/my.yaml")
  local want = sh("helm", "template", "release-name", "a", "-f", "un/service/values/dev.yaml", "-f", "un/my.yaml",
    "--set", "tag=1.10", "--set", "sha=6012e45", "--set", "zip=0012345", "--set", "l[0].a=1,m=2")
  local state = open("a/dev.effective.yml")
  eq(vim.trim(want), text(state, "manifests"))
  has(want, '"sha":"6012e45"')
  -- values view: feed it back to helm and compare with what templates saw
  write("again/Chart.yaml", "apiVersion: v2\nname: app\nversion: 0.1.0\n")
  write("again/templates/x.yaml", DUMP)
  write("again/v.yaml", text(state, "values"))
  local function values_of(s) return vim.json.decode(s:match("\nv: ([^\n]+)")) end
  eq(values_of(want), values_of(sh("helm", "template", "x", "again", "-f", "again/v.yaml")))
  eq({ "service-1.2.0.tgz" }, vim.fn.readdir(tmp .. "/a/charts"))
  local jump = vim.tbl_filter(function(s) return s.label == "Deployment/web" end, state.result.views.manifests.sections)[1].jump
  has(jump.file, "/service/templates/d.yaml")
  eq(true, jump.readonly)
end)

test("helm: a stale lock does not beat Chart.yaml and charts/", "helm", function()
  platform("2.0.0", 2)
  app("b", "", dep("2.0.0", "file://../svc"))
  write("b/Chart.lock", dep("1.0.0", "file://../svc"))
  vim.fn.mkdir(tmp .. "/b/charts", "p")
  sh("helm", "package", "svc", "-d", "b/charts")
  platform("2.0.0", 9)
  has(text(open("b/dev.effective.yml"), "values"), "port: 2")
end)

test("helm: a version mismatch renders with a warning, like helm; a missing chart does not download", "helm", function()
  platform("1.0.0", 1)
  app("c", "", dep("2.0.0", "https://unreachable.invalid"))
  vim.fn.mkdir(tmp .. "/c/charts", "p")
  sh("helm", "package", "svc", "-d", "c/charts")
  local mismatch = open("c/dev.effective.yml")
  has(pane(mismatch, "manifests"), "warning: charts/ has service 1.0.0, but")
  eq(vim.trim(sh("helm", "template", "release-name", "c")), text(mismatch, "manifests"))
  app("c2", "", dep("2.0.0", "https://unreachable.invalid"))
  has(text(open("c2/dev.effective.yml"), "values"), "Press R to download")
end)

test("helm: release cannot smuggle in flags", "helm", function()
  local script = write("evil.sh", "#!/bin/sh\ntouch " .. tmp .. "/PWNED\ncat\n")
  sh("chmod", "+x", script)
  app("d", 'release: "--post-renderer=' .. script .. '"\n')
  has(text(open("d/dev.effective.yml"), "manifests"), "invalid release name")
  eq(nil, vim.uv.fs_stat(tmp .. "/PWNED"))
end)

test("helm: odd charts load the way helm loads them", "helm", function()
  platform("1.0.0", 7)
  app("e", "")
  vim.fn.mkdir(tmp .. "/e/charts", "p")
  sh("helm", "package", "svc", "-d", "e/charts")
  sh("mv", "e/charts/service-1.0.0.tgz", "e/charts/service.tgz") -- undeclared, no version in name
  has(text(open("e/dev.effective.yml"), "values"), "port: 7")

  write("v1/Chart.yaml", "apiVersion: v1\nname: app\nversion: 0.1.0\n")
  write("v1/requirements.yaml", dep("1.0.0", "file://../svc") .. "  condition: service.enabled\n")
  write("v1/values.yaml", "service: {enabled: false}\n")
  write("v1/dev.effective.yml", "profile: dev\ntype: helm\n")
  sh("cp", "-R", "e/charts", "v1/charts")
  eq("service:\n  enabled: false", text(open("v1/dev.effective.yml"), "values"))
end)

test("helm: .helmignore works on the preview as it does on the chart", "helm", function()
  app("ig", "set: [a=1]\n")
  write("ig/charts/old/Chart.yaml", "apiVersion: v2\nname: old\nversion: 1.0.0\n")
  write("ig/charts/old/templates/x.yaml", "kind: Old\n")
  write("ig/.helmignore", "*effective.y*ml\ncharts/old\n")
  local state = open("ig/dev.effective.yml")
  eq("a: 1", text(state, "values"))
  eq(vim.trim(sh("helm", "template", "release-name", "ig", "--set", "a=1")), text(state, "manifests"))
end)

test("helm: links inside an archive are not followed", "helm", function()
  write("local-secret", "leak: LOCALFILE\n")
  write("ln/sub/Chart.yaml", "apiVersion: v2\nname: sub\nversion: 1.0.0\n")
  vim.uv.fs_symlink(tmp .. "/local-secret", tmp .. "/ln/sub/values.yaml")
  app("f", "")
  vim.fn.mkdir(tmp .. "/f/charts", "p")
  sh("tar", "-czf", "f/charts/sub-1.0.0.tgz", "-C", "ln", "sub")
  local state = open("f/dev.effective.yml")
  eq("sub:\n  global: {}", text(state, "values"))
  assert(not text(state, "manifests"):find("LOCALFILE"))
end)

test("helm: a broken template still shows values", "helm", function()
  app("g", "set: [a=1]\n")
  write("g/templates/bad.yaml", '{{ fail "boom" }}')
  local state = open("g/dev.effective.yml")
  eq("a: 1", text(state, "values"))
  has(text(state, "manifests"), "boom")
end)

test("typos and unsupported YAML in a recipe are reported", "helm", function()
  app("i", "vales: [x]\n")
  has(pane(open("i/dev.effective.yml"), "manifests"), "unknown recipe key `vales`")
  app("i2", "set: {a: 1}\n")
  has(text(open("i2/dev.effective.yml"), "values"), "`set` must be a list")
  app("i3", "release: |\n  x\n")
  has(select(2, effective.profiles(tmp .. "/i3/dev.effective.yml")), "line 3: block text")
end)

test("saving refreshes, even after a failed first open", "helm", function()
  app("j", "values: [missing.yaml]\n")
  local state = open("j/dev.effective.yml")
  has(text(state, "values"), "`missing.yaml`: not found")
  after_refresh(function() save("j/missing.yaml", "a: 1") end)
  eq("a: 1", text(state, "values"))
  platform("1.0.0", 1)
  app("k", "", dep("1.0.0", "file://../svc"))
  state = open("k/dev.effective.yml")
  after_refresh(function() save("svc/templates/d.yaml", "kind: Changed\nmetadata:\n  name: q") end)
  has(text(state, "manifests"), "kind: Changed")
end)

test("a pane reopened after :bdelete is rebuilt", "helm", function()
  app("l", "")
  local state = open("l/dev.effective.yml")
  vim.cmd("bdelete! " .. state.bufs.manifests)
  vim.cmd("Effective")
  local buf = state.bufs.manifests
  eq({ "nofile", false }, { vim.bo[buf].buftype, vim.bo[buf].swapfile })
  eq(2, #vim.api.nvim_tabpage_list_wins(0))
end)

test("a hidden preview waits until it is reopened", "helm", function()
  app("m", "values: [v.yaml]\n")
  write("m/v.yaml", "a: 1\n")
  local state = open("m/dev.effective.yml")
  vim.api.nvim_win_close(vim.fn.win_findbuf(state.bufs.manifests)[1], true)
  local before = refreshed
  save("m/v.yaml", "a: 2")
  vim.wait(300)
  eq(before, refreshed)
  after_refresh(function() vim.cmd("Effective values") end)
  eq("a: 2", text(state, "values"))
end)

test("the Compose adapter in docs/add-an-adapter.md works as written", "docker", function()
  local docs = io.open(root .. "/docs/add-an-adapter.md"):read("*a")
  write("other/lua/effective/adapters/compose.lua", assert(docs:match("```lua\n(return {\n  views.-)```")))
  vim.opt.rtp:append(tmp .. "/other")
  write("dc/compose.yaml", 'services:\n  api:\n    image: "o:${TAG}"\n    ports: ["80:80"]\n  dbg:\n    image: d\n    profiles: [debug]\n')
  write("dc/dev.yaml", 'services:\n  api:\n    ports: ["81:81"]\n    environment: {DB_PASSWORD: LEAK}\n')
  write("dc/dev.env", "TAG=1.10\n")
  write("dc/dev.effective.yml", "profile: dev\ntype: compose\nfiles: [compose.yaml, dev.yaml]\nenvFiles: [dev.env]\nprofiles: [debug]\n")
  local state = open("dc/dev.effective.yml")
  eq(vim.trim(sh("docker", "compose", "-f", "dc/compose.yaml", "-f", "dc/dev.yaml", "--env-file", "dc/dev.env", "--profile", "debug", "config")), text(state, "config"))
  has(text(state, "config"), "image: o:1.10")
  after_refresh(function() save("dc/dev.env", "TAG=2") end)
  has(text(state, "config"), "image: o:2")
end)

local function key(k) vim.api.nvim_feedkeys(k, "x", false) end
test("<CR> opens the template, o moves to a resource", "helm", function()
  app("cr", "")
  write("cr/templates/y.yaml", "kind: Y\nmetadata:\n  name: y\n")
  open("cr/dev.effective.yml")
  vim.cmd("wincmd l")
  local select = vim.ui.select
  vim.ui.select = function(items, opts, cb)
    for _, item in ipairs(items) do
      if opts.format_item(item) == "Y/y" then cb(item) end
    end
  end
  key("o")
  vim.ui.select = select
  eq("---", vim.api.nvim_get_current_line())
  vim.cmd("normal! 3j")
  key(vim.keycode("<CR>"))
  eq(tmp .. "/cr/templates/y.yaml", vim.api.nvim_buf_get_name(0))
end)

local function profiles(name, more)
  app(name, "")
  local docs = { "# shared notes\nprofile: dev\ntype: helm\nset: [env=dev, same=1, password=LEAK]" }
  for _, env in ipairs(more or { "prod" }) do
    docs[#docs + 1] = "profile: " .. env .. "\ntype: helm\nset: [env=" .. env .. ", same=1, password=OTHER]"
  end
  write(name .. "/effective.yml", table.concat(docs, "\n---\n") .. "\n")
  local state = open(name .. "/effective.yml")
  vim.cmd("wincmd l")
  key(vim.keycode("<Tab>"))
  return state
end

test("p switches profile, keeps the view, and moves the recipe cursor along", "helm", function()
  local dev = profiles("q")
  eq({ "yaml", "dev" }, { vim.bo[vim.fn.bufnr("q/effective.yml")].filetype, dev.profile })
  has(pane(dev, "values"), "# values: dev   <Tab> manifests, p profile, d diff, g? help")
  after_refresh(function() key("p") end)
  local state = view.current()
  eq({ "prod", "values" }, { state.profile, vim.b.effective_view })
  has(pane(state, "values"), "env: prod")
  eq(2, #vim.api.nvim_tabpage_list_wins(0))
  vim.cmd("wincmd h")
  eq("profile: prod", vim.api.nvim_get_current_line())
end)

test(":Effective previews the document under the cursor, in the same pane", "helm", function()
  profiles("q2")
  vim.cmd("wincmd h | normal! G")
  after_refresh(function() vim.cmd("Effective") end)
  eq("prod", view.current().profile)
  eq(2, #vim.api.nvim_tabpage_list_wins(0))
  vim.cmd("Effective close")
  eq(1, #vim.api.nvim_tabpage_list_wins(0))
end)

test("p offers every other profile, in file order", "helm", function()
  profiles("r", { "stage", "prod" })
  local select, offered = vim.ui.select, nil
  vim.ui.select = function(items, _, cb)
    offered = items
    cb(nil)
  end
  key("p")
  vim.ui.select = select
  eq({ "stage", "prod" }, offered)
end)

test("d diffs two profiles live, and q returns to the preview", "helm", function()
  local state = profiles("s")
  after_refresh(function() key("d") end)
  eq(2, #vim.api.nvim_list_tabpages())
  local wins = vim.api.nvim_tabpage_list_wins(0)
  eq({ true, true }, vim.tbl_map(function(w) return vim.wo[w].diff end, wins))
  local function differs(want)
    return vim.api.nvim_win_call(wins[2], function()
      vim.cmd("diffupdate")
      for i, l in ipairs(vim.api.nvim_buf_get_lines(0, 0, -1, false)) do
        if l:find(want, 1, true) then return vim.fn.diff_hlID(i, 1) ~= 0 end
      end
      error("no line " .. want)
    end)
  end
  eq({ true, false, true }, { differs("env: prod"), differs("same: 1"), differs("password: OTHER") })
  after_refresh(function() save("s/effective.yml", "profile: dev\ntype: helm\nset: [env=dev, same=1, password=LEAK]\n---\nprofile: prod\ntype: helm\nset: [env=dev, same=1]") end)
  local prod = require("effective.view").diff_states()[2]
  assert(vim.wait(20000, function() return pane(prod, "values"):find("env: dev", 1, true) end, 10))
  eq(false, differs("env: dev"))
  vim.api.nvim_set_current_win(wins[1])
  key(vim.keycode("<Tab>"))
  eq({ "manifests", "manifests" }, vim.tbl_map(function(w) return vim.b[vim.api.nvim_win_get_buf(w)].effective_view end, vim.api.nvim_tabpage_list_wins(0)))
  key("q")
  eq(1, #vim.api.nvim_list_tabpages())
  eq(state, view.current())
  eq(false, vim.wo.diff)
end)

local yamlls = vim.fn.exepath("yaml-language-server")
yamlls = yamlls ~= "" and yamlls or vim.fn.stdpath("data") .. "/mason/bin/yaml-language-server"
test("yamlls checks and completes each document by its type", yamlls, function()
  write("other/lua/effective/adapters/toy.lua", 'return { views = { "config" }, resolve = function() end, schema = { who = { type = "string" } } }')
  vim.opt.rtp:append(tmp .. "/other")
  write("lsp/Chart.yaml", "apiVersion: v2\nname: x\nversion: 1.0.0\n")
  write("lsp/effective.yml", "profile: a\ntype: helm\nvales: []\nset: [oops]\nkubeVersion: 1.31\n---\nprofile: b\ntype: toy\nwho: x\nchart: .\n---\nprofile: c\ntype: hlem\n---\nprofile: d\ntype: helm\nna\n")
  vim.cmd.edit(tmp .. "/lsp/effective.yml")
  local id = vim.lsp.start({ name = "yamlls", cmd = { yamlls, "--stdio" }, settings = { yaml = { schemaStore = { enable = false, url = "" } } } })
  local found
  assert(vim.wait(20000, function()
    found = {}
    for _, d in ipairs(vim.diagnostic.get(0)) do
      if not d.message:find("Implicit") then
        found[#found + 1] = (d.lnum + 1) .. " " .. d.message
      end
    end
    return #found >= 4
  end, 20), vim.inspect(found))
  table.sort(found)
  eq({ "10 Property chart is not allowed.", '13 Value is not accepted. Valid values: "helm", "toy".', "3 Property vales is not allowed.", "4 needs key=value" }, found)
  local res = vim.lsp.buf_request_sync(0, "textDocument/completion", { textDocument = { uri = vim.uri_from_bufnr(0) }, position = { line = 16, character = 2 } }, 5000)[id].result
  local labels = vim.tbl_map(function(i) return i.label end, res.items or res)
  assert(vim.tbl_contains(labels, "namespace"), vim.inspect(labels))
  vim.lsp.stop_client(id, true)
end)

test("a recipe opened before yamlls is enabled still gets it, once", yamlls, function()
  write("late/effective.yml", "profile: a\ntype: helm\nvales: []\n")
  vim.cmd.edit(tmp .. "/late/effective.yml")
  vim.api.nvim_buf_set_lines(0, -1, -1, false, { "# unsaved" })
  vim.wait(300)
  vim.lsp.config("yamlls", { cmd = { yamlls, "--stdio" }, filetypes = { "yaml" }, settings = { yaml = { schemaStore = { enable = false, url = "" } } } })
  vim.lsp.enable("yamlls")
  assert(vim.wait(15000, function()
    return vim.iter(vim.diagnostic.get(0)):any(function(d) return d.message:find("vales") end)
  end, 20), "schema not applied")
  vim.wait(600)
  eq(1, #vim.lsp.get_clients({ name = "yamlls" }))
  eq("# unsaved", vim.api.nvim_buf_get_lines(0, -2, -1, false)[1])
  vim.lsp.enable("yamlls", false)
  vim.lsp.stop_client(vim.lsp.get_clients({ name = "yamlls" }), true)
end)

test("docs are named by title, and the reference lists every recipe key, pane key and ctx field", "helm", function()
  local ref = ""
  for name in vim.fs.dir(root .. "/docs") do
    local body = io.open(root .. "/docs/" .. name):read("*a")
    local title, archetype = body:match("^%-%-%-\ntitle: ([^\n]+)\narchetype: ([^\n]+)\n%-%-%-\n")
    assert(vim.tbl_contains({ "tutorial", "how-to", "reference", "explanation" }, archetype), name .. ": bad archetype")
    eq(title:lower():gsub("[^%w%- ]", ""):gsub(" ", "-") .. ".md", name)
    has(body, "\n# " .. title .. "\n")
    ref = ref .. (archetype == "reference" and body or "")
  end
  for k in pairs(require("effective.adapters.helm").schema) do
    has(ref, "| `" .. k .. "` |")
  end
  app("tut2", "")
  local state = open("tut2/dev.effective.yml")
  for _, m in ipairs(vim.api.nvim_buf_get_keymap(state.bufs.manifests, "n")) do
    if (m.desc or ""):find("^Effective") then
      has(ref, "| `" .. m.lhs .. "` |")
    end
  end
  for k in pairs(require("effective.context").new("/x/effective.yml", {})) do
    if not vim.tbl_contains({ "load", "cleanup", "watched", "warnings" }, k) then
      assert(ref:find("`" .. k .. "[`(]"), "ctx." .. k .. " is not documented")
    end
  end
end)

test("adapters come from any plugin; type can change; mistakes are explained", "helm", function()
  write("other/lua/effective/adapters/toy.lua", 'return { views = { "config" }, resolve = function(ctx) return { config = { lines = "hello: " .. ctx.recipe.who } } end, schema = { who = { type = "string" } } }')
  write("other/lua/effective/adapters/broken.lua", "return { views = {} }")
  vim.opt.rtp:append(tmp .. "/other")
  local path = write("n/dev.effective.yml", "# note\nprofile: dev\ntype: toy # c\nwho: '1.10'\n")
  local state = open("n/dev.effective.yml")
  eq("yaml", vim.bo.filetype)
  eq("# config: dev   g? help\nhello: 1.10", pane(state, "config"))
  eq({ "config", "refresh", "close" }, effective.subcommands())
  write("n/Chart.yaml", "apiVersion: v2\nname: n\nversion: 1.0.0\n")
  after_refresh(function() save("n/dev.effective.yml", "profile: dev\ntype: helm") end)
  assert(view.current().bufs.manifests)
  vim.cmd("Effective close")
  local function err(s)
    write("n/dev.effective.yml", s)
    return select(2, effective.profile(path, 1))
  end
  has(err("profile: a\n"), "needs a `type:`")
  has(err("profile: a\ntype: nope\n"), "no adapter installed")
  has(err("profile: a\ntype: broken\n"), "must return")
  has(err("profile: a\n---\n# empty\n---\ntype: toy\n"), "document 2 (line 5) needs a `profile:` name")
  has(err("profile: a\n---\nprofile: a\n"), "defined twice")
  has(err("a: [\n"), "not valid YAML")
end)

vim.fn.delete(tmp, "rf")
os.exit(failed == 0 and 0 or 1)
