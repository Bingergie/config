vim.pack.add {
    { src = 'https://github.com/neovim/nvim-lspconfig' },
}
vim.lsp.enable({ "lua_ls", "clangd", "basedpyright", "ruff" })

-- configs
-- autocomplete
vim.o.completeopt = "menu,menuone,noselect,popup,fuzzy"
vim.o.pumheight = 12       -- cap number of rows
-- autocomplete window
vim.o.pumblend = 0         -- slight transparency; set 0 for solid
vim.o.winborder = "shadow" -- border for floating windows
vim.o.pumborder = "shadow"

-- diagnostics: display
vim.diagnostic.config({
    virtual_text = false,
    virtual_lines = { current_line = true },
    severity_sort = true,
    float = { border = "shadow" },
})
-- diagnostics: keymaps
local dmap = function(lhs, rhs, desc)
    vim.keymap.set("n", lhs, rhs, { desc = desc })
end

dmap("<leader>e", vim.diagnostic.open_float, "Line diagnostics")
dmap("<leader>E", function()
    vim.diagnostic.setloclist({ open = true })
end, "Buffer diagnostics list")
-- dmap("<leader>tv", function()
--     vim.diagnostic.enable(not vim.diagnostic.is_enabled())
-- end, "Toggle diagnostics")
dmap("<leader>td", function()
    vim.diagnostic.config({
        virtual_lines = vim.diagnostic.config().virtual_text and { current_line = true } or false,
        virtual_text = not vim.diagnostic.config().virtual_text,
    })
end, "Toggle diagnostic display style")
vim.opt.updatetime = 300 -- virtual line (current line) updates every 0.3 seconds)

-- esc to close focused floating window
vim.api.nvim_create_autocmd("WinEnter", {
    callback = function()
        local win_config = vim.api.nvim_win_get_config(0)
        -- If 'relative' is not empty, the window is a floating popup
        if win_config.relative ~= "" then
            vim.keymap.set("n", "<Esc>", "<cmd>close<cr>", { buffer = true, silent = true })
        end
    end,
})


-- lsp buffer
vim.api.nvim_create_autocmd("LspAttach", {
    group = vim.api.nvim_create_augroup("bing-lsp-attach", { clear = true }),
    callback = function(ev)
        local client = vim.lsp.get_client_by_id(ev.data.client_id)
        if not client then return end

        -- keymaps that only happen for buffers with lsp enabled
        local map = function(lhs, rhs, desc)
            vim.keymap.set("n", lhs, rhs, { buffer = ev.buf, desc = desc })
        end

        map("gd", vim.lsp.buf.definition, "Go to definition")
        map("<leader>l", function() vim.lsp.buf.format({ async = true }) end, "Format buffer")
        map("<leader>th", function()
            local on = vim.lsp.inlay_hint.is_enabled({ bufnr = ev.buf })
            vim.lsp.inlay_hint.enable(not on, { bufnr = ev.buf })
        end, "Toggle inlay hints")

        -- Native completion as you type
        if client:supports_method("textDocument/completion") then
            vim.lsp.completion.enable(true, client.id, ev.buf, { autotrigger = true })
        end

        -- Avoid duplicate hover popups next to basedpyright
        if client.name == "ruff" then
            client.server_capabilities.hoverProvider = false
        end
    end,
})

-- Fixes "undefined global 'vim'" and gives completion for the Neovim API
vim.lsp.config("lua_ls", {
    settings = {
        Lua = {
            runtime = { version = "LuaJIT" },
            diagnostics = { globals = { "vim" } },
            workspace = { checkThirdParty = false, library = { vim.env.VIMRUNTIME } },
            telemetry = { enable = false },
        },
    },
})

-- use homebrew clangd
local brew_clangd = "/opt/homebrew/opt/llvm/bin/clangd"
local clangd = vim.fn.executable(brew_clangd) == 1 and brew_clangd or "clangd"

vim.lsp.config("clangd", {
    cmd = { clangd, "--background-index", "--clang-tidy",
        "--header-insertion=iwyu", "--completion-style=detailed" },
})
