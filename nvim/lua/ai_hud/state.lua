-- ai_hud/state.lua
-- Session state. It lives in Lua's module cache, so hiding the HUD never loses it.

local M = {
  messages = {}, -- { role, content, attachments?, error?, stopped? }
  attachments = {}, -- context queued for the next prompt
  status = "ready", -- "ready" | "thinking" | "streaming" | "error"
  request = nil, -- in-flight request: { id, cancel, reply }
  request_seq = 0,
  buf = {}, -- chat, input, backdrop
  win = {}, -- chat, input, backdrop
  source = {}, -- win / buf the HUD was opened from
}

function M.valid_buf(buf)
  return buf ~= nil and vim.api.nvim_buf_is_valid(buf)
end

function M.valid_win(win)
  return win ~= nil and vim.api.nvim_win_is_valid(win)
end

function M.is_open()
  return M.valid_win(M.win.chat) and M.valid_win(M.win.input)
end

function M.is_hud_win(win)
  return win == M.win.chat or win == M.win.input or win == M.win.backdrop
end

function M.is_hud_buf(buf)
  return buf == M.buf.chat or buf == M.buf.input or buf == M.buf.backdrop
end

-- What the model actually receives for a turn: attached code first, then the question.
local function compose(msg)
  if msg.role ~= "user" or not msg.attachments or #msg.attachments == 0 then
    return msg.content
  end
  local parts = {}
  for _, a in ipairs(msg.attachments) do
    local fence = "```"
    while a.text:find(fence, 1, true) do
      fence = fence .. "`"
    end
    parts[#parts + 1] = ("Context from `%s` (lines %d-%d):\n%s%s\n%s\n%s"):format(
      a.name, a.first, a.last, fence, a.ft, a.text, fence)
  end
  parts[#parts + 1] = msg.content
  return table.concat(parts, "\n\n")
end

-- History in API shape. Turns that failed or were stopped before any text are left out.
function M.payload()
  local out = {}
  for i, msg in ipairs(M.messages) do
    local reply = M.messages[i + 1]
    local dead = msg.role == "user" and reply and reply.content == "" and (reply.error or reply.stopped)
    if not dead and msg.content ~= "" then
      out[#out + 1] = { role = msg.role, content = compose(msg) }
    end
  end
  return out
end

return M
