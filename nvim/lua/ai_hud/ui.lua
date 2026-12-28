-- ai_hud/ui.lua
-- Floating HUD: windows, highlights, spinner, Markdown formatting.

local state = require("ai_hud.state")
local api = require("ai_hud.api")

local M = {}

local ns = vim.api.nvim_create_namespace("ai_hud")
local ns_live = vim.api.nvim_create_namespace("ai_hud_live")
local ns_hint = vim.api.nvim_create_namespace("ai_hud_hint")
local uv = vim.uv or vim.loop
local SPINNER = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

local frame, timer = 1, nil
local last_start = 0 -- first buffer row of the newest message
local fences_hidden = false -- Neovim 0.11+ treesitter conceals whole ``` lines
local config, on_attach

-- Catppuccin Mocha
local C = {
  mauve = "#cba6f7", blue = "#89b4fa", lavender = "#b4befe", peach = "#fab387",
  green = "#a6e3a1", red = "#f38ba8", text = "#cdd6f4", overlay0 = "#6c7086",
  surface2 = "#585b70", surface0 = "#313244", base = "#1e1e2e",
}

function M.setup(opts, attach_keys)
  config, on_attach = opts, attach_keys
  M.set_highlights()
end

function M.set_highlights()
  local bg = config.transparent and "NONE" or C.base
  local groups = {
    AIHudNormal = { fg = C.text, bg = bg },
    AIHudBorder = { fg = C.surface2, bg = bg },
    AIHudBorderActive = { fg = C.mauve, bg = bg },
    AIHudTitle = { fg = C.mauve, bg = bg, bold = true },
    AIHudReady = { fg = C.green, bg = bg, bold = true },
    AIHudThinking = { fg = C.peach, bg = bg, bold = true },
    AIHudStreaming = { fg = C.blue, bg = bg, bold = true },
    AIHudError = { fg = C.red, bold = true },
    AIHudUser = { fg = C.blue, bg = C.surface0, bold = true },
    AIHudCore = { fg = C.mauve, bg = C.surface0, bold = true },
    AIHudDivider = { fg = C.surface2 },
    AIHudMeta = { fg = C.overlay0, italic = true },
    AIHudKey = { fg = C.lavender, bg = bg },
    AIHudHint = { fg = C.overlay0, bg = bg },
    AIHudPrompt = { fg = C.mauve, bold = true },
    AIHudCodeTag = { fg = C.lavender, bold = true },
    AIHudCodeBlock = { bg = config.code_bg or "NONE" },
    AIHudLink = { fg = C.blue, underline = true },
  }
  for name, spec in pairs(groups) do
    spec.default = true -- your colorscheme or config may override any of these
    vim.api.nvim_set_hl(0, name, spec)
  end
end

---------------------------------------------------------------- geometry ----

local function geometry()
  local cols, rows = vim.o.columns, vim.o.lines - vim.o.cmdheight
  local width = math.max(30, math.min(math.floor(cols * config.width), cols - 4))
  local total = math.max(12, math.min(math.floor(rows * config.height), rows - 1))
  local input_h = math.max(1, config.input_height)
  local chat_h = math.max(3, total - (input_h + 2) - config.gap - 2)
  total = chat_h + 2 + config.gap + input_h + 2
  local row = math.max(0, math.floor((rows - total) / 2))
  local col = math.max(0, math.floor((cols - width - 2) / 2))
  if config.position == "right" then
    col = math.max(0, cols - width - 4)
  end
  return { row = row, col = col, width = width, total = total, chat_h = chat_h, input_h = input_h }
end

---------------------------------------------------------------- chrome ------

local function dw(s)
  return vim.fn.strdisplaywidth(s)
end

local function chat_title(width, border)
  local left = " 󰚩 NEURAL.LINK // AI "
  local badge = ({
    ready = { " ● READY ", "AIHudReady" },
    thinking = { " " .. SPINNER[frame] .. " THINKING... ", "AIHudThinking" },
    streaming = { " 󰉁 STREAMING ", "AIHudStreaming" },
    error = { " 󰅚 ERROR ", "AIHudError" },
  })[state.status]
  local fill = width - dw(left) - dw(badge[1]) - 2
  if fill < 0 then
    return { badge }
  end
  return { { "─", border }, { left, "AIHudTitle" }, { ("─"):rep(fill), border }, badge, { "─", border } }
end

local function input_title(width, border)
  local chips = {}
  for _, a in ipairs(state.attachments) do
    local short = vim.fn.fnamemodify(a.name, ":t")
    chips[#chips + 1] = ("󰈙 %s:%d-%d"):format(short, a.first, a.last)
  end
  local left = #chips > 0 and (" " .. table.concat(chips, "  ") .. " ") or ""
  local right = " " .. api.label() .. " "
  local fill = width - dw(left) - dw(right) - 2
  if fill < 0 then
    right, fill = "", width - dw(left) - 2
  end
  if fill < 0 then
    left, fill = (" 󰈙 %d attached "):format(#chips), 0
  end
  local out = { { "─", border } }
  if left ~= "" then
    out[#out + 1] = { left, "AIHudKey" }
  end
  out[#out + 1] = { ("─"):rep(fill), border }
  if right ~= "" then
    out[#out + 1] = { right, "AIHudHint" }
  end
  out[#out + 1] = { "─", border }
  return out
end

local function footer(width)
  local items = { { "Tab", "Scroll" }, { "<C-y>", "Copy Code" }, { "<C-l>", "Clear" }, { "q", "Hide" } }
  if state.request then
    table.insert(items, 1, { "<C-c>", "Stop" })
  else
    vim.list_extend(items, { { "<C-f>", "+File" }, { "<C-g>", "+Selection" } })
  end
  local out, used = {}, 0
  for _, item in ipairs(items) do
    local w = dw(item[1]) + dw(item[2]) + 5
    if used + w > width - 2 then
      break
    end
    used = used + w
    vim.list_extend(out, {
      { " [", "AIHudHint" }, { item[1], "AIHudKey" }, { "] " .. item[2] .. " ", "AIHudHint" },
    })
  end
  return #out > 0 and out or nil
end

local function winhighlight(border)
  return table.concat({
    "Normal:AIHudNormal", "NormalNC:AIHudNormal", "NormalFloat:AIHudNormal",
    "FloatBorder:" .. border, "FoldColumn:AIHudNormal", "EndOfBuffer:AIHudNormal",
    "LineNr:AIHudNormal", "CursorLine:AIHudNormal",
    "@markup.link.label.markdown_inline:AIHudLink", "@markup.link.url.markdown_inline:AIHudLink",
  }, ",")
end

local function set_wo(win, name, value)
  vim.api.nvim_set_option_value(name, value, { scope = "local", win = win })
end

-- Refresh titles, badge, footer and the "active glow" on the focused pane.
function M.decorate()
  if not state.is_open() then
    return
  end
  local g = geometry()
  local current = vim.api.nvim_get_current_win()
  local function border_of(win)
    return win == current and "AIHudBorderActive" or "AIHudBorder"
  end

  local chat_border = border_of(state.win.chat)
  vim.api.nvim_win_set_config(state.win.chat, {
    relative = "editor", row = g.row, col = g.col, width = g.width, height = g.chat_h,
    title = chat_title(g.width, chat_border), title_pos = "left",
  })
  set_wo(state.win.chat, "winhighlight", winhighlight(chat_border))

  local input_border = border_of(state.win.input)
  local cfg = {
    relative = "editor", row = g.row + g.chat_h + 2 + config.gap, col = g.col,
    width = g.width, height = g.input_h,
    title = input_title(g.width, input_border), title_pos = "left",
  }
  local hints = footer(g.width)
  if hints and vim.fn.has("nvim-0.10") == 1 then
    cfg.footer, cfg.footer_pos = hints, "center"
  elseif hints and #state.attachments == 0 then
    cfg.title, cfg.title_pos = hints, "center" -- 0.9 has no window footers
  end
  vim.api.nvim_win_set_config(state.win.input, cfg)
  set_wo(state.win.input, "winhighlight", winhighlight(input_border))
end

---------------------------------------------------------------- markdown ----

--- Find fenced code blocks. Returns { {open, close?, indent, lang, fence} } (1-based rows).
function M.parse_fences(lines)
  local blocks, open = {}, nil
  for i, line in ipairs(lines) do
    local indent, fence, info = line:match("^(%s*)(```+)(.*)$")
    if not fence then
      indent, fence, info = line:match("^(%s*)(~~~+)(.*)$")
    end
    if open then
      if fence and fence:sub(1, 1) == open.fence:sub(1, 1) and #fence >= #open.fence and vim.trim(info) == "" then
        open.close, open = i, nil
      end
    elseif fence and not (fence:sub(1, 1) == "`" and info:find("`")) then
      open = { open = i, indent = #indent, fence = fence, lang = info:match("^%s*([%w_+#.-]*)") }
      blocks[#blocks + 1] = open
    end
  end
  return blocks
end

local function split(text)
  return vim.split((text:gsub("\r", "")), "\n", { plain = true })
end

local function message_block(msg, index, width)
  local lines, marks = {}, {}
  local function add(text, hl)
    lines[#lines + 1] = text
    if hl then
      marks[#marks + 1] = { row = #lines - 1, hl = hl }
    end
  end

  if index > 1 then
    add("")
    add(("─"):rep(width), "AIHudDivider")
    add("")
  end
  if msg.role == "user" then
    add(" ❯ YOU ", "AIHudUser")
    for _, a in ipairs(msg.attachments or {}) do
      add((" 󰈙 %s · lines %d-%d"):format(a.name, a.first, a.last), "AIHudMeta")
    end
  else
    add(" 󱜚 CORE ", "AIHudCore")
  end
  add("")

  local body = split(msg.content)
  local blocks = M.parse_fences(body)
  local unclosed = blocks[#blocks]
  if unclosed and not unclosed.close then
    -- keep a half-streamed block from swallowing everything after it
    body[#body + 1] = (" "):rep(unclosed.indent) .. unclosed.fence
    unclosed.close = #body
  end
  local offset = #lines
  vim.list_extend(lines, body)

  for _, b in ipairs(blocks) do
    for i = b.open, b.close do
      marks[#marks + 1] = { row = offset + i - 1, line_hl = "AIHudCodeBlock" }
    end
    local tag = "󰅩 " .. (b.lang ~= "" and b.lang or "code")
    if fences_hidden then -- the fence lines vanish, so tag the first code line instead
      if b.close > b.open + 1 then
        marks[#marks + 1] = { row = offset + b.open, tag = tag .. " " }
      end
    else
      local pad = math.max(0, dw(body[b.open]) - b.indent - dw(tag))
      marks[#marks + 1] = { row = offset + b.open - 1, col = b.indent, overlay = tag .. (" "):rep(pad) }
      marks[#marks + 1] = { row = offset + b.close - 1, col = b.indent, overlay = (" "):rep(#b.fence) }
    end
  end

  if msg.error then
    add("")
    for _, line in ipairs(split(msg.error)) do
      add(" 󰅚 " .. line, "AIHudError")
    end
  elseif msg.stopped then
    add("")
    add(" 󰓛 stopped", "AIHudMeta")
  end
  return lines, marks
end

local function welcome()
  local lines = {
    "",
    " 󱜚  NEURAL.LINK established",
    "",
    "    model     " .. api.label(),
    "",
    "    <CR>      send            <C-j>   new line",
    "    <C-f>     attach file     <C-g>   attach last selection",
    "    <C-x>     drop context    <Tab>   jump between panes",
  }
  local marks = { { row = 1, hl = "AIHudCore" } }
  for row = 3, #lines - 1 do
    marks[#marks + 1] = { row = row, hl = "AIHudMeta" }
  end
  return lines, marks
end

local function put(buf, first, last, lines, marks)
  vim.bo[buf].modifiable = true
  vim.api.nvim_buf_clear_namespace(buf, ns, first, last)
  vim.api.nvim_buf_set_lines(buf, first, last, false, lines)
  vim.bo[buf].modifiable = false
  for _, m in ipairs(marks) do
    local row = first + m.row
    if m.hl then
      vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { end_col = #lines[m.row + 1], hl_group = m.hl, priority = 200 })
    elseif m.line_hl then
      vim.api.nvim_buf_set_extmark(buf, ns, row, 0, { line_hl_group = m.line_hl })
    elseif m.tag then
      vim.api.nvim_buf_set_extmark(buf, ns, row, 0, {
        virt_text = { { m.tag, "AIHudCodeTag" } }, virt_text_pos = "right_align", hl_mode = "combine",
      })
    else
      vim.api.nvim_buf_set_extmark(buf, ns, row, m.col, {
        virt_text = { { m.overlay, "AIHudCodeTag" } }, virt_text_pos = "overlay", hl_mode = "combine",
      })
    end
  end
end

-- Follow the stream unless you are reading further up in the chat pane.
local function following()
  if not state.is_open() or vim.api.nvim_get_current_win() ~= state.win.chat then
    return true
  end
  return vim.api.nvim_win_get_cursor(state.win.chat)[1] >= vim.api.nvim_buf_line_count(state.buf.chat) - 1
end

local function scroll_bottom()
  if state.valid_win(state.win.chat) then
    local n = vim.api.nvim_buf_line_count(state.buf.chat)
    local last = vim.api.nvim_buf_get_lines(state.buf.chat, n - 1, n, false)[1]
    vim.api.nvim_win_set_cursor(state.win.chat, { n, #last })
  end
end

-- Spinner under CORE while waiting, block cursor while streaming.
local function live()
  local buf = state.buf.chat
  if not state.valid_buf(buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, ns_live, 0, -1)
  local chunk
  if state.status == "thinking" then
    chunk = { " " .. SPINNER[frame] .. " uplink in progress…", "AIHudThinking" }
  elseif state.status == "streaming" then
    chunk = { "▍", "AIHudCore" }
  end
  if chunk then
    local row = vim.api.nvim_buf_line_count(buf) - 1
    vim.api.nvim_buf_set_extmark(buf, ns_live, row, 0, { virt_text = { chunk }, virt_text_pos = "eol" })
  end
end

local function text_width()
  return math.max(10, geometry().width - 2)
end

function M.render()
  local buf = state.buf.chat
  if not state.valid_buf(buf) then
    return
  end
  local lines, marks = {}, {}
  if #state.messages == 0 then
    lines, marks = welcome()
    last_start = 0
  else
    for i, msg in ipairs(state.messages) do
      local l, m = message_block(msg, i, text_width())
      last_start = #lines
      for _, mark in ipairs(m) do
        mark.row = mark.row + #lines
        marks[#marks + 1] = mark
      end
      vim.list_extend(lines, l)
    end
  end
  put(buf, 0, -1, lines, marks)
  live()
  if #state.messages > 0 then
    scroll_bottom()
  end
end

-- Cheap redraw during streaming: only the newest message is rewritten.
function M.update_last()
  local buf = state.buf.chat
  if not state.valid_buf(buf) or #state.messages == 0 then
    return
  end
  local follow = following()
  local lines, marks = message_block(state.messages[#state.messages], #state.messages, text_width())
  put(buf, last_start, -1, lines, marks)
  live()
  if follow then
    scroll_bottom()
  end
end

---------------------------------------------------------------- status ------

local function stop_timer()
  if timer then
    timer:stop()
    timer:close()
    timer = nil
  end
end

function M.set_status(status)
  state.status = status
  if status ~= "thinking" then
    stop_timer()
  elseif not timer then
    timer = uv.new_timer()
    timer:start(90, 90, vim.schedule_wrap(function()
      if state.status == "thinking" then
        frame = frame % #SPINNER + 1
        M.decorate()
        live()
      end
    end))
  end
  M.decorate()
  live()
end

---------------------------------------------------------------- buffers -----

function M.prompt_column()
  if vim.v.lnum == 1 and vim.v.virtnum == 0 then
    return "%#AIHudPrompt# 󰚩 ❯ "
  end
  return "%#AIHudPrompt#     "
end

function M.placeholder()
  local buf = state.buf.input
  if not state.valid_buf(buf) then
    return
  end
  vim.api.nvim_buf_clear_namespace(buf, ns_hint, 0, -1)
  local lines = vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  if #lines == 1 and lines[1] == "" then
    vim.api.nvim_buf_set_extmark(buf, ns_hint, 0, 0, {
      virt_text = { { "Ask anything…", "AIHudMeta" } }, virt_text_pos = "overlay",
    })
  end
end

local function scratch(filetype)
  local buf = vim.api.nvim_create_buf(false, true)
  vim.bo[buf].bufhidden = "hide"
  vim.bo[buf].swapfile = false
  -- keep other plugins' decorations and completion out of the HUD
  for name, value in pairs({
    completion = false, copilot_enabled = false, minipairs_disable = true,
    miniindentscope_disable = true, snacks_indent = false, snacks_scroll = false, snacks_words = false,
  }) do
    vim.b[buf][name] = value
  end
  if filetype then
    vim.bo[buf].filetype = filetype
  end
  return buf
end

local function ensure_buffers()
  if not state.valid_buf(state.buf.backdrop) then
    state.buf.backdrop = scratch()
  end
  if not state.valid_buf(state.buf.chat) then
    local buf = scratch()
    state.buf.chat = buf
    pcall(vim.treesitter.language.register, "markdown", "aihud")
    vim.bo[buf].filetype = "aihud"
    local has_ts = pcall(vim.treesitter.start, buf, "markdown")
    fences_hidden = has_ts and vim.fn.has("nvim-0.11") == 1
    if not has_ts then
      vim.g.markdown_fenced_languages = vim.g.markdown_fenced_languages
        or { "python", "lua", "c", "cpp", "bash=sh", "javascript", "json" }
      vim.bo[buf].syntax = "markdown"
    end
    vim.bo[buf].modifiable = false
    on_attach("chat", buf)
  end
  if not state.valid_buf(state.buf.input) then
    local buf = scratch("aihud_input")
    state.buf.input = buf
    on_attach("input", buf)
    vim.api.nvim_create_autocmd({ "TextChanged", "TextChangedI", "TextChangedP" }, {
      buffer = buf, callback = M.placeholder,
    })
    vim.api.nvim_create_autocmd("InsertEnter", {
      buffer = buf,
      callback = function()
        vim.schedule(function() -- nvim-cmp users (blink.cmp honours b:completion)
          if package.loaded["cmp"] and vim.api.nvim_get_current_buf() == buf then
            require("cmp").setup.buffer({ enabled = false })
          end
        end)
      end,
    })
  end
end

---------------------------------------------------------------- windows -----

local function open_win(buf, enter, cfg)
  -- No style = "minimal": Neovim 0.9 re-applies it on every title update, which would
  -- wipe the prompt column and padding. The same options are set by hand below.
  cfg.relative = "editor"
  local win = vim.api.nvim_open_win(buf, enter, cfg)
  for name, value in pairs({
    winblend = config.transparent and 0 or config.winblend,
    winhighlight = winhighlight("AIHudBorder"),
    number = false, relativenumber = false, cursorline = false, cursorcolumn = false,
    signcolumn = "no", foldcolumn = "0", colorcolumn = "", list = false, fillchars = "eob: ",
    statuscolumn = "", winbar = "", spell = false, foldenable = false,
  }) do
    set_wo(win, name, value)
  end
  if vim.fn.exists("+winfixbuf") == 1 then
    set_wo(win, "winfixbuf", true)
  end
  return win
end

function M.close()
  local inside = state.is_hud_win(vim.api.nvim_get_current_win())
  if inside and vim.api.nvim_get_mode().mode:sub(1, 1) == "i" then
    vim.cmd.stopinsert()
  end
  local wins = state.win
  state.win = {}
  if inside and state.valid_win(state.source.win) then
    vim.api.nvim_set_current_win(state.source.win)
  end
  for _, win in pairs(wins) do
    pcall(vim.api.nvim_win_close, win, true)
  end
end

function M.focus(pane)
  if not state.is_open() then
    return
  end
  if pane == "input" then
    vim.api.nvim_set_current_win(state.win.input)
    vim.cmd("startinsert!")
  else
    vim.cmd.stopinsert()
    vim.api.nvim_set_current_win(state.win.chat)
  end
  M.decorate()
end

function M.open()
  if state.is_open() then
    if vim.api.nvim_win_get_tabpage(state.win.chat) == vim.api.nvim_get_current_tabpage() then
      M.focus("input")
      return
    end
  end
  if next(state.win) then
    M.close() -- left open in another tab page, or only partly closed
  end
  ensure_buffers()
  local g = geometry()

  -- blank layer so code behind the HUD does not show through the gap between panes
  state.win.backdrop = open_win(state.buf.backdrop, false, {
    row = g.row, col = g.col, width = g.width + 2, height = g.total, focusable = false, zindex = 39,
  })
  state.win.chat = open_win(state.buf.chat, false, {
    row = g.row, col = g.col, width = g.width, height = g.chat_h, border = "rounded", zindex = 40,
  })
  state.win.input = open_win(state.buf.input, true, {
    row = g.row + g.chat_h + 2 + config.gap, col = g.col, width = g.width, height = g.input_h,
    border = "rounded", zindex = 41,
  })

  local chat, input = state.win.chat, state.win.input
  for name, value in pairs({
    wrap = true, linebreak = true, breakindent = true, foldcolumn = "1",
    conceallevel = 2, concealcursor = "", fillchars = "eob: ,fold: ,foldopen: ,foldclose: ,foldsep: ",
  }) do
    set_wo(chat, name, value)
  end
  for name, value in pairs({
    wrap = true, linebreak = true, number = true, fillchars = "eob: ",
    statuscolumn = "%{%v:lua.require'ai_hud.ui'.prompt_column()%}",
  }) do
    set_wo(input, name, value)
  end

  M.render()
  M.placeholder()
  M.focus("input")
end

function M.relayout()
  if not state.is_open() then
    return
  end
  local g = geometry()
  if state.valid_win(state.win.backdrop) then
    vim.api.nvim_win_set_config(state.win.backdrop, {
      relative = "editor", row = g.row, col = g.col, width = g.width + 2, height = g.total,
    })
  end
  M.decorate()
  M.render()
end

return M
