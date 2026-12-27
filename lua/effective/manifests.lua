-- Turns a stream of Kubernetes manifests into a view with one section per
-- resource. For any adapter that renders them.
local M = {}

---@param source? fun(path: string): table? maps Helm's "# Source:" to a jump target
function M.view(text, source)
  local lines = vim.split((text:gsub("%s+$", "")), "\n")
  local docs, doc, block = {}, nil, nil
  for i, line in ipairs(lines) do
    if line == "---" or line:match("^%-%-%- ") or not doc then
      doc, block = { row = i - 1 }, nil
      docs[#docs + 1] = doc
    end
    local top, value = line:match("^(%w+):%s*(.-)%s*$")
    block = top or block
    if top == "kind" then
      doc.kind = value:gsub("%s+#.*$", ""):gsub("[\"']", "")
    elseif block == "metadata" and not doc.name then
      doc.name = line:match("^  name:%s*[\"']?([^\"'%s]+)")
    end
    local from = source and line:match("^# Source: (.+)$")
    if from then
      doc.jump = source(from)
    end
  end
  local sections = {}
  for _, d in ipairs(docs) do
    if d.kind then
      sections[#sections + 1] = { row = d.row, label = d.kind .. "/" .. (d.name or "?"), jump = d.jump }
    end
  end
  return { lines = lines, sections = sections }
end

return M
