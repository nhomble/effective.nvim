-- Real lazy.nvim, throwaway state: core, plus an adapter plugin that is lazy-loaded.
local root = vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":p")))
local lazypath = vim.env.LAZY_PATH
if not vim.uv.fs_stat(lazypath) then
  print("skipped: lazy.nvim not found")
  os.exit(0)
end
local tmp = vim.uv.fs_realpath(vim.env.XDG_STATE_HOME)
local adapter = tmp .. "/effective-toy.nvim/lua/effective/adapters"
vim.fn.mkdir(adapter, "p")
vim.fn.writefile({ 'return { views = { "config" }, resolve = function()',
  'return { config = { lines = "hello: toy" } } end }' }, adapter .. "/toy.lua")
vim.fn.writefile({ "profile: a", "type: toy" }, tmp .. "/x.effective.yml")
vim.opt.rtp:prepend(lazypath)
require("lazy").setup({
  { "nhomble/effective.nvim", dir = root, opts = { width = 0.4 } },
  { "someone/effective-toy.nvim", dir = tmp .. "/effective-toy.nvim", lazy = true },
}, { root = tmp .. "/plugins", lockfile = tmp .. "/lock.json", rocks = { enabled = false }, performance = { rtp = { paths = { vim.env.PARSER_PATH } } }, change_detection = { enabled = false } })

local plugins = require("lazy.core.config").plugins
assert(not plugins["effective-toy.nvim"]._.loaded, "adapter should start unloaded")
vim.cmd("filetype on")
vim.cmd.edit(tmp .. "/x.effective.yml")
vim.cmd("Effective")
assert(require("effective").config.width == 0.4, "opts not passed to setup")
local state = assert(require("effective.view").current())
assert(vim.wait(5000, function() return state.result end, 10))
assert((state.result.views.config.lines or {})[1] == "hello: toy", vim.inspect(state.result))
assert(plugins["effective-toy.nvim"]._.loaded, "adapter should be loaded on demand")
print("lazy.nvim ok")
os.exit(0)
