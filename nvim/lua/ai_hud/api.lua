-- ai_hud/api.lua
-- The only file that touches the network. Requests run through curl as a Neovim job,
-- so the editor never blocks.
--
-- To port another tool's API: edit (or add) one entry in M.providers below.
--   url(cfg)                    -> request URL
--   headers(key)                -> table of HTTP headers (auth lives here)
--   body(cfg, system, messages) -> Lua table, sent as JSON
--   delta(chunk)                -> text inside one streamed `data:` JSON chunk
--   full(response)              -> text inside a non-streamed JSON response

local M = {}

M.config = {
  provider = "openai", -- "openai" | "anthropic" | "gemini" | a table with the fields above
  model = "",
  base_url = nil, -- defaults to the provider's official endpoint
  url = nil, -- full URL override (skips base_url)
  api_key = nil, -- string or function; prefer api_key_env so keys stay out of dotfiles
  api_key_env = nil, -- name of the environment variable holding the key
  stream = true,
  max_tokens = 4096, -- sent to Anthropic only (required there)
  system_prompt = "You are CORE, a concise programming assistant inside Neovim. "
    .. "Answer in Markdown and put code in fenced blocks with a language tag.",
  headers = {}, -- extra HTTP headers
  body = {}, -- extra JSON fields, e.g. { temperature = 0.2 }
  connect_timeout = 15, -- seconds
  idle_timeout = 300, -- abort after this many seconds of silence
  curl = "curl",
}

