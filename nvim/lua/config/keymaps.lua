-- Keymaps are automatically loaded on the VeryLazy event
-- Default keymaps that are always set: https://github.com/LazyVim/LazyVim/blob/main/lua/lazyvim/config/keymaps.lua
-- Add any additional keymaps here
--
--vim.cmd("source /etc/vim/autoload/plugin/stdheader.vim")

vim.g.user42 = "saboutay"
vim.g.mail42 = "saboutay@student.1337.ma"
vim.cmd("source /usr/share/vim/vim82/plugin/stdheader.vim")
vim.keymap.set("n", "<F1>", "<cmd>Stdheader<cr>", { desc = "42 Header" })
