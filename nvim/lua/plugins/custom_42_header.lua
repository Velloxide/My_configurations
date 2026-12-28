return {
  {
    "lazyvim/lazyvim", -- We are just using this to anchor our custom setup
    -- This function runs very early to load your script
    init = function()
      local header_script = vim.fn.expand("~/.vim/plugin/stdheader.vim")
      if vim.fn.filereadable(header_script) == 1 then
        vim.cmd("source " .. header_script)
      end
    end,
    -- This function runs later to set the keymap
    config = function()
      vim.keymap.set({ "i", "n" }, "<F1>", "<cmd>Stdheader<CR>", { desc = "Insert 42 Header" })
    end,
  },
}
