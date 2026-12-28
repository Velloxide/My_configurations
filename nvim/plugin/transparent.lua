-- Transparent background: let kitty + blur show through
local groups = {
  "Normal", "NormalNC", "NormalFloat", "FloatBorder", "SignColumn",
  "LineNr", "CursorLineNr", "EndOfBuffer", "FoldColumn", "MsgArea",
  "WinSeparator", "VertSplit", "TabLineFill",
  "NvimTreeNormal", "NeoTreeNormal", "NeoTreeNormalNC",
  "TelescopeNormal", "TelescopeBorder",
}

local function clear()
  for _, g in ipairs(groups) do
    local ok, hl = pcall(vim.api.nvim_get_hl, 0, { name = g, link = false })
    if ok then
      hl.bg = nil
      hl.ctermbg = nil
      vim.api.nvim_set_hl(0, g, hl)
    end
  end
end

vim.api.nvim_create_autocmd({ "ColorScheme", "VimEnter" }, { callback = clear })
clear()
