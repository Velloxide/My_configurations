-- pyc.lua v3 : Python "under the hood" cockpit for C programmers (Neovim 0.10+, curl, python3)
-- Real nvim splits, your colorscheme, resizable with keys or mouse.
local MODEL = vim.env.GEMINI_MODEL or "gemini-3.1-flash-lite"
local URL = "https://generativelanguage.googleapis.com/v1beta/openai/chat/completions"
local CACHE = vim.fn.stdpath("cache") .. "/pyc/"
local SIZE_FILE = vim.fn.stdpath("data") .. "/pyc-sizes.json"
local NS = vim.api.nvim_create_namespace("pyc") -- concept lines in the code box
local NS_HEAD = vim.api.nvim_create_namespace("pyc_head") -- headers in list / text

local LANGS = {
  {
    id = "DARIJA",
    ask = "Moroccan Darija written ONLY in Latin letters with digits (3, 7, 9), casual, the way a 42 student chats, "
      .. "for example 'had la boucle kat3awed 3 merrat w katzid f res'. Never use Arabic script. "
      .. "Keep code and technical words in English",
    h = { "CHNO KAYDIR", "CHNO WA9E3 LTE7T", "FAKH DYAL C" },
  },
  { id = "EN", ask = "simple English", h = { "WHAT IT DOES", "UNDER THE HOOD", "C PROGRAMMER TRAP" } },
}

local SPLIT = [[Split the SELECTED code into its concepts (2 to 8), in order, covering every line.
Reply ONLY with JSON: {"parts":[{"title":"max 20 chars","from":1,"to":2,
"what":"what it does, each function explained","hood":"CPython: objects, refcount, memory, bytecode, with a small ASCII memory drawing",
"c":"C equivalent with short comments","trap":"mistake a C programmer would make"}]}
"from" and "to" are the line numbers shown in SELECTED.]]

-- Runs the real code and records variables after every line
local TRACER = [[
import sys, io, json, inspect
path = sys.argv[1]
steps, prev, out, called = [], {}, io.StringIO(), []
def trace(frame, event, arg):
    if frame.f_code.co_filename != path:
        return None
    key = id(frame)
    if event == "call" and frame.f_code.co_name != "<module>":
        called.append(1)
    if event in ("line", "return") and key in prev:
        seen = {k: repr(v)[:60] for k, v in frame.f_locals.items() if not k.startswith("__") and not callable(v) and not inspect.ismodule(v)}
        steps.append({"line": prev[key], "vars": seen, "out": out.getvalue()})
        if len(steps) >= 300:
            raise RuntimeError("stopped after 300 steps (infinite loop?)")
    if event == "line":
        prev[key] = frame.f_lineno
    elif event == "return":
        prev.pop(key, None)
    return trace
err, real, ns = "", sys.stdout, {"__name__": "__main__"}
sys.stdout = out
try:
    code = compile(open(path).read(), path, "exec")
    sys.settrace(trace)
    exec(code, ns)
    if not called:
        for f in list(ns.values()):
            if inspect.isfunction(f) and f.__code__.co_filename == path and not inspect.signature(f).parameters:
                f()
                break
except BaseException as e:
    err = type(e).__name__ + ": " + str(e)
sys.settrace(None)
sys.stdout = real
print(json.dumps({"steps": steps, "err": err}))
]]

local HELP = [[
● RESIZE (f window li nta fiha)
<  >   wla Ctrl ← →    sghar / kber l3erd
-  +   wla Ctrl ↓ ↑    sghar / kber toul
=                      rje3 sizes l'asliyin
mouse                  jbed l7doud bin les windows
z                      zoom (3awed z bach tkhrej)

● NAVIGATION
Tab / S-Tab            concept li moraha / li 9blha (wla step f RUN)
1 2 3 4                mchi l concepts, python, explication, C
Enter / click          khtar concept men list
c                      khbi / beyyen C

● LEARN
r                      RUN step by step (3awed r bach tkhrej)
m                      cherr7 lia kter
x                      quiz (jawb b ?)
?                      sowel li bghiti
a                      DARIJA / EN
e                      export notes l ~/pyc-notes
H                      had l help
q                      khroj]]

