-- Reads recipes and chart metadata. Scalars stay exactly as written, so a tag of
-- 1.10 is never turned into the number 1.1.
local M = {}

local function has_parser()
  local add = vim.treesitter.language.add
  -- nvim-treesitter may be lazy-loaded and not on the rtp yet
  return add("yaml") or (pcall(require, "nvim-treesitter") and add("yaml"))
end

local SKIP = { comment = true, anchor = true, tag = true }

local function unwrap(node)
  while node do
    local t = node:type()
    if t ~= "stream" and t ~= "document" and t ~= "block_node" and t ~= "flow_node" then
      return node
    end
    local inner
    for child in node:iter_children() do
      if child:named() and not SKIP[child:type()] and not child:type():find("directive") then
        inner = child
        break
      end
    end
    node = inner
  end
end

---Every non-empty document as { value, first, content }: 1-based lines where
---the document and its first key start.
---@param strict boolean? refuse syntax we cannot read faithfully
---@return table[]? documents, string? err
function M.documents(text, strict)
  if not has_parser() then
    return nil, "needs the treesitter YAML parser (:TSInstall yaml)"
  end
  local root = vim.treesitter.get_string_parser(text, "yaml"):parse()[1]:root()
  if strict and root:has_error() then
    return nil, "is not valid YAML"
  end

  local function convert(node)
    node = unwrap(node)
    if not node then
      return vim.NIL
    end
    local t, raw = node:type(), vim.treesitter.get_node_text(node, text)
    if t == "block_mapping" or t == "flow_mapping" then
      local out = vim.empty_dict()
      for pair in node:iter_children() do
        local key = pair:named() and pair:field("key")[1]
        if key then
          out[tostring(convert(key))] = convert(pair:field("value")[1])
        end
      end
      return out
    elseif t == "block_sequence" or t == "flow_sequence" then
      local out = {}
      for item in node:iter_children() do
        if item:named() and not SKIP[item:type()] then
          local value = item
          if item:type() == "block_sequence_item" then
            value = nil
            for child in item:iter_children() do
              if child:named() and not SKIP[child:type()] then
                value = child
              end
            end
          end
          out[#out + 1] = convert(value)
        end
      end
      return out
    elseif t == "double_quote_scalar" then
      local ok, s = pcall(vim.json.decode, raw)
      return ok and s or raw:sub(2, -2)
    elseif t == "single_quote_scalar" then
      return (raw:sub(2, -2):gsub("''", "'"))
    elseif strict and (t == "block_scalar" or t == "alias") then
      error({ yaml = ("line %d: block text and aliases are not supported"):format(node:start() + 1) })
    elseif raw == "null" or raw == "~" then
      return vim.NIL
    end
    return raw
  end

  local out = {}
  for doc in root:iter_children() do
    if doc:type() == "document" then
      local ok, value = pcall(convert, doc)
      if not ok then
        return nil, type(value) == "table" and value.yaml or tostring(value)
      end
      if value ~= vim.NIL then
        out[#out + 1] = { value = value, first = doc:start() + 1, content = unwrap(doc):start() + 1 }
      end
    end
  end
  return out
end

---The first document; an empty map if there is none.
function M.decode(text)
  local docs, err = M.documents(text)
  if not docs then
    return nil, err
  end
  return docs[1] and docs[1].value or vim.empty_dict()
end

return M
