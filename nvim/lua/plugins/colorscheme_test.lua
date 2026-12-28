-- File: lua/plugins/colorscheme.lua
-- Description: A curated list of the best and most popular Neovim themes.

return {
  -- ========= Default Theme: Dracula ==========
  -- The only theme with `lazy = false`. Change this to make another theme the default.
  {
    "Mofiqul/dracula.nvim",
    lazy = false,
    priority = 1000,
    config = function()
      vim.cmd.colorscheme("dracula")
    end,
  },

  -- ========= Dark Themes ==========
  { "folke/tokyonight.nvim", lazy = true },
  { "catppuccin/nvim", name = "catppuccin", lazy = true },
  { "ellisonleao/gruvbox.nvim", lazy = true },
  { "rebelot/kanagawa.nvim", lazy = true },
  { "sainnhe/everforest", lazy = true },
  { "rose-pine/neovim", name = "rose-pine", lazy = true },
  { "EdenEast/nightfox.nvim", lazy = true }, -- Has multiple styles like nightfox, dayfox, etc.
  { "rmehri01/onenord.nvim", lazy = true },
  { "sainnhe/sonokai", lazy = true },
  { "nyoom-engineering/oxocarbon.nvim", lazy = true },
  { "AlexvZyl/nordic.nvim", lazy = true },

  -- ========= Light Themes ==========
  { "rose-pine/neovim", name = "rose-pine-light", lazy = true, opts = { variant = "dawn" } },
  { "bluz71/vim-moonfly-colors", name = "moonfly", lazy = true },
  { "catppuccin/nvim", name = "catppuccin-latte", lazy = true, opts = { flavour = "latte" } },
  { "lunarvim/onedarker.nvim", lazy = true },

  -- ========= Minimalist & Unique Themes ==========
  { "Yazeed1s/minimal.nvim", lazy = true },
  { "olivercederborg/poimandres.nvim", lazy = true },
  { "kvrohit/rasmus.nvim", lazy = true },
  { "sindrets/diffview.nvim", lazy = true }, -- Not a theme, but good for viewing diffs
  { "loctvl842/monokai-pro.nvim", lazy = true },
  { "Mofiqul/vscode.nvim", lazy = true },
  { "embark-theme/vim", name = "embark", lazy = true },
}
