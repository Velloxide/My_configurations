-- ai_hud/init.lua
-- Entry point: setup, commands, keymaps and the actions behind them.

local state = require("ai_hud.state")
local api = require("ai_hud.api")
local ui = require("ai_hud.ui")

local M = {}

local defaults = {
  api = {}, -- see ai_hud/api.lua
  ui = {
    width = 0.70, -- fraction of the editor
    height = 0.76,
    position = "center", -- "center" | "right"
    input_height = 3,
    gap = 1,
    transparent = true, -- true: terminal shows through; false: #1e1e2e glass with winblend
    winblend = 12,
    code_bg = "#181825", -- false to keep code blocks transparent too
  },
  keys = {
    colon_plus = true, -- typing `:+` toggles instantly, no <CR>
    toggle = "<leader>+", -- false to disable
  },
  max_context_kb = 200,
}

local function notify(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = "AI HUD" })
end

---------------------------------------------------------------- context -----

local function is_file_buf(buf)
  return buf and vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_is_loaded(buf)
    and vim.bo[buf].buftype == "" and not state.is_hud_buf(buf)
end

-- Remember where the HUD was opened from, so context comes from the right file.
local function remember_source()
  local win = vim.api.nvim_get_current_win()
  if state.is_hud_win(win) then
    return
  end
  local buf = vim.api.nvim_win_get_buf(win)
  if not is_file_buf(buf) then -- e.g. opened from a file explorer
    buf = nil
    for _, other in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
      local b = vim.api.nvim_win_get_buf(other)
      if vim.api.nvim_win_get_config(other).relative == "" and is_file_buf(b) then
        buf = b
        break
      end
    end
  end
  state.source = { win = win, buf = buf }
end

--- kind = "file" | "selection". Attaching the same range again removes it.
function M.attach(kind, first, last)
  local buf = state.source.buf
  if not is_file_buf(buf) then
    return notify("No file buffer to attach.", vim.log.levels.WARN)
  end
  local count = vim.api.nvim_buf_line_count(buf)
  if kind == "file" then
    first, last = 1, count
  elseif not first then
    first = vim.api.nvim_buf_get_mark(buf, "<")[1]
    last = vim.api.nvim_buf_get_mark(buf, ">")[1]
    if first == 0 then
      return notify("Make a visual selection in your file first.", vim.log.levels.WARN)
    end
  end
  first, last = math.max(1, math.min(first, count)), math.max(1, math.min(last, count))

  for i, a in ipairs(state.attachments) do
    if a.buf == buf and a.first == first and a.last == last then
      table.remove(state.attachments, i)
      return ui.decorate()
    end
  end

  local text = table.concat(vim.api.nvim_buf_get_lines(buf, first - 1, last, false), "\n")
  if #text > M.config.max_context_kb * 1024 then
    return notify("Too large to attach. Select a smaller range.", vim.log.levels.WARN)
  end
  local name = vim.api.nvim_buf_get_name(buf)
  table.insert(state.attachments, {
    buf = buf,
    name = name ~= "" and vim.fn.fnamemodify(name, ":~:.") or "[No Name]",
    ft = vim.bo[buf].filetype,
    first = first,
    last = last,
    text = text,
  })
  ui.decorate()
end

function M.drop_context()
  state.attachments = {}
  ui.decorate()
end

---------------------------------------------------------------- requests ----

local pending, flush_queued = {}, false

