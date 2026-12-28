-- ~/.config/nvim/lua/plugins/ai_hud.lua
-- LazyVim / lazy.nvim spec for the local AI HUD in ~/.config/nvim/lua/ai_hud/
return {
  {
    "ai_hud",
    virtual = true, -- the code is already in your config; nothing to download
    main = "ai_hud",
    event = "VeryLazy",
    opts = {
      api = {
        provider = "gemini",
        model = "gemini-3.5-flash-lite",
        api_key_env = "GEMINI_API_KEY",
      },
      ui = {
        width = 0.70,
        height = 0.76,
        position = "center", -- or "right"
        transparent = true, -- false = solid #1e1e2e glass with winblend = 12
      },
      keys = {
        colon_plus = true, -- Normal-mode `:+`
        toggle = "<leader>+",
      },
    },
  },
}
