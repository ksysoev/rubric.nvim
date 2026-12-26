-- The demo's scripts: what stops `mise run demo` (demo/render.sh), and that no older GIF survives a
-- failed take. They run in a copy of demo/ with stubs for vhs and the other tools, so nothing is
-- rendered or downloaded. And what the real tapes have in common: their look and their files.

local MiniTest = require("mini.test")

local eq = MiniTest.expect.equality

local root = vim.fn.getcwd()
local dir ---@type string the copy's root

local function write(path, text)
  vim.fn.mkdir(vim.fs.dirname(path), "p")
  local file = assert(io.open(path, "w"))
  file:write(text)
  file:close()
end

local function stub(name, body)
  local path = dir .. "/bin/" .. name
  write(path, "#!/bin/sh\n" .. body .. "\n")
  vim.fn.setfperm(path, "rwxr-xr-x")
end

-- Run a script of the copy with more environment variables: its exit code and its output, stdout and
-- stderr.
local function run_with(env, ...)
  local result = vim
    .system({ "sh", ... }, {
      cwd = dir,
      text = true,
      clear_env = true,
      env = vim.tbl_extend("force", {
        PATH = dir .. "/bin:/usr/bin:/bin",
        HOME = dir .. "/home",
        RUBRIC_NVIM_BIN = vim.v.progpath,
        VIMRUNTIME = vim.env.VIMRUNTIME,
      }, env),
    })
    :wait(20000)
  return result.code, result.stdout .. result.stderr
end

local function run(...)
  return run_with({}, ...)
end

local function has_gif(clip)
  return vim.uv.fs_stat(("%s/demo/out/%s.gif"):format(dir, clip)) ~= nil
end

local function contains(text, part)
  eq({ text, text:find(part, 1, true) ~= nil }, { text, true })
end

local T = MiniTest.new_set({
  hooks = {
    pre_case = function()
      dir = vim.fn.tempname()
      for _, name in ipairs({ "render.sh", "deps.sh", "nvim.sh", "init.lua" }) do
        write(dir .. "/demo/" .. name, table.concat(vim.fn.readfile(root .. "/demo/" .. name), "\n") .. "\n")
      end
      write(dir .. "/demo/hero.tape", "")
      write(dir .. "/demo/other.tape", "")
      -- The font is looked for as on Linux, whatever this machine has.
      stub("uname", "echo Linux")
      stub("fc-list", "")
      for _, style in ipairs({ "Regular", "Bold", "Italic", "BoldItalic" }) do
        write(("%s/home/.local/share/fonts/JetBrainsMonoNerdFontMono-%s.ttf"):format(dir, style), "")
      end
      stub("git", "")
      stub("ttyd", "")
      stub("ffmpeg", "")
      -- Writes the GIF of the tape it is given.
      stub("vhs", 'echo new > "demo/out/$(basename "$1" .tape).gif"')
    end,
    post_case = function()
      vim.fn.delete(dir, "rf")
    end,
  },
})

T["render.sh renders every clip, or the ones named"] = function()
  eq((run("demo/render.sh", "other")), 0)
  eq({ has_gif("hero"), has_gif("other") }, { false, true })
  eq((run("demo/render.sh")), 0)
  eq({ has_gif("hero"), has_gif("other") }, { true, true })
end

T["render.sh names an unknown clip"] = function()
  local code, output = run("demo/render.sh", "hero", "nope")
  eq(code, 1)
  contains(output, "unknown clip 'nope' (the clips: hero other)")
  eq(has_gif("hero"), false)
end

T["render.sh names a missing tool"] = function()
  vim.fn.delete(dir .. "/bin/vhs")
  local code, output = run("demo/render.sh")
  eq(code, 1)
  contains(output, "missing: vhs")
end

T["render.sh names the font when a file of it is missing"] = function()
  vim.fn.delete(dir .. "/home/.local/share/fonts/JetBrainsMonoNerdFontMono-Bold.ttf")
  local code, output = run("demo/render.sh")
  eq(code, 1)
  contains(output, "missing: the font JetBrainsMono Nerd Font Mono")
  contains(output, "mise run demo:font")
end

T["a failed take names its clip and leaves no GIF, old or half-written"] = function()
  write(dir .. "/demo/out/hero.gif", "old")
  write(dir .. "/demo/out/other.gif", "old")
  stub("vhs", "echo half > demo/out/hero.gif; exit 1")
  local code, output = run("demo/render.sh")
  eq(code, 1)
  contains(output, "demo: hero: vhs failed (exit 1)")
  eq({ has_gif("hero"), has_gif("other") }, { false, false })
end

T["a tape that writes no GIF fails"] = function()
  write(dir .. "/demo/out/hero.gif", "old")
  stub("vhs", "")
  local code, output = run("demo/render.sh", "hero")
  eq(code, 1)
  contains(output, "demo: hero: vhs wrote no demo/out/hero.gif")
  eq(has_gif("hero"), false)
end

T["render.sh starts the nvim command itself when its binary's path does not last (an AppImage)"] = function()
  stub("appimage", "printf /tmp/.mount_gone/usr/bin/nvim")
  stub("vhs", 'echo "nvim: $RUBRIC_DEMO_NVIM"; echo new > demo/out/hero.gif')
  local appimage = dir .. "/bin/appimage"
  local code, output = run_with({ RUBRIC_NVIM_BIN = appimage }, "demo/render.sh", "hero")
  eq(code, 0)
  contains(output, "nvim: " .. appimage .. "\n")
end

T["nvim.sh gives the editor directories of its own"] = function()
  stub("nvim", 'env | grep "^XDG_" | sort; echo "$@"')
  local code, output = run("demo/nvim.sh", "page.md")
  eq(code, 0)
  local count = 0
  for name, value in output:gmatch("(XDG_%u+_%u+)=([^\n]*)") do
    count = count + 1
    eq({ name, value:find("/.tests/demo/xdg/", 1, true) ~= nil }, { name, true })
  end
  eq(count, 6)
  contains(output, "/demo/init.lua page.md")
end

-- The lines of a real tape that start with a word.
local function tape_lines(path, word)
  return vim.tbl_filter(function(line)
    return vim.startswith(line, word .. " ")
  end, vim.fn.readfile(path))
end

T["every tape has the hero clip's settings, its own GIF and a document of its own"] = function()
  local settings = tape_lines(root .. "/demo/hero.tape", "Set")
  local clips = {}
  for _, path in ipairs(vim.fn.glob(root .. "/demo/*.tape", true, true)) do
    local clip = vim.fn.fnamemodify(path, ":t:r")
    clips[#clips + 1] = clip
    eq({ clip, tape_lines(path, "Set") }, { clip, settings })
    eq(tape_lines(path, "Output"), { ("Output demo/out/%s.gif"):format(clip) })
    local text = table.concat(vim.fn.readfile(path), "\n")
    local document = text:match("demo/nvim%.sh (demo/" .. clip .. "/[%w-]+%.md)")
    eq({ clip, document ~= nil and vim.uv.fs_stat(root .. "/" .. document) ~= nil }, { clip, true })
  end
  table.sort(clips)
  eq(clips, { "hero", "lists", "mermaid", "tables" })
end

return T