-- title color of each box, taken from your colorscheme
local ACCENT = { list = "Function", code = "String", text = "Keyword", c = "Type", ask = "Constant" }
local FILETYPE = { list = "pyctext", code = "python", text = "pyctext", c = "c", ask = "pyctext" }

local function load_sizes()
  local ok, saved = pcall(function()
    return vim.json.decode(table.concat(vim.fn.readfile(SIZE_FILE), "\n"))
  end)
  -- ratios of the screen; code = nil means "fit the selection"
  return vim.tbl_extend("force", { list = 0.12, c = 0.40 }, (ok and type(saved) == "table") and saved or {})
end

local S = {
  wins = {},
  bufs = {},
  parts = {},
  i = 1,
  id = 0,
  lang = 1,
  step = 1,
}

local function str(v)
  if type(v) == "table" then
    return table.concat(vim.tbl_map(str, v), "\n")
  end
  return type(v) == "string" and v or ""
end

local function rules()
  return "You teach Python to a C expert (42 Common Core). Be exact, say when something is a CPython detail. "
    .. "If code has a bug, give a hint, not the solution. No markdown. Write explanations in "
    .. LANGS[S.lang].ask
    .. ". "
end

---------------------------------------------------------------- look

local function highlights()
  local function get(name)
    return vim.api.nvim_get_hl(0, { name = name, link = false })
  end
  local dark = get("Normal").bg or 0x1a1b26 -- transparent terminals have no bg
  for name, group in pairs(ACCENT) do
    local color = get(group).fg
    local value = color and { fg = dark, bg = color, bold = true } or { link = "PmenuSel" }
    vim.api.nvim_set_hl(0, "PycTitle_" .. name, value)
  end
  local links = {
    PycTitleNC = "Comment",
    PycSep = "Comment",
    PycHead = "Function",
    PycTrap = "DiagnosticWarn",
    PycSel = "Visual",
    PycLine = "Visual",
  }
  for group, target in pairs(links) do
    vim.api.nvim_set_hl(0, group, { link = target })
  end
end

local function title(name, text)
  local b = S.bufs[name]
  if b and vim.api.nvim_buf_is_valid(b) then
    vim.b[b].pyc_title = text
    vim.cmd("redrawstatus!")
  end
end