local function flush()
  flush_queued = false
  local reply = state.messages[#state.messages]
  if #pending > 0 and reply and reply.role == "assistant" then
    reply.content = reply.content .. table.concat(pending)
    pending = {}
    ui.update_last()
  end
end

local function finish(status)
  flush()
  state.request = nil
  ui.set_status(status)
  ui.update_last()
  if not state.is_open() then
    local failed = status == "error"
    notify(failed and "Request failed. Open the HUD for details." or "Response ready.",
      failed and vim.log.levels.ERROR or nil)
  end
end

function M.send()
  if state.request then
    return notify("Still answering. <C-c> stops it.", vim.log.levels.WARN)
  end
  if not state.valid_buf(state.buf.input) then
    return
  end
  local text = vim.trim(table.concat(vim.api.nvim_buf_get_lines(state.buf.input, 0, -1, false), "\n"))
  if text == "" then
    return
  end

  table.insert(state.messages, { role = "user", content = text, attachments = state.attachments })
  state.attachments = {}
  local payload = state.payload()
  local reply = { role = "assistant", content = "" }
  table.insert(state.messages, reply)

  vim.api.nvim_buf_set_lines(state.buf.input, 0, -1, false, { "" })
  ui.placeholder()

  state.request_seq = state.request_seq + 1
  local id = state.request_seq
  local function current()
    return state.request ~= nil and state.request.id == id
  end
  pending = {}
  state.request = { id = id, reply = reply }
  ui.set_status("thinking")
  ui.render()

  local handle = api.stream(payload, {
    on_delta = function(delta)
      if not current() then
        return
      end
      pending[#pending + 1] = delta
      if state.status ~= "streaming" then
        ui.set_status("streaming")
      end
      if not flush_queued then -- redraw at most ~25 times a second
        flush_queued = true
        vim.defer_fn(flush, 40)
      end
    end,
    on_done = function()
      if current() then
        finish("ready")
      end
    end,
    on_error = function(message)
      if current() then
        reply.error = message
        finish("error")
      end
    end,
  })
  if current() then
    state.request.cancel = handle.cancel
  end
end

function M.stop()
  local request = state.request
  if not request then
    return false
  end
  if request.cancel then
    request.cancel()
  end
  flush()
  request.reply.stopped = true
  state.request = nil
  ui.set_status("ready")
  ui.update_last()
  return true
end

function M.clear()
  M.stop()
  state.messages, state.attachments = {}, {}
  ui.set_status("ready")
  ui.render()
end

---------------------------------------------------------------- clipboard ---

local function to_clipboard(text)
  vim.fn.setreg('"', text)
  if vim.fn.has("clipboard") == 1 and pcall(vim.fn.setreg, "+", text) then
    return "system clipboard"
  end
  local ok, osc52 = pcall(require, "vim.ui.clipboard.osc52") -- Neovim 0.10+
  if ok then
    osc52.copy("+")(vim.split(text, "\n", { plain = true }))
    return "terminal clipboard (OSC 52)"
  end
end

function M.copy_code()
  for i = #state.messages, 1, -1 do
    local msg = state.messages[i]
    if msg.role == "assistant" then
      local lines = vim.split((msg.content:gsub("\r", "")), "\n", { plain = true })
      local blocks = ui.parse_fences(lines)
      local b = blocks[#blocks]
      if b then
        local code = {}
        for row = b.open + 1, (b.close or #lines + 1) - 1 do
          local lead = #lines[row]:match("^ *")
          code[#code + 1] = lines[row]:sub(math.min(lead, b.indent) + 1)
        end
        local where = to_clipboard(table.concat(code, "\n"))
        return notify(where and ("Copied %d lines to the %s."):format(#code, where)
          or "No clipboard tool found (install xclip or wl-clipboard). Use p to paste inside Neovim.")
      end
    end
  end
  notify("No code block in the conversation yet.", vim.log.levels.WARN)
end

---------------------------------------------------------------- entry -------

function M.open()
  remember_source()
  ui.open()
end

function M.toggle()
  if state.is_open() and vim.api.nvim_win_get_tabpage(state.win.chat) == vim.api.nvim_get_current_tabpage() then
    ui.close()
  else
    M.open()
  end
end

local function attach_keys(kind, buf)
  local function map(mode, lhs, rhs, desc)
    vim.keymap.set(mode, lhs, rhs, { buffer = buf, silent = true, nowait = true, desc = "AI HUD: " .. desc })
  end
  local both = { "n", "i" }

  map("n", "q", ui.close, "hide")
  map("n", "<Esc>", ui.close, "hide")
  map(both, "<C-l>", M.clear, "clear history")
  map(both, "<C-y>", M.copy_code, "copy last code block")
  map(both, "<C-s>", M.send, "send")
  map(both, "<C-c>", function()
    if not M.stop() then
      vim.cmd.stopinsert()
    end
  end, "stop generating")

  if kind == "chat" then
    map("n", "<Tab>", function() ui.focus("input") end, "to prompt")
    for _, lhs in ipairs({ "i", "a", "o", "I", "A" }) do
      map("n", lhs, function() ui.focus("input") end, "to prompt")
    end
  else
    map(both, "<Tab>", function() ui.focus("chat") end, "to chat")
    map(both, "<CR>", M.send, "send")
    map("i", "<C-j>", "<CR>", "new line")
    map("i", "<S-CR>", "<CR>", "new line")
    map("i", "<M-CR>", "<CR>", "new line")
    map(both, "<C-f>", function() M.attach("file") end, "attach file")
    map(both, "<C-g>", function() M.attach("selection") end, "attach selection")
    map(both, "<C-x>", M.drop_context, "drop context")
  end
end

local function command(o)
  if o.range > 0 then
    M.open()
    M.attach("selection", o.line1, o.line2)
  elseif o.args ~= "" then
    M.open()
  else
    return M.toggle()
  end
  if o.args ~= "" then
    vim.api.nvim_buf_set_lines(state.buf.input, 0, -1, false, { o.args })
    M.send()
  end
end

function M.setup(opts)
  if vim.fn.has("nvim-0.9") == 0 then
    return notify("ai_hud needs Neovim 0.9 or newer.", vim.log.levels.ERROR)
  end
  M.config = vim.tbl_deep_extend("force", defaults, opts or {})
  api.setup(M.config.api)
  ui.setup(M.config.ui, attach_keys)

  vim.api.nvim_create_user_command("AIChat", command, { range = true, nargs = "*", desc = "AI chat HUD" })

  local keys = M.config.keys
  if keys.toggle then
    vim.keymap.set("n", keys.toggle, M.toggle, { desc = "AI HUD: toggle" })
    vim.keymap.set("x", keys.toggle, function()
      local a, b = vim.fn.line("v"), vim.fn.line(".")
      vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "nx", false)
      M.open()
      M.attach("selection", math.min(a, b), math.max(a, b))
    end, { desc = "AI HUD: ask about selection" })
  end

  local group = vim.api.nvim_create_augroup("AIHud", { clear = true })
  if keys.colon_plus then
    -- `:+` is caught on the command line rather than mapped, so ":" itself gets no
    -- timeoutlen delay and which-key does not hijack it.
    vim.api.nvim_create_autocmd("CmdlineChanged", {
      group = group,
      pattern = ":",
      callback = function()
        -- ignore "+" fed by a mapping or script (state() only exists on 0.10+)
        local scripted = vim.fn.exists("*state") == 1 and vim.fn.state("m") ~= ""
        if vim.fn.getcmdline() == "+" and not scripted then
          vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<C-\\><C-n>", true, false, true), "n", false)
          vim.schedule(M.toggle)
        end
      end,
    })
  end
  vim.api.nvim_create_autocmd("ColorScheme", { group = group, callback = ui.set_highlights })
  vim.api.nvim_create_autocmd("VimResized", { group = group, callback = ui.relayout })
  vim.api.nvim_create_autocmd("WinEnter", { group = group, callback = function() vim.schedule(ui.decorate) end })
  vim.api.nvim_create_autocmd("WinClosed", { -- :q in either pane hides the whole HUD
    group = group,
    callback = function(ev)
      local win = tonumber(ev.match)
      if win == state.win.chat or win == state.win.input then
        vim.schedule(ui.close)
      end
    end,
  })
end

return M
