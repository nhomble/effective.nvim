local chart = require("effective.helm.chart")
local manifests = require("effective.manifests")

local function helm_args(ctx, files)
  local args = { "--namespace", ctx.string("namespace", "default") }
  for _, file in ipairs(files) do
    -- --values is a CSV list: quote it, or a comma in a path reads as two files
    vim.list_extend(args, { "--values", ('"%s"'):format((file:gsub('"', '""'))) })
  end
  for key, flag in pairs({ set = "--set", setString = "--set-string", apiVersions = "--api-versions" }) do
    for _, v in ipairs(ctx.list(key)) do
      vim.list_extend(args, { flag, v })
    end
  end
  if ctx.string("kubeVersion") then
    vim.list_extend(args, { "--kube-version", ctx.string("kubeVersion") })
  end
  return args
end

local function values_files(ctx, deps)
  return vim.tbl_map(function(label)
    if not label:match("^chart:") then
      return ctx.file(label)
    end
    local key, inner = label:match("^chart:([^/]+)/(.+)$")
    if not key then
      ctx.fail("`%s` must look like chart:<dependency>/<path>", label)
    end
    local dep = chart.find(deps, key) or ctx.fail("`%s`: Chart.yaml has no dependency named %s", label, key)
    local file = dep.dir .. "/" .. inner
    return ctx.exists(file) and file or ctx.fail("`%s`: not found in %s %s", label, dep.name, dep.version)
  end, ctx.list("values"))
end

local assignment = { type = "string", pattern = "=", patternErrorMessage = "needs key=value" }

return {
  views = { "manifests", "values" },
  schema = {
    chart = { type = "string", description = "Folder containing Chart.yaml, relative to this file. Default: ." },
    release = { type = "string", description = "Release name. Default: release-name" },
    namespace = { type = "string", description = "--namespace. Default: default" },
    values = {
      type = "array",
      items = { type = "string" },
      description = "--values, lowest precedence first. A path, or chart:<dependency>/<path> for a file inside a dependency.",
    },
    set = { type = "array", items = assignment, description = "--set, as key=value. Beats every values file." },
    setString = { type = "array", items = assignment, description = "--set-string, as key=value." },
    kubeVersion = { type = { "string", "number" }, description = "--kube-version, e.g. 1.31.0" },
    apiVersions = { type = "array", items = { type = "string" }, description = "--api-versions" },
  },
  resolve = function(ctx)
    local root = vim.uv.fs_realpath(ctx.file(ctx.string("chart", ".")))
    if not ctx.exists(root .. "/Chart.yaml") then
      ctx.fail("`chart: %s` has no Chart.yaml", ctx.string("chart", "."))
    end
    ctx.watch(root)
    local deps = chart.dependencies(ctx, root)
    local args = helm_args(ctx, values_files(ctx, deps))
    vim.list_extend(args, { "--", ctx.string("release", "release-name") }) -- after "--", so it cannot be a flag

    local function render(dir)
      local res = ctx.system(vim.list_extend({ "helm", "template" }, vim.list_extend(vim.deepcopy(args), { dir })))
      local messages = vim.tbl_filter(function(line)
        return line ~= "" and not line:find("found symbolic link in path", 1, true)
      end, vim.split(res.stderr, "\n"))
      if res.code ~= 0 then
        ctx.fail("%s", table.concat(messages, "\n"))
      end
      vim.tbl_map(ctx.warn, messages)
      return res.stdout
    end

    ---"app/charts/service/templates/x.yaml" -> the file it came from
    local function source(path)
      local rest = path:match("^[^/]+/(.+)$") or path
      local base = root
      local key, inner = rest:match("^charts/([^/]+)/(.+)$")
      if key then
        local dep = chart.find(deps, key)
        base, rest = dep and dep.dir, inner
      end
      local file = base and base .. "/" .. rest
      if file and ctx.exists(file) then
        return { file = file, line = 1, readonly = vim.startswith(file, chart.cache .. "/") }
      end
    end

    return {
      manifests = ctx.try(function()
        local dir = ctx.tmpdir() .. "/manifests"
        chart.assemble(root, deps, dir, false)
        return manifests.view(render(dir), source)
      end),
      values = ctx.try(function()
        local dir = ctx.tmpdir() .. "/values"
        chart.assemble(root, deps, dir, true)
        vim.fn.mkdir(dir .. "/templates", "p")
        -- Named so that ignoring your recipe in .helmignore does not hide it too.
        ctx.write(dir .. "/templates/show-values.yaml", "data: {{ .Values | toYaml | b64enc }}\n")
        local data = render(dir):match("\ndata: (%S+)")
        return { lines = vim.base64.decode(data or ctx.fail("helm printed no values; does .helmignore exclude templates/?")) }
      end),
    }
  end,
}
