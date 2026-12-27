-- Minimal coroutine wrapper so adapters can run commands without blocking the UI.
local M = {}

---Run `fn` in a coroutine, then call `done(err, result)`.
function M.run(fn, done)
  local co = coroutine.create(fn)
  local function step(...)
    local ok, ret = coroutine.resume(co, ...)
    if not ok then
      done(M.message(ret, co))
    elseif coroutine.status(co) == "dead" then
      done(nil, ret)
    else
      ret(step)
    end
  end
  step()
end

---Raise an error meant for the user (shown without a stack trace).
function M.fail(msg, ...)
  error({ user = select("#", ...) > 0 and msg:format(...) or msg }, 0)
end

function M.message(err, co)
  if type(err) == "table" and err.user then
    return err.user
  end
  return "internal error: " .. (co and debug.traceback(co, tostring(err)) or tostring(err))
end

return M