local function parts_text(parts)
  local out = {}
  for _, part in ipairs(parts or {}) do
    if type(part.text) == "string" and not part.thought and part.type ~= "thinking" then
      out[#out + 1] = part.text
    end
  end
  return table.concat(out)
end

local function gemini_text(obj)
  local c = obj.candidates and obj.candidates[1]
  return c and c.content and parts_text(c.content.parts)
end

M.providers = {
  -- OpenAI and everything that mimics it: OpenRouter, Groq, Mistral, DeepSeek, Ollama, LM Studio...
  openai = {
    base_url = "https://api.openai.com/v1",
    key_env = "OPENAI_API_KEY",
    url = function(cfg)
      return cfg.base_url .. "/chat/completions"
    end,
    headers = function(key)
      return key and { ["Authorization"] = "Bearer " .. key } or {}
    end,
    body = function(cfg, system, messages)
      local all = {}
      if system and system ~= "" then
        all[1] = { role = "system", content = system }
      end
      vim.list_extend(all, messages)
      return { model = cfg.model, messages = all, stream = cfg.stream }
    end,
    delta = function(obj)
      local c = obj.choices and obj.choices[1]
      return c and c.delta and c.delta.content
    end,
    full = function(obj)
      local c = obj.choices and obj.choices[1]
      return c and c.message and c.message.content
    end,
  },

  anthropic = {
    base_url = "https://api.anthropic.com/v1",
    key_env = "ANTHROPIC_API_KEY",
    url = function(cfg)
      return cfg.base_url .. "/messages"
    end,
    headers = function(key)
      return { ["x-api-key"] = key, ["anthropic-version"] = "2023-06-01" }
    end,
    body = function(cfg, system, messages)
      return {
        model = cfg.model,
        max_tokens = cfg.max_tokens,
        system = system ~= "" and system or nil,
        messages = messages,
        stream = cfg.stream,
      }
    end,
    delta = function(obj)
      if obj.type == "content_block_delta" and obj.delta.type == "text_delta" then
        return obj.delta.text
      end
    end,
    full = function(obj)
      return parts_text(obj.content)
    end,
  },

  gemini = {
    base_url = "https://generativelanguage.googleapis.com/v1beta",
    key_env = "GEMINI_API_KEY",
    url = function(cfg)
      local method = cfg.stream and ":streamGenerateContent?alt=sse" or ":generateContent"
      return cfg.base_url .. "/models/" .. cfg.model .. method
    end,
    headers = function(key)
      return { ["x-goog-api-key"] = key }
    end,
    body = function(_, system, messages)
      local contents = {}
      for _, m in ipairs(messages) do
        contents[#contents + 1] = {
          role = m.role == "assistant" and "model" or "user",
          parts = { { text = m.content } },
        }
      end
      return {
        contents = contents,
        systemInstruction = system ~= "" and { parts = { { text = system } } } or nil,
      }
    end,
    delta = gemini_text,
    full = gemini_text,
  },
}

function M.setup(opts)
  M.config = vim.tbl_deep_extend("force", M.config, opts or {})
end

function M.label()
  local p = type(M.config.provider) == "string" and M.config.provider or "custom"
  return M.config.model ~= "" and M.config.model or (p .. ": no model set")
end

-- Returns cfg, provider, key  -- or nil, error_message
local function resolve()
  local cfg = vim.tbl_extend("force", {}, M.config)
  local p = type(cfg.provider) == "table" and cfg.provider or M.providers[cfg.provider]
  if not p then
    return nil, "unknown provider: " .. tostring(cfg.provider)
  end
  if not cfg.model or cfg.model == "" then
    return nil, "no model set. Put api.model in ~/.config/nvim/lua/plugins/ai_hud.lua"
  end

  local custom_host = cfg.url ~= nil or (cfg.base_url ~= nil and cfg.base_url ~= p.base_url)
  cfg.base_url = (cfg.base_url or p.base_url or ""):gsub("/+$", "")

  local key = cfg.api_key
  if type(key) == "function" then
    key = key()
  end
  if not key then
    -- The provider's default key is never sent to a custom host unless you name it.
    local env = cfg.api_key_env or (not custom_host and p.key_env) or nil
    if env then
      key = vim.env[env]
      if not key or key == "" then
        return nil, ("$%s is not set. Export it in your shell rc, then start Neovim from a new shell."):format(env)
      end
    end
  end
  return cfg, p, key and vim.trim(key) or nil
end

local function decode(text)
  local ok, obj = pcall(vim.json.decode, text, { luanil = { object = true, array = true } })
  if ok and type(obj) == "table" then
    return obj
  end
end

local function error_text(obj)
  if not obj then
    return nil
  end
  obj = obj[1] or obj
  local e = obj.error
  if type(e) == "table" then
    return e.message or vim.inspect(e)
  end
  for _, v in ipairs({ e or false, obj.message or false, obj.detail or false }) do
    if type(v) == "string" then
      return v
    end
  end
end

-- Quote a value for curl's --config file format.
local function quote(s)
  return '"' .. (s:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("[\r\n]", "")) .. '"'
end

--- Start a request. `cb` has on_delta(text), on_done(), on_error(message).
--- Returns { cancel = function() end }.
function M.stream(messages, cb)
  local noop = { cancel = function() end }
  local function fail(message)
    vim.schedule(function()
      cb.on_error(message)
    end)
    return noop
  end

  local cfg, p, key = resolve()
  if not cfg then
    return fail(p)
  end

  local body = vim.tbl_deep_extend("force", p.body(cfg, cfg.system_prompt, messages), cfg.body or {})
  local body_file = vim.fn.tempname() -- inside Neovim's private per-user temp directory
  local fh = io.open(body_file, "wb")
  if not fh then
    return fail("cannot write temp file " .. body_file .. " (disk full?)")
  end
  fh:write(vim.json.encode(body))
  fh:close()

  -- URL and headers (including the API key) go to curl over stdin, never on the
  -- command line, so other users on a shared machine cannot read them with `ps`.
  local conf = { "url = " .. quote(cfg.url or p.url(cfg)) }
  local headers = vim.tbl_extend("force", { ["Content-Type"] = "application/json" }, p.headers(key), cfg.headers or {})
  for name, value in pairs(headers) do
    conf[#conf + 1] = "header = " .. quote(name .. ": " .. value)
  end

  local MARK = "__AIHUD_HTTP__"
  local args = {
    cfg.curl, "--silent", "--show-error", "--no-buffer",
    "--request", "POST",
    "--connect-timeout", tostring(cfg.connect_timeout),
    "--speed-limit", "1", "--speed-time", tostring(cfg.idle_timeout),
    "--data-binary", "@" .. body_file,
    "--write-out", "\n" .. MARK .. "%{http_code}",
    "--config", "-",
  }

  local partial, raw, stderr = "", {}, {}
  local saw_sse, saw_text, cancelled = false, false, false
  local status, stream_error

  local function emit(text)
    if type(text) == "string" and text ~= "" then
      saw_text = true
      cb.on_delta(text)
    end
  end

  local function on_line(line)
    if cancelled then
      return
    end
    line = line:gsub("\r$", "")
    local code = line:match("^" .. MARK .. "(%d+)$")
    if code then
      status = tonumber(code)
      return
    end
    local data = line:match("^data:%s?(.*)$")
    if data then
      saw_sse = true
      local obj = data ~= "[DONE]" and decode(data) or nil
      if obj then
        if obj.error then
          stream_error = error_text(obj)
        else
          local ok, text = pcall(p.delta, obj)
          if ok then
            emit(text)
          end
        end
      end
    elseif not saw_sse then
      raw[#raw + 1] = line -- plain JSON reply (errors, or stream = false)
    end
  end

  local function on_exit(_, exit_code)
    os.remove(body_file)
    if cancelled then
      return
    end
    if partial ~= "" then
      on_line(partial)
    end
    local text = vim.trim(table.concat(raw, "\n"))
    local obj = not saw_sse and decode(text) or nil
    local err
    if exit_code ~= 0 then
      err = ("curl failed (%d): %s"):format(exit_code, vim.trim(table.concat(stderr, "\n")))
    elseif status and status >= 400 then
      err = ("HTTP %d: %s"):format(status, error_text(obj) or text:sub(1, 300))
    elseif stream_error then
      err = stream_error
    elseif not saw_text and obj then
      if obj.error then
        err = error_text(obj)
      else
        local ok, full = pcall(p.full, obj[1] or obj)
        if ok then
          emit(full)
        end
      end
    end
    if not err and not saw_text then
      err = "the API returned no text" .. (text ~= "" and (": " .. text:sub(1, 300)) or "")
    end
    if err then
      cb.on_error(err)
    else
      cb.on_done()
    end
  end

  local ok, job = pcall(vim.fn.jobstart, args, {
    on_stdout = function(_, data)
      data[1] = partial .. data[1]
      partial = table.remove(data)
      for _, line in ipairs(data) do
        on_line(line)
      end
    end,
    on_stderr = function(_, data)
      vim.list_extend(stderr, data)
    end,
    on_exit = on_exit,
  })
  if not ok or job <= 0 then
    os.remove(body_file)
    return fail("could not start curl: " .. tostring(job))
  end
  vim.fn.chansend(job, table.concat(conf, "\n") .. "\n")
  vim.fn.chanclose(job, "stdin")

  return {
    cancel = function()
      cancelled = true
      pcall(vim.fn.jobstop, job)
    end,
  }
end

return M
