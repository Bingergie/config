vim.pack.add({
	{
		src = "https://github.com/rose-pine/neovim",
		name = "rose-pine",
	},
    { src = "https://github.com/catppuccin/nvim", name = "catppuccin" }
})
require("rose-pine").setup()
require("catppuccin").setup({
    auto_integrations = true,
})

vim.cmd.colorscheme("rose-pine")