local function put(name, text)
  local b = S.bufs[name]
  if not (b and vim.api.nvim_buf_is_valid(b)) then
    return
  end
  local lines = vim.split(text, "\n")
  vim.bo[b].modifiable = true
  vim.api.nvim_buf_set_lines(b, 0, -1, false, lines)
  vim.bo[b].modifiable = false
  if name ~= "text" and name ~= "list" then
    return
  end
  vim.api.nvim_buf_clear_namespace(b, NS_HEAD, 0, -1)
  for i, line in ipairs(lines) do
    local group = (line:find("^ ▶") and "PycSel")
      or (line:find("^▲") and "PycTrap")
      or ((line:find("^◆") or line:find("^●")) and "PycHead")
    if group then
      vim.api.nvim_buf_set_extmark(b, NS_HEAD, i - 1, 0, { end_col = #line, hl_group = group })
    end
  end
end

local function style(win, name)
  local bar = "%{%g:actual_curwin==win_getid()?'%#PycTitle_"
    .. name
    .. "#':'%#PycTitleNC#'%} %{get(b:,'pyc_title','')} %*"
  if name == "text" then
    bar = bar .. "%=%#PycTitleNC#H help "
  end
  local options = {
    number = name == "code" and S.number,
    relativenumber = name == "code" and S.relativenumber,
    cursorline = name == "list",
    signcolumn = "no",
    foldcolumn = "0",
    statuscolumn = "",
    colorcolumn = "",
    spell = false,
    list = false,
    wrap = true,
    linebreak = true,
    rightleft = false,
    fillchars = "eob: ",
    winbar = bar,
    winhighlight = "WinBar:Normal,WinBarNC:Normal,WinSeparator:PycSep",
    winfixwidth = name == "list",
    winfixheight = name == "ask",
  }
  for option, value in pairs(options) do
    vim.api.nvim_set_option_value(option, value, { win = win, scope = "local" })
  end
end

---------------------------------------------------------------- content

local function mark(from, to)
  local b = S.bufs.code
  if not b then
    return
  end
  local n = vim.api.nvim_buf_line_count(b)
  from = math.max(1, math.min(tonumber(from) or 1, n))
  vim.api.nvim_buf_clear_namespace(b, NS, 0, -1)
  for l = from, math.min(tonumber(to) or from, n) do
    vim.api.nvim_buf_set_extmark(b, NS, l - 1, 0, { line_hl_group = "PycLine" })
  end
  for _, w in ipairs(vim.fn.win_findbuf(b)) do
    vim.api.nvim_win_set_cursor(w, { from, 0 })
  end
end

local function render()
  local p = S.parts[S.i]
  if not p or S.trace then
    return
  end
  S.help = false
  local list = {}
  for i, x in ipairs(S.parts) do
    vim.list_extend(list, { (i == S.i and " ▶ " or "   ") .. i .. ". " .. str(x.title), "" })
  end
  list[#list + 1] = " " .. string.rep("▰", S.i) .. string.rep("▱", #S.parts - S.i) .. " " .. S.i .. "/" .. #S.parts
  put("list", table.concat(list, "\n"))
  local h = LANGS[S.lang].h
  put(
    "text",
    table.concat(
      { "◆ " .. h[1], str(p.what), "", "◆ " .. h[2], str(p.hood), "", "▲ " .. h[3], str(p.trap) },
      "\n"
    ) .. (p.extra or "")
  )
  put("c", str(p.c))
  mark(p.from, p.to)
  title("ask", "ASK ABOUT: " .. str(p.title))
end

local function spinner()
  local frames, n = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧" }, 0
  local timer = vim.uv.new_timer()
  timer:start(
    0,
    90,
    vim.schedule_wrap(function()
      if not timer:is_closing() then
        n = n + 1
        title("text", frames[n % #frames + 1] .. " SCANNING MEMORY")
      end
    end)
  )
  return function()
    if not timer:is_closing() then
      timer:close()
    end
    title("text", "UNDER THE HOOD")
  end
end

local function ask(system, user, json, done)
  local key = vim.env.GEMINI_API_KEY
  if not key or key == "" then
    return put("text", "No GEMINI_API_KEY. Set it in fish, restart nvim.")
  end
  local body, id = vim.fn.tempname(), S.id
  vim.fn.writefile({
    vim.json.encode({
      model = MODEL,
      response_format = json and { type = "json_object" } or nil,
      messages = { { role = "system", content = system }, { role = "user", content = user } },
    }),
  }, body)
  local stop = spinner()
  local cmd = {
    "curl",
    "-sS",
    "--max-time",
    "120",
    URL,
    "-H",
    "Content-Type: application/json",
    "-H",
    "@-",
    "--data-binary",
    "@" .. body,
  }
  vim.system(
    cmd,
    { stdin = "Authorization: Bearer " .. key, text = true },
    vim.schedule_wrap(function(res)
      os.remove(body)
      stop()
      if id ~= S.id then
        return
      end
      if res.code ~= 0 then
        return put("text", "curl error:\n" .. str(res.stderr))
      end
      local ok, data = pcall(vim.json.decode, res.stdout)
      if ok and data[1] then
        data = data[1]
      end
      local choice = ok and data.choices and data.choices[1]
      if not choice then
        return put("text", "API error (429 = wait a bit):\n" .. str(res.stdout))
      end
      done(str(choice.message.content))
    end)
  )
end

local function analyze()
  S.id, S.parts, S.i, S.trace = S.id + 1, {}, 1, nil
  title("code", "PYTHON  " .. S.name .. ".py  [" .. LANGS[S.lang].id .. "]")
  put("code", S.src)
  put("list", "")
  put("c", "")
  put("text", "> booting analyzer...\n> reading your code...")
  local numbered = {}
  for n, line in ipairs(vim.split(S.src, "\n")) do
    numbered[n] = n .. "| " .. line
  end
  local system = rules() .. SPLIT
  local user = "FILE:\n" .. S.file .. "\n\nSELECTED:\n" .. table.concat(numbered, "\n") .. S.question
  local cache = CACHE .. vim.fn.sha256(MODEL .. system .. user) .. ".json"
  local function use(content)
    local ok, data = pcall(vim.json.decode, (content:gsub("^%s*```%w*", ""):gsub("```%s*$", "")))
    if not ok or type(data) ~= "table" or type(data.parts) ~= "table" then
      put("text", content)
      return false
    end
    S.parts = data.parts
    render()
    return true
  end
  if vim.fn.filereadable(cache) == 1 then
    return use(table.concat(vim.fn.readfile(cache), "\n"))
  end
  ask(system, user, true, function(content)
    if use(content) then
      vim.fn.mkdir(CACHE, "p")
      vim.fn.writefile(vim.split(content, "\n"), cache)
    end
  end)
end

local function follow(question, label)
  local p = S.parts[S.i]
  if not p or S.trace or not question or question == "" then
    return
  end
  local history = (p.extra or "") .. "\n\n● " .. (label or question) .. "\n"
  p.extra = history .. "..."
  render()
  local user = "CODE:\n"
    .. S.src
    .. "\nCONCEPT: "
    .. str(p.title)
    .. "\nHISTORY:"
    .. history
    .. "\nREQUEST: "
    .. question
  ask(rules() .. "Answer with a small example.", user, false, function(reply)
    p.extra = history .. reply
    if S.parts[S.i] == p then
      render()
      for _, w in ipairs(vim.fn.win_findbuf(S.bufs.text)) do
        vim.api.nvim_win_set_cursor(w, { vim.api.nvim_buf_line_count(S.bufs.text), 0 })
      end
    end
  end)
end

local function show_step()
  local t = S.trace
  local s, old = t.steps[S.step], t.steps[S.step - 1]
  local names = vim.tbl_keys(s.vars)
  table.sort(names)
  local lines = { "● STEP " .. S.step .. "/" .. #t.steps .. "   line " .. s.line, "", "◆ MEMORY" }
  for _, k in ipairs(names) do
    local changed = not old or old.vars[k] ~= s.vars[k]
    lines[#lines + 1] = string.format("   %-10s ──▶ [ %s ]%s", k, s.vars[k], changed and "  ★" or "")
  end
  vim.list_extend(lines, { "", "◆ OUTPUT", s.out })
  if S.step == #t.steps and str(t.err) ~= "" then
    lines[#lines + 1] = "\n▲ " .. t.err
  end
  S.help = false
  put("text", table.concat(lines, "\n"))
  mark(s.line, s.line)
end

local function run()
  if S.trace then
    S.trace = nil
    put("code", S.src)
    return render()
  end
  vim.ui.input({ prompt = "Values for input(), comma separated: " }, function(inputs)
    if not inputs then
      return
    end
    local tmp, id = vim.fn.tempname() .. ".py", S.id
    vim.fn.writefile(vim.split(S.file, "\n"), tmp)
    local opts = { stdin = (inputs:gsub(",", "\n")) .. "\n", text = true, timeout = 5000, cwd = S.dir }
    vim.system(
      { "python3", "-c", TRACER, tmp },
      opts,
      vim.schedule_wrap(function(res)
        os.remove(tmp)
        if id ~= S.id then
          return
        end
        local ok, data = pcall(vim.json.decode, res.stdout)
        if not ok or #data.steps == 0 then
          return put("text", "Nothing to trace:\n" .. str(res.stderr) .. (ok and str(data.err) or ""))
        end
        S.trace, S.step = data, 1
        put("code", S.file)
        show_step()
      end)
    )
  end)
end

local function move(d)
  if S.trace then
    S.step = math.max(1, math.min(#S.trace.steps, S.step + d))
    return show_step()
  end
  if #S.parts > 0 then
    S.i = (S.i - 1 + d) % #S.parts + 1
    render()
  end
end

local function export()
  if #S.parts == 0 then
    return
  end
  local out = { "# " .. S.name }
  for _, p in ipairs(S.parts) do
    vim.list_extend(out, {
      "## " .. str(p.title),
      str(p.what),
      str(p.hood),
      "Trap: " .. str(p.trap),
      "```c\n" .. str(p.c) .. "\n```" .. (p.extra or ""),
    })
  end
  local dir = vim.fn.expand("~/pyc-notes/") -- outside your 42 repo
  vim.fn.mkdir(dir, "p")
  vim.fn.writefile(vim.split(table.concat(out, "\n\n"), "\n"), dir .. S.name .. ".md")
  vim.notify("saved " .. dir .. S.name .. ".md")
end

---------------------------------------------------------------- windows and sizes

-- name of the box the cursor is in (also works inside the zoom tab)
local function current()
  local here = vim.api.nvim_get_current_buf()
  for name, b in pairs(S.bufs) do
    if b == here then
      return name
    end
  end
end

local function width(win)
  return vim.api.nvim_win_get_width(win)
end

local function apply_sizes()
  local w, W, H = S.wins, vim.o.columns, vim.o.lines
  local function cells(ratio, total)
    return math.floor(ratio * total + 0.5)
  end
  vim.api.nvim_win_set_width(w.list, math.max(16, cells(S.size.list, W)))
  vim.api.nvim_win_set_height(w.ask, 2) -- title + prompt
  local fit = math.max(9, math.min(select(2, S.src:gsub("\n", "")) + 3, math.floor(H * 0.45)))
  vim.api.nvim_win_set_height(w.code, S.size.code and cells(S.size.code, H) or fit)
  if w.c then
    vim.api.nvim_win_set_width(w.c, math.max(20, cells(S.size.c, W - width(w.list))))
  end
end

local function remember_sizes()
  local w, W = S.wins, vim.o.columns
  S.size.list = width(w.list) / W
  S.size.code = vim.api.nvim_win_get_height(w.code) / vim.o.lines
  if w.c then
    S.size.c = width(w.c) / (W - width(w.list))
  end
end

local function save_sizes()
  vim.fn.mkdir(vim.fn.fnamemodify(SIZE_FILE, ":h"), "p")
  vim.fn.writefile({ vim.json.encode(S.size) }, SIZE_FILE)
end

-- grow (dw, dh > 0) or shrink the box you are in
local function resize(dw, dh)
  return function()
    local name, w = current(), S.wins
    if not name or S.zoom then
      return
    end
    local function wider(win, d)
      vim.api.nvim_win_set_width(win, math.max(12, width(win) + d))
    end
    local function taller(win, d)
      vim.api.nvim_win_set_height(win, math.max(3, vim.api.nvim_win_get_height(win) + d))
    end
    if dw ~= 0 then
      if name == "list" or name == "c" or (name == "text" and w.c) then
        wider(w[name], dw)
      else -- python, ask, or text without C: take the space from the list
        wider(w.list, -dw)
      end
    end
    if dh ~= 0 and name ~= "list" then
      if name == "code" or name == "ask" then
        taller(w[name], dh)
      else -- text and C share a row: move the line under python
        taller(w.code, -dh)
      end
    end
  end
end

local function reset_sizes()
  if S.zoom then
    return
  end
  S.size = { list = 0.12, c = 0.40 }
  apply_sizes()
  save_sizes()
end

local function zoom()
  if S.zoom then
    local z = S.zoom
    S.zoom = nil
    if vim.api.nvim_win_is_valid(z) then
      local b = vim.api.nvim_win_get_buf(z)
      vim.api.nvim_win_close(z, true)
      for name, buf in pairs(S.bufs) do
        if buf == b and S.wins[name] then
          vim.api.nvim_set_current_win(S.wins[name])
        end
      end
    end
  elseif current() then
    vim.cmd("tab split")
    S.zoom = vim.api.nvim_get_current_win()
  end
end

local function open_box(name, direction, of)
  local win = vim.api.nvim_open_win(S.bufs[name], false, { split = direction, win = of })
  S.wins[name] = win
  style(win, name)
end

local function toggle_c()
  if S.zoom then
    zoom()
  end
  if S.wins.c then
    remember_sizes()
    local w = S.wins.c
    S.wins.c = nil
    vim.api.nvim_set_current_win(S.wins.text)
    vim.api.nvim_win_close(w, true)
  else
    open_box("c", "right", S.wins.text)
    vim.api.nvim_win_set_width(S.wins.c, math.max(20, math.floor(S.size.c * (vim.o.columns - width(S.wins.list)))))
  end
end

local function focus(name)
  local zoomed = S.zoom
  if zoomed then
    zoom()
  end
  if name == "c" and not S.wins.c then
    toggle_c()
  end
  vim.api.nvim_set_current_win(S.wins[name])
  if zoomed then
    zoom()
  end
end

local function close(keep_sizes)
  if not next(S.wins) then
    return
  end
  if S.zoom then
    zoom()
  end
  if keep_sizes then
    remember_sizes()
    save_sizes()
  end
  local wins, bufs = S.wins, S.bufs
  S.wins, S.bufs, S.id, S.trace = {}, {}, S.id + 1, nil
  for _, w in pairs(wins) do
    pcall(vim.api.nvim_win_close, w, true)
  end
  for _, b in pairs(bufs) do
    pcall(vim.api.nvim_buf_delete, b, { force = true })
  end
  for option, value in pairs(S.saved) do
    vim.o[option] = value
  end
  pcall(vim.api.nvim_set_current_win, S.source)
end

local function keys(b, name)
  local function map(key, fn)
    vim.keymap.set("n", key, fn, { buffer = b, nowait = true })
  end
  map("q", function()
    close(true)
  end)
  map("<Esc>", function()
    close(true)
  end)
  map("<Tab>", function()
    move(1)
  end)
  map("<S-Tab>", function()
    move(-1)
  end)
  map("<", resize(-4, 0))
  map(">", resize(4, 0))
  map("-", resize(0, -2))
  map("+", resize(0, 2))
  map("<C-Left>", resize(-4, 0))
  map("<C-Right>", resize(4, 0))
  map("<C-Down>", resize(0, -2))
  map("<C-Up>", resize(0, 2))
  map("=", reset_sizes)
  map("z", zoom)
  map("?", function()
    if S.zoom then
      zoom()
    end
    vim.api.nvim_set_current_win(S.wins.ask)
    vim.cmd("startinsert!")
  end)
  if name == "ask" then
    return -- keep i, a, x... normal inside the prompt
  end
  for n, box in ipairs({ "list", "code", "text", "c" }) do
    map(tostring(n), function()
      focus(box)
    end)
  end
  local function choose()
    local i = math.floor((vim.fn.line(".") + 1) / 2)
    if current() == "list" and S.parts[i] then
      S.i = i
      render()
    end
  end
  map("<CR>", choose)
  if name == "list" then
    map("<LeftRelease>", function()
      local mouse = vim.fn.getmousepos()
      if mouse.winid == vim.api.nvim_get_current_win() and mouse.line > 0 then
        choose()
      end
    end)
  end
  map("c", toggle_c)
  map("r", run)
  map("e", export)
  map("m", function()
    follow("Explain in much more detail, step by step, with a memory drawing", "MORE")
  end)
  map("x", function()
    follow("Quiz me: ONE short tricky question about this concept. Do not give the answer.", "QUIZ")
  end)
  map("a", function()
    S.lang = S.lang % #LANGS + 1
    analyze()
  end)
  map("H", function()
    if S.help then
      S.help = false
      if S.trace then
        return show_step()
      end
      return render()
    end
    S.help = true
    put("text", HELP)
  end)
end

local function open()
  S.source = vim.api.nvim_get_current_win()
  S.number, S.relativenumber = vim.wo.number, vim.wo.relativenumber
  S.saved = { laststatus = vim.o.laststatus, mouse = vim.o.mouse, equalalways = vim.o.equalalways }
  vim.o.laststatus, vim.o.mouse, vim.o.equalalways = 3, "a", false
  S.size = load_sizes()
  highlights()

  vim.cmd("tabnew")
  vim.bo.bufhidden, vim.bo.buflisted = "wipe", false -- the empty buffer of the new tab
  for name, ft in pairs(FILETYPE) do
    local b = vim.api.nvim_create_buf(false, true)
    S.bufs[name] = b
    vim.bo[b].bufhidden, vim.bo[b].filetype = "hide", ft
    keys(b, name)
  end

  local text = vim.api.nvim_get_current_win()
  S.wins.text = text
  vim.api.nvim_win_set_buf(text, S.bufs.text)
  style(text, "text")
  open_box("code", "above", text)
  open_box("ask", "below", text)
  open_box("c", "right", text)
  open_box("list", "left", -1) -- full height on the left

  vim.bo[S.bufs.ask].buftype = "prompt"
  vim.fn.prompt_setprompt(S.bufs.ask, "❯ ")
  vim.fn.prompt_setcallback(S.bufs.ask, function(question)
    vim.cmd("stopinsert")
    vim.bo[S.bufs.ask].modified = false
    focus("text")
    follow(question)
  end)
  title("list", "CONCEPTS")
  title("text", "UNDER THE HOOD")
  title("c", "SAME IN C")
  title("ask", "PRESS ? TO ASK")
  apply_sizes()
  vim.api.nvim_set_current_win(text)
end

local function answer(opts)
  if current() then
    return
  end
  local src = table.concat(vim.api.nvim_buf_get_lines(0, opts.line1 - 1, opts.line2, false), "\n")
  local file = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, false), "\n")
  local name, dir = vim.fn.expand("%:t:r"), vim.fn.expand("%:p:h")
  close(true)
  S.src, S.file, S.name, S.dir = src, file, name, dir
  S.question = opts.args ~= "" and ("\n\nMY QUESTION: " .. opts.args) or ""
  open()
  analyze()
end

---------------------------------------------------------------- setup

vim.api.nvim_create_user_command("Answer", answer, { range = "%", nargs = "*" })

local group = vim.api.nvim_create_augroup("pyc", { clear = true })
vim.api.nvim_create_autocmd("ColorScheme", {
  group = group,
  callback = function()
    if next(S.wins) then
      highlights()
    end
  end,
})
-- closing one box with :q closes the whole cockpit
vim.api.nvim_create_autocmd("WinClosed", {
  group = group,
  callback = function(event)
    local closed = tonumber(event.match)
    if closed == S.zoom then
      S.zoom = nil
      return
    end
    for _, w in pairs(S.wins) do
      if w == closed then
        return vim.schedule(function()
          close(false)
        end)
      end
    end
  end,
})
vim.api.nvim_create_autocmd("FileType", {
  group = group,
  pattern = "python",
  callback = function()
    for _, word in ipairs({ "a", "answer" }) do
      vim.cmd(
        string.format(
          [[cnoreabbrev <buffer> <expr> %s (getcmdtype() ==# ':' && getcmdline() =~# '^[0-9%%.$,''<>]*%s$') ? 'Answer' : '%s']],
          word,
          word,
          word
        )
      )
    end
  end,
})
