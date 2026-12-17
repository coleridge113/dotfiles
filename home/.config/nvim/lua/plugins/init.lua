return {
    -- Git
    {
        "lewis6991/gitsigns.nvim",
        config = function()
            vim.api.nvim_set_hl(0, "GitSignsCurrentLineBlame", { italic = true, link = "Comment" })
            require("gitsigns").setup({
                current_line_blame = true, -- inline blame for the current line
                current_line_blame_opts = {
                    delay = 500,
                    virt_text = true,
                    virt_text_pos = "eol", -- eol | overlay | right_align
                    ignore_whitespace = false,
                },
                current_line_blame_formatter = "    <author>, <author_time:%Y-%m-%d> - <summary>",
            })
            local gs = require("gitsigns")
            vim.keymap.set("n", "<leader>gb", gs.toggle_current_line_blame, { desc = "Git: toggle inline blame" })
            vim.keymap.set("n", "<leader>gl", function() gs.blame_line({ full = true }) end,
                { desc = "Git: blame line (full)" })
        end
    },
    -- UI/UX
    { "windwp/nvim-autopairs", config = function() require("nvim-autopairs").setup() end },

    -- Telescope
    {
        "nvim-telescope/telescope.nvim",
        dependencies = {
            "nvim-lua/plenary.nvim",
            { "nvim-telescope/telescope-fzf-native.nvim", build = "make" },
        },
        config = function()
            require("telescope").setup({
                defaults = {
                    path_display = { "smart" },
                    mappings = { i = { ["<esc>"] = require("telescope.actions").close } },
                    -- Added patterns to ignore node_modules and .git
                    file_ignore_patterns = {
                        "node_modules/.*",
                        "%.git/.*",
                    },
                },
                pickers = {
                    find_files = {
                        hidden = true,
                        no_ignore = false,
                    },
                },
            })
            local map = vim.keymap.set
            map("n", "<leader>sf", "<cmd>Telescope find_files<cr>", { desc = "Telescope: find files" })
            map("n", "<leader>sg", "<cmd>Telescope live_grep<cr>", { desc = "Telescope: live grep" })
            map("n", "<leader>sb", "<cmd>Telescope buffers<cr>", { desc = "Telescope: buffers" })
            map("n", "<leader>sh", "<cmd>Telescope help_tags<cr>", { desc = "Telescope: help tags" })
        end,
    },
    -- LSP Config
    {
        "neovim/nvim-lspconfig",
        dependencies = {
            { "williamboman/mason.nvim" },
            "williamboman/mason-lspconfig.nvim",
            "hrsh7th/cmp-nvim-lsp",
        },

        config = function()
            -- A shell opened before a Homebrew JDK upgrade hands Neovim a JAVA_HOME
            -- that no longer exists, which kills jdtls.
            -- Swap the versioned Cellar path for Homebrew's stable opt/ link.
            local java_home = vim.env.JAVA_HOME
            if java_home and not vim.uv.fs_stat(java_home) then
                local stable = java_home:gsub("/Cellar/(openjdk[^/]*)/[^/]+/", "/opt/%1/")
                if vim.uv.fs_stat(stable) then
                    vim.env.JAVA_HOME = stable
                end
            end

            require("mason").setup()

            require("mason-lspconfig").setup({
                ensure_installed = { "lua_ls", "kotlin_lsp" },
                -- Mason-installed servers start automatically; this one is replaced by kotlin_lsp
                automatic_enable = { exclude = { "kotlin_language_server" } },
            })

            local capabilities = require("cmp_nvim_lsp").default_capabilities()

            local on_attach = function(client, bufnr)
                client.server_capabilities.semanticTokensProvider = nil
            end

            vim.api.nvim_create_autocmd("FileType", {
                pattern = "java",
                callback = function()
                    vim.opt_local.cinoptions:append("(1s,m1")
                end,
            })

            -- Handle JDTLS class files (jdt:// URIs) when running 'gd'
            vim.api.nvim_create_autocmd("BufReadCmd", {
                pattern = "jdt://*",
                callback = function(opt)
                    local client = vim.lsp.get_clients({ name = "jdtls" })[1]
                    if not client then
                        return
                    end

                    -- Request class file contents synchronously so lines exist before cursor jump
                    local result = client.request_sync("java/classFileContents", { uri = opt.match }, 3000, 0)
                    if result and result.result then
                        local lines = vim.split(result.result, "\n")
                        vim.api.nvim_buf_set_lines(opt.buf, 0, -1, false, lines)
                        vim.bo[opt.buf].modifiable = false
                        vim.bo[opt.buf].filetype = "java"
                    end
                end,
            })

            -- kotlin_lsp 'gd' into libraries: real sources when available, else decompiled
            require("config.jar_sources").setup()

            ------------------------------------------------
            -- Lua
            ------------------------------------------------
            vim.lsp.config("lua_ls", {
                capabilities = capabilities,
                on_attach = on_attach,
            })
            vim.lsp.enable("lua_ls")

            ------------------------------------------------
            -- TypeScript
            ------------------------------------------------
            -- TypeScript 7+ ships no tsserver.js, so ts_ls would fall back to its
            -- bundled older TS. Those projects use tsc's built-in LSP instead.
            local function uses_native_ts(root)
                local ts = vim.fs.joinpath(root, "node_modules/typescript")
                return vim.uv.fs_stat(vim.fs.joinpath(ts, "package.json")) ~= nil
                    and vim.uv.fs_stat(vim.fs.joinpath(ts, "lib/tsserver.js")) == nil
            end

            local ts_ls_root_dir = vim.lsp.config.ts_ls.root_dir
            vim.lsp.config("ts_ls", {
                capabilities = capabilities,
                on_attach = on_attach,
                root_dir = function(bufnr, on_dir)
                    ts_ls_root_dir(bufnr, function(root)
                        if not uses_native_ts(root) then
                            on_dir(root)
                        end
                    end)
                end,
            })
            vim.lsp.enable("ts_ls")

            -- Only TS 7+ projects, run with the project's own tsc; skips the
            -- others quietly instead of warning
            vim.lsp.config("tsc", {
                capabilities = capabilities,
                on_attach = on_attach,
                cmd = function(dispatchers, config)
                    local bin = vim.fs.joinpath(config.root_dir, "node_modules/.bin/tsc")
                    return vim.lsp.rpc.start({ bin, "--lsp", "--stdio" }, dispatchers)
                end,
                root_dir = function(bufnr, on_dir)
                    ts_ls_root_dir(bufnr, function(root)
                        if uses_native_ts(root) then
                            on_dir(root)
                        end
                    end)
                end,
            })
            vim.lsp.enable("tsc")

            ------------------------------------------------
            -- C++
            ------------------------------------------------
            vim.lsp.config("clangd", {
                capabilities = capabilities,
                on_attach = on_attach
            })
            vim.lsp.enable("clangd")

            ------------------------------------------------
            -- Kotlin
            ------------------------------------------------
            -- JetBrains' kotlin-lsp. Replaces kotlin_language_server, which bundles
            -- Kotlin 2.1 (can't read 2.3+ libraries) and can't open Android .aar deps.
            vim.lsp.config("kotlin_lsp", {
                capabilities = capabilities,
                on_attach = on_attach,
            })
            vim.lsp.enable("kotlin_lsp")
            ------------------------------------------------
            -- Java (jdtls) - Native Neovim 0.12 Config
            ------------------------------------------------
            local jdtls_extended_caps = vim.tbl_deep_extend("force", capabilities, {
                textDocument = {
                    definition = {
                        dynamicRegistration = true,
                    },
                    codeAction = {
                        dynamicRegistration = true,
                    },
                },
            })

            local lombok_path = vim.fn.stdpath("data") .. "/mason/packages/jdtls/lombok.jar"
            local project_name = vim.fn.fnamemodify(vim.fn.getcwd(), ":p:h:t")
            local workspace_dir = vim.fn.stdpath("data") .. "/site/java/workspace-root/" .. project_name

            vim.lsp.config("jdtls", {
                cmd = {
                    "jdtls",
                    "-data", workspace_dir,
                    "--jvm-arg=-Xmx2G", -- 1. ADD THIS: Give jdtls 2GB of RAM for Fineract
                    "--jvm-arg=-javaagent:" .. lombok_path,
                },
                -- 2. CHANGED: Only look for root-level markers so it doesn't get trapped in submodules
                root_markers = {
                    "gradlew",
                    "mvnw",
                    ".git"
                },
                capabilities = jdtls_extended_caps,
                on_attach = function(client, bufnr)
                    client.server_capabilities.definitionProvider = true
                    if on_attach then on_attach(client, bufnr) end
                    vim.keymap.set("n", "gd", vim.lsp.buf.definition, { buffer = bufnr, desc = "Go to Definition" })
                end,
                -- ... rest of your init_options and settings
                init_options = {
                    extendedClientCapabilities = {
                        progressReportProvider = true,
                        classFileContentsSupport = true,
                        generateToStringPromptSupport = true,
                        hashCodeEqualsPromptSupport = true,
                        advancedOrganizeImportsSupport = true,
                        resolveAdditionalTextEditsSupport = true,
                    },
                },
                settings = {
                    java = {
                        contentProvider = { preferred = "fernflower" },
                        autobuild = { enabled = true },
                        downloadSources = true,
                    },
                },
            })

            vim.lsp.enable("jdtls")

        end,
    },
    -- Auto complete
    {
        "hrsh7th/nvim-cmp",
        dependencies = {
            "hrsh7th/cmp-nvim-lsp",
            "L3MON4D3/LuaSnip",
            "saadparwaiz1/cmp_luasnip",
        },
        config = function()
            local cmp = require("cmp")
            local luasnip = require("luasnip")

            cmp.setup({
                snippet = {
                    expand = function(args)
                        luasnip.lsp_expand(args.body)
                    end,
                },
                mapping = cmp.mapping.preset.insert({
                    ["<Tab>"] = cmp.mapping.select_next_item(),
                    ["<S-Tab>"] = cmp.mapping.select_prev_item(),
                    ["<CR>"] = cmp.mapping.confirm({ select = true }),
                }),
                sources = cmp.config.sources({
                    { name = "supermaven" },
                    { name = "nvim_lsp" },
                    { name = "luasnip" },
                }),
            })
        end,
    },
    -- Neo-Tree
    {
        "nvim-neo-tree/neo-tree.nvim",
        branch = "v3.x",
        dependencies = {
            "nvim-lua/plenary.nvim",
            "nvim-tree/nvim-web-devicons", -- optional
            "MunifTanjim/nui.nvim",
        },
        config = function()
            vim.api.nvim_set_hl(0, "NeoTreeNormal", { link = "Normal" })
            vim.api.nvim_set_hl(0, "NeoTreeNormalNC", { link = "NormalNC" })
            vim.api.nvim_set_hl(0, "NeoTreeEndOfBuffer", { link = "Normal" })
            vim.opt.fillchars:append({
                eob = " "
            })

            require("neo-tree").setup({
                close_if_last_window = true,
                enable_git_status = true,
                enable_diagnostics = true,
                filesystem = {
                    filtered_items = {
                        visible = true,        -- show filtered items, but with different style
                        hide_dotfiles = false, -- do NOT hide dotfiles
                        hide_gitignored = false,
                        hide_hidden = true,    -- important on Linux
                        hide_by_name = {},
                        hide_by_pattern = {},
                    },
                    follow_current_file = { enabled = true },
                    hijack_netrw_behavior = "open_default",
                },
                window = {
                    width = 32,
                    mappings = {
                        --            ["<space>"] = "toggle_node",
                        ["<cr>"] = "open",
                        ["S"] = "open_split",
                        ["s"] = "open_vsplit",
                        ["t"] = "open_tabnew",
                        ["C"] = "close_node",
                        ["q"] = "close_window",
                    },
                },
                default_component_configs = {
                    git_status = {
                        symbols = {
                            added = "A",
                            modified = "M",
                            deleted = "D",
                            renamed = "R",
                            untracked = "?",
                            ignored = "I",
                            unstaged = "U",
                            staged = "S",
                            conflict = "!",
                        },
                    },
                },
            })
            vim.keymap.set("n", "<leader>e", "<cmd>Neotree toggle<cr>", { desc = "Neo-tree: toggle" })
            vim.keymap.set("n", "<leader>o", "<cmd>Neotree focus<cr>", { desc = "Neo-tree: focus" })
        end,
    },
    -- Super Maven
    {
        "supermaven-inc/supermaven-nvim",
        cmd = { "SupermavenUseFree" },
        config = function()
            require("supermaven-nvim").setup({
                disable_keymaps = true,
            })
        end,
    },
    -- MiniMap
    {
        'nvim-mini/mini.nvim',
        version = false,
        config = function()
            require('mini.map').setup()
            -- toggle manually with <leader>m
            vim.keymap.set('n', '<leader>m', function()
                require('mini.map').toggle()
            end, { desc = 'MiniMap: toggle' })

            -- remove the BufWinEnter autocmd so it doesn't auto-open
            -- if you want to ensure it's closed on startup:
            vim.api.nvim_create_autocmd('VimEnter', {
                callback = function() require('mini.map').close() end
            })
        end,
    },
    {
        "kylechui/nvim-surround",
        version = "^3.0.0", -- Use for stability; omit to use `main` branch for the latest features
        event = "VeryLazy",
        config = function()
            require("nvim-surround").setup({
                -- Configuration here, or leave empty to use defaults
            })
        end
    },
    {
        "terrortylor/nvim-comment",
        config = function()
            require("nvim_comment").setup()
        end,
    },
    -- Fugitive
    {
        "tpope/vim-fugitive"
    },
    -- Colorizer
    {
        "catgoose/nvim-colorizer.lua",
        event = "BufReadPre",
        config = function()
            require("colorizer").setup({
                css = true,          -- enable all CSS features
                mode = "background", -- set mode to background
            })
        end,
    },
    -- Autosave
    {
        "okuuva/auto-save.nvim",
        config = function()
            require("auto-save").setup({
                enabled = true,
                events = { "InsertLeave" },

                conditions = {
                    exists = true,
                    modifiable = true,
                },

                condition = function(buf)
                    local filetype = vim.bo[buf].filetype
                    local name = vim.api.nvim_buf_get_name(buf)

                    -- don't autosave harpoon buffers
                    if filetype == "harpoon" then
                        return false
                    end

                    -- don't autosave plugin configs
                    if name:match("/lua/plugins/") then
                        return false
                    end

                    return true
                end,
            })
        end,
    },
    -- Treesitter (main branch: parsers + highlighting; required so indentmini/ufo
    -- find a parser instead of re-searching runtimepath on every redraw)
    {
        "nvim-treesitter/nvim-treesitter",
        branch = "main",
        lazy = false,
        build = ":TSUpdate",
        config = function()
            local parsers = {
                "typescript", "tsx", "javascript", "java", "kotlin", "cpp", "c",
                "html", "css", "scss", "json", "lua", "markdown", "markdown_inline",
                "bash", "yaml", "vim", "vimdoc", "query",
            }
            -- Windows: build parsers with llvm-mingw, not the missing MSVC toolchain
            if vim.fn.has("win32") == 1 and vim.fn.executable("clang") == 1 and not vim.env.CC then
                vim.env.CC = "clang"
                vim.env.CFLAGS = "--target=x86_64-w64-windows-gnu"
            end
            require("nvim-treesitter").install(parsers)

            -- A blank line under a ".method()" line keeps that line's indent
            -- (treesitter sends it to column 0 when there is no semicolon yet)
            _G.js_indent = function()
                local lnum = vim.v.lnum
                local prev = vim.fn.prevnonblank(lnum - 1)
                local text = vim.fn.getline(prev)
                if vim.fn.getline(lnum):match("^%s*$") and text:match("^%s*%.") and not text:match("[;{]%s*$") then
                    return vim.fn.indent(prev)
                end
                return require("nvim-treesitter").indentexpr()
            end

            vim.api.nvim_create_autocmd("FileType", {
                callback = function(args)
                    local lang = vim.treesitter.language.get_lang(vim.bo[args.buf].filetype)
                    if lang and pcall(vim.treesitter.start, args.buf, lang) then
                        vim.bo[args.buf].indentexpr = "v:lua.require'nvim-treesitter'.indentexpr()"
                        if lang == "javascript" then
                            vim.bo[args.buf].indentexpr = "v:lua.js_indent()"
                        end
                    end
                end,
            })
        end,
    },
    -- Indent
    {
        'https://github.com/nvimdev/indentmini.nvim',
        event = { 'BufReadPre', 'BufNewFile' },
        config = function()
            require('indentmini').setup({
                char = '▏',
                exclude = { 'markdown', 'help', 'text', 'rst' },
                minlevel = 2,
            })
            vim.cmd("highlight IndentLine guifg=#313244")
        end,
    },
    -- Markdown Render
    {
        'MeanderingProgrammer/render-markdown.nvim',
        dependencies = {
            'echasnovski/mini.nvim'
        },
        config = function()
            require('render-markdown').setup({
                completions = { lsp = { enabled = true } },
                render_modes = true,
                heading = {
                    width = 'block',
                    min_width = 30,
                },
                code = {
                    width = 'block',
                    min_width = 45,
                },
            })
        end
    },
    -- Lazy Git
    {
        "kdheepak/lazygit.nvim",
        lazy = true,
        cmd = {
            "LazyGit",
            "LazyGitConfig",
            "LazyGitCurrentFile",
            "LazyGitFilter",
            "LazyGitFilterCurrentFile",
        },
        -- optional for floating window border decoration
        dependencies = {
            "nvim-lua/plenary.nvim",
        },
        -- setting the keybinding for LazyGit with 'keys' is recommended in
        -- order to load the plugin when the command is run for the first time
        keys = {
            { "<leader>lg", "<cmd>LazyGit<cr>", desc = "LazyGit" }
        }
    },
    -- Leet code
    {
        "kawre/leetcode.nvim",
        dependencies = {
            -- include a picker of your choice, see picker section for more details
            "nvim-lua/plenary.nvim",
            "MunifTanjim/nui.nvim",
        },
        opts = {
            lang = 'kotlin'
        },
    },
    -- UFO Fold
    {
        "kevinhwang91/nvim-ufo",
        dependencies = {
            "kevinhwang91/promise-async",
        },
        event = "BufReadPost",
        config = function()
            -- These MUST be set for UFO to work
            vim.o.foldcolumn = '0'
            vim.o.foldlevel = 99
            vim.o.foldlevelstart = 99
            vim.o.foldenable = true
            -- Force manual so UFO can manage folds itself
            vim.o.foldmethod = 'manual'

            -- Sidebars/UI buffers: no folds (neo-tree's indented children were
            -- being folded into "..." right after expanding a directory)
            local no_fold_ft = { ["neo-tree"] = true, ["neo-tree-popup"] = true, harpoon = true, minimap = true }

            require("ufo").setup({
                provider_selector = function(bufnr, filetype, buftype)
                    if no_fold_ft[filetype] or buftype ~= "" then
                        return ""
                    end
                    return { "treesitter", "indent" }
                end,
            })

            vim.api.nvim_create_autocmd("FileType", {
                pattern = { "neo-tree", "neo-tree-popup" },
                callback = function()
                    vim.opt_local.foldenable = false
                end,
            })

            -- UFO doesn't provide default keybindings for folding everything
            -- These are the recommended ones to add:
            vim.keymap.set('n', 'zR', require('ufo').openAllFolds)
            vim.keymap.set('n', 'zM', require('ufo').closeAllFolds)
        end,
    },
    {
        "ThePrimeagen/harpoon",
        branch = "harpoon2",
        dependencies = { "nvim-lua/plenary.nvim" },

        config = function()
            local harpoon = require("harpoon")
            local map = vim.keymap.set

            harpoon:setup({
                settings = {
                    sync_on_ui_close = false,
                },
            })

            map("n", "<leader>a", function()
                harpoon:list():add()
            end)

            map("n", "<leader>h", function()
                harpoon.ui:toggle_quick_menu(harpoon:list())
            end)

            for i = 1, 9 do
                map("n", "<leader>" .. i, function()
                    harpoon:list():select(i)
                end)
            end

            map("n", "<leader>0", function()
                harpoon:list():select(10)
            end)
        end,
    },
    {
        "folke/flash.nvim",
        event = "VeryLazy",
        ---@type Flash.Config
        opts = {
            modes = {
                -- This disables Flash from taking over f, F, t, T, and consequently hijacking ; and ,
                char = {
                    enabled = false,
                },
            },
        },
        keys = {
            { "s",     mode = { "n", "x", "o" }, function() require("flash").jump() end,              desc = "Flash" },
            { "S",     mode = { "n", "o" },      function() require("flash").treesitter() end,        desc = "Flash Treesitter" },
            { "r",     mode = "o",               function() require("flash").remote() end,            desc = "Remote Flash" },
            { "R",     mode = { "o", "x" },      function() require("flash").treesitter_search() end, desc = "Treesitter Search" },
            { "<c-s>", mode = { "c" },           function() require("flash").toggle() end,            desc = "Toggle Flash Search" },
        },
    },
    -- Prettier
    {
        "stevearc/conform.nvim",
        event = { "BufWritePre" },
        cmd = { "ConformInfo" },
        keys = {
            {
                "<leader>f",
                function()
                    -- This forces conform to format the whole buffer 
                    -- and respects the prettier config
                    require("conform").format({ 
                        async = true, 
                        lsp_fallback = true,
                        range = nil, -- Ensures it processes the whole file
                    })
                end,
                mode = { "n", "v" },
                desc = "Format buffer with Prettier",
            },
        },
        -- Use the 'opts' table OR 'config' function
        opts = {
            log_level = vim.log.levels.DEBUG, -- Enable debug logs here
            formatters_by_ft = {
                javascript = { "prettier" },
                typescript = { "prettier" },
                javascriptreact = { "prettier" },
                typescriptreact = { "prettier" },
                html = { "prettier" },
                css = { "prettier" },
                scss = { "prettier" },
                less = { "prettier" },
            },
        },
    },
    -- Mini AI
    {
        'echasnovski/mini.ai',
        version = false,
        config = function()
            require('mini.ai').setup({
                -- Table with textobject id as fields, textobject specification as values.
                -- Also use this to disable builtin textobjects. See |MiniAi.config|.
                custom_textobjects = nil,

                -- Module mappings. Use `''` (empty string) to disable one.
                mappings = {
                    -- Main textobject prefixes
                    around = 'a',
                    inside = 'i',

                    -- Next/last variants
                    -- NOTE: This overrides Neovim>=0.12 built-in incremental selection mappings.
                    around_next = 'an',
                    inside_next = 'in',
                    around_last = 'al',
                    inside_last = 'il',

                    -- Move cursor to corresponding edge of `a` textobject
                    goto_left = 'g[',
                    goto_right = 'g]',
                },

                -- Number of lines within which textobject is searched
                n_lines = 50,

                -- How to search for object
                search_method = 'cover_or_next',

                -- Whether to disable showing non-error feedback
                silent = false,
            })
        end,
    },
    -- Themery Plugin Configuration
    -- Themery Plugin Configuration
    -- Themery Plugin Configuration
    {
        "zaldih/themery.nvim",
        lazy = false,
        config = function()
            local success, color_specs = pcall(require, "colors")
            local discovered_themes = {}

            -- Explicit overrides for multi-flavor edge cases (Safe from startup timing bugs)
            -- Inside your Themery configuration block
            local multi_flavor_overrides = {
                ["catppuccin"]   = { "catppuccin-latte", "catppuccin-frappe", "catppuccin-macchiato", "catppuccin-mocha" },
                ["github-theme"] = { "github_dark", "github_light", "github_dark_dimmed" },
                ["tokyonight"]   = { "tokyonight-storm", "tokyonight-night", "tokyonight-moon", "tokyonight-day" },
                ["rose-pine"]    = { "rose-pine", "rose-pine-moon", "rose-pine-dawn" },
                ["kanagawa"]     = { "kanagawa-wave", "kanagawa-dragon", "kanagawa-lotus" },
            }

            if success and type(color_specs) == "table" then
                for _, spec in ipairs(color_specs) do
                    -- Grab the identifier string name
                    local c_name = spec.name or (spec[1] and spec[1]:match(".*/(.*)")) or ""
                    c_name = c_name:gsub("%.nvim$", ""):gsub("%.lua$", "")

                    if c_name ~= "" then
                        -- Check if it's explicitly defined in our multi-flavor dictionary first
                        if multi_flavor_overrides[c_name] then
                            for _, flavor in ipairs(multi_flavor_overrides[c_name]) do
                                local display_name = flavor:gsub("-", " "):gsub("_", " "):gsub("(%l)(%w*)", function(a, b) 
                                    return string.upper(a) .. b 
                                end)

                                table.insert(discovered_themes, {
                                    name = display_name,
                                    colorscheme = flavor,
                                    module_source = c_name
                                })
                            end
                        else
                            -- Otherwise, let it dynamically fall through to standard auto-detection
                            local display_name = c_name:gsub("^%l", string.upper):gsub("-", " ")
                            table.insert(discovered_themes, {
                                name = display_name,
                                colorscheme = c_name,
                                module_source = c_name
                            })
                        end
                    end
                end
            end

            if #discovered_themes == 0 then
                discovered_themes = { { name = "Default", colorscheme = "default" } }
            end

            -- Windows: themery mangles its empty default path and warns on every start
            if vim.fn.has("win32") == 1 then
                require("themery.constants").DEFAULT_SETTINGS.themeConfigFile = "./v:null"
            end
            require("themery").setup({
                themes = discovered_themes,
                livePreview = true,

                onChanged = function(theme)
                    local source_file = theme.module_source or theme.colorscheme
                    local target_module = "colors.themes." .. source_file

                    if package.searchpath(target_module, package.path) then
                        package.loaded[target_module] = nil
                        pcall(require, target_module)
                    end
                end,
            })

            vim.keymap.set("n", "<leader>th", "<cmd>Themery<cr>", { desc = "Themery: Switch Theme" })
        end
    },
}
