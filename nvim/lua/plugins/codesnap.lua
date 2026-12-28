return {
  {
    "mistricky/codesnap.nvim",
    build = "make",
    cmd = { "CodeSnap", "CodeSnapSave" },
    config = function()
      require("codesnap").setup({
        has_breadcrumbs = true, -- يظهر مسار الملف في الصورة
        watermark = "", -- لإخفاء العلامة المائية
        save_path = "~/home/said-boutayeb/Pictures", -- مكان حفظ الصور
      })
    end,
  },
}
