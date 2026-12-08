-- 'gd' into a library with kotlin_lsp lands in a compiled .class inside a jar
-- (a jar:// URI). Show the server's decompiled text so the jump itself works,
-- then swap in the real source, with its docs, when one is on disk:
--   * a library's -sources.jar in the Gradle cache (Android .aar libraries too)
--   * the Android SDK sources, for classes in android.jar
-- Anything else stays on the decompiled view.
local M = {}

local cache_dir = vim.fn.stdpath("cache") .. "/jar-sources"
local gradle_files = vim.fn.expand("~/.gradle/caches/modules-2/files-2.1")

local function run(cmd)
    local result = vim.system(cmd, { text = true }):wait()
    return result.code == 0 and result.stdout or nil
end

local function first(paths)
    table.sort(paths)
    return paths[#paths]
end

-- Gradle unpacks an Android .aar to .../transforms/<hash>/transformed/<name>/jars/classes.jar,
-- a path without group or version. Find the .aar it came from by its classes.jar size.
local function aar_for(classes_jar, name)
    local stat = vim.uv.fs_stat(classes_jar)
    if not stat then
        return nil
    end
    for _, aar in ipairs(vim.fn.glob(gradle_files .. "/*/*/*/*/" .. name .. ".aar", false, true)) do
        local listing = run({ "unzip", "-l", aar, "classes.jar" }) or ""
        if tonumber(listing:match("(%d+)%s+%S+%s+%S+%s+classes%.jar")) == stat.size then
            return aar
        end
    end
end

-- The source tree for a jar: { root = dir } with files laid out by package, or nil.
local function source_root(jar)
    -- Android SDK: <sdk>/platforms/android-36/android.jar -> <sdk>/sources/android-36*
    local sdk, platform = jar:match("^(.*)/platforms/([^/]+)/android%.jar$")
    if sdk then
        local dir = first(vim.fn.glob(sdk .. "/sources/" .. platform .. "*", false, true))
            or first(vim.fn.glob(sdk .. "/sources/android-*", false, true))
        return dir and { root = dir }
    end

    -- Gradle module cache: <files-2.1>/<group>/<artifact>/<version>/<hash>/<file>
    local artifact = jar
    local name = jar:match("/transformed/([^/]+)/jars/classes%.jar$")
    if name then
        artifact = aar_for(jar, name)
    end
    if not artifact or artifact:sub(1, #gradle_files) ~= gradle_files then
        return nil
    end
    local sources = vim.fn.glob(vim.fs.dirname(vim.fs.dirname(artifact)) .. "/*/*-sources.jar", false, true)[1]
    if not sources then
        return nil
    end

    -- Unzip each sources jar once; later lookups read the files
    local dir = cache_dir .. "/" .. vim.fn.sha256(sources):sub(1, 16)
    if not vim.uv.fs_stat(dir .. "/.done") then
        vim.fn.mkdir(dir, "p")
        if not run({ "unzip", "-q", "-o", sources, "-d", dir }) then
            return nil
        end
        io.open(dir .. "/.done", "w"):close()
    end
    return { root = dir }
end

local java_modifiers = {
    public = true, protected = true, private = true, static = true, abstract = true,
    final = true, synchronized = true, native = true, default = true,
}

-- Does this line declare `sym`? Covers Kotlin and Java types, Kotlin fun/val/var
-- (with type parameters and receivers), and Java methods and fields.
local function declares(line, sym)
    local code = line:gsub("//.*$", "")
    local s = vim.pesc(sym)
    for _, kw in ipairs({ "class", "interface", "object", "typealias", "enum", "record" }) do
        if code:match("%f[%w]" .. kw .. "%s+" .. s .. "%f[^%w_]") then
            return true
        end
    end

    local rest = code:match("%f[%w]fun%s+(.*)") or code:match("%f[%w]va[lr]%s+(.*)")
    if rest then
        local head = rest:gsub("^%b<>%s*", ""):match("^([^(:=]*)") or ""
        head = head:gsub("%b<>", ""):gsub("%s+$", "")
        return head:match("([%w_]+)$") == sym
    end

    local word = code:match("^%s*([%w_]+)")
    return java_modifiers[word] ~= nil and code:match("%f[%w_]" .. s .. "%s*[(=;]") ~= nil
end

-- The name a decompiled declaration line declares, e.g.
-- "public final val kotlin.Int.milliseconds: kotlin.time.Duration" -> "milliseconds"
local function declared_name(line)
    local code = line:gsub("/%*.-%*/", "")
    for _, kw in ipairs({ "class", "interface", "object", "typealias", "enum", "record" }) do
        local name = code:match("%f[%w]" .. kw .. "%s+([%w_]+)")
        if name then
            return name
        end
    end
    local rest = code:match("%f[%w]fun%s+(.*)") or code:match("%f[%w]va[lr]%s+(.*)")
    if rest then
        local head = rest:gsub("^%b<>%s*", ""):match("^([^(:=]*)") or ""
        return head:gsub("%b<>", ""):gsub("%s+$", ""):match("([%w_]+)$")
    end
    return code:match("([%w_]+)%s*%(")
end

-- Files of the class's package, most likely first: <Class>.kt/.java, the file a
-- <Name>Kt facade usually comes from, then common code before platform code.
local function candidates(root, entry)
    local pkg, cls = entry:match("^(.*)/([^/$]+)[^/]*%.class$")
    if not pkg then
        pkg, cls = "", entry:match("^([^/$]+)[^/]*%.class$")
    end
    local seen, files = {}, {}
    for _, pattern in ipairs({ root .. "/" .. pkg .. "/*", root .. "/**/" .. pkg .. "/*" }) do
        for _, f in ipairs(vim.fn.glob(pattern, false, true)) do
            if not seen[f] and (f:match("%.kt$") or f:match("%.java$")) then
                seen[f] = true
                files[#files + 1] = f
            end
        end
    end

    local base = cls:gsub("Kt$", "")
    local function rank(f)
        local file = vim.fs.basename(f):gsub("%.%w+$", "")
        if file == cls then return 0 end
        if file == base then return 1 end
        if f:find("/common", 1, true) then return 2 end
        return 3
    end
    table.sort(files, function(a, b)
        local ra, rb = rank(a), rank(b)
        return ra == rb and a < b or ra < rb
    end)
    return files
end

local function declared_package(file)
    local n = 0
    for line in io.lines(file) do
        local pkg = line:match("^%s*package%s+([%w_.]+)")
        n = n + 1
        if pkg or n > 50 then
            return pkg
        end
    end
end

-- Some sources jars don't mirror the package in their folders (kotlinx.coroutines.flow
-- lives in commonMain/flow/operators/), so fall back to every file of that package.
local function package_files(root, entry, skip)
    local pkg = (entry:match("^(.*)/[^/]+$") or ""):gsub("/", ".")
    local files = {}
    for _, f in ipairs(vim.fn.glob(root .. "/**/*.{kt,java}", false, true)) do
        if not skip[f] and declared_package(f) == pkg then
            files[#files + 1] = f
        end
    end
    table.sort(files, function(a, b)
        local ca, cb = a:find("/common", 1, true) ~= nil, b:find("/common", 1, true) ~= nil
        if ca ~= cb then
            return ca
        end
        return a < b
    end)
    return files
end

local function search(files, sym)
    for _, file in ipairs(files) do
        local lnum = 0
        for line in io.lines(file) do
            lnum = lnum + 1
            if declares(line, sym) then
                return file, lnum
            end
        end
    end
end

local function find_declaration(root, entry, sym)
    local files = candidates(root, entry)
    local file, lnum = search(files, sym)
    if file then
        return file, lnum
    end
    local seen = {}
    for _, f in ipairs(files) do
        seen[f] = true
    end
    return search(package_files(root, entry, seen), sym)
end

-- Exact name match: vim.fn.bufnr() treats the name as a pattern
local function buf_named(name)
    for _, b in ipairs(vim.api.nvim_list_bufs()) do
        if vim.api.nvim_buf_get_name(b) == name then
            return b
        end
    end
    return -1
end

local function show(win, name, file, lnum)
    local buf = buf_named(name)
    if buf == -1 then
        buf = vim.api.nvim_create_buf(true, false)
        vim.api.nvim_buf_set_name(buf, name)
    end
    -- A buffer with this name may already exist without our content: ShaDa
    -- recreates jumplist entries from past sessions as empty placeholders.
    if not vim.b[buf].jar_source then
        -- No swapfile before loading: another Neovim's .swp would block it (E325)
        vim.bo[buf].swapfile = false
        vim.bo[buf].buftype = "nofile"
        vim.bo[buf].bufhidden = "hide"
        vim.fn.bufload(buf)
        vim.bo[buf].modifiable = true
        vim.api.nvim_buf_set_lines(buf, 0, -1, false, vim.fn.readfile(file))
        vim.bo[buf].modifiable = false
        vim.bo[buf].filetype = file:match("%.java$") and "java" or "kotlin"
        vim.b[buf].jar_source = true
    end
    -- keepjumps: a plain buffer switch would add the decompiled buffer to the
    -- jumplist, and Ctrl-O into it would swap straight back to the source
    vim.api.nvim_win_call(win, function()
        vim.cmd("keepjumps buffer " .. buf)
        vim.api.nvim_win_set_cursor(win, { lnum, 0 })
        vim.cmd("keepjumps normal! ^zz")
    end)
end

-- After the LSP has jumped into the decompiled buffer: if the real source is
-- on disk, show it at the same declaration instead.
local function swap_to_source(jarbuf, uri)
    local win = vim.api.nvim_get_current_win()
    if vim.api.nvim_win_get_buf(win) ~= jarbuf then
        return
    end
    local jar, entry = uri:match("^jar://(.-)!/(.+%.class)$")
    if not jar then
        return
    end
    jar = vim.uri_decode(jar)
    -- The jump lands on the declaration line; the cursor may not be on the name
    local sym = declared_name(vim.api.nvim_get_current_line()) or vim.fn.expand("<cword>")
    local tree = sym and sym ~= "" and source_root(jar)
    if not tree then
        return
    end

    local file, lnum = find_declaration(tree.root, entry, sym)
    if not file then
        return
    end
    show(win, "jarsrc://" .. file:sub(#tree.root + 2), file, lnum)
end

function M.setup()
    vim.api.nvim_create_autocmd("BufReadCmd", {
        pattern = { "jar://*", "jrt://*" },
        callback = function(opt)
            local client = vim.lsp.get_clients({ name = "kotlin_lsp" })[1]
            if not client then
                return
            end

            -- Fill the buffer before Neovim moves the cursor into it
            local result = client:request_sync("workspace/textDocumentContent", { uri = opt.match }, 10000, 0)
            if not (result and result.result) then
                return
            end
            -- Before filling it: no swapfile, so another Neovim (or a stale
            -- .swp) viewing the same class can't block it with E325
            vim.bo[opt.buf].swapfile = false
            vim.bo[opt.buf].buftype = "nofile"
            vim.api.nvim_buf_set_lines(opt.buf, 0, -1, false, vim.split(result.result.text, "\n"))
            vim.bo[opt.buf].bufhidden = "hide"
            vim.bo[opt.buf].buflisted = false
            vim.bo[opt.buf].modifiable = false
            vim.bo[opt.buf].filetype = opt.match:match("%.java$") and "java" or "kotlin"
        end,
    })

    -- Swap on display, not on load: the quickfix list loads every location
    -- before one is picked. Scheduled so the jump has placed the cursor first.
    vim.api.nvim_create_autocmd("BufWinEnter", {
        pattern = "jar://*",
        callback = function(opt)
            vim.schedule(function()
                local ok, err = pcall(swap_to_source, opt.buf, opt.match)
                if not ok then
                    vim.notify("jar sources: " .. err, vim.log.levels.WARN)
                end
            end)
        end,
    })
end

return M
