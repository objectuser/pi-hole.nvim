-- A minimal, dependency-free test runner.
--
--   nvim --headless -u NONE --cmd "set rtp+=." -c "luafile tests/run.lua"
--
-- Set SPEC to a file or directory to run a subset. Spec files (`*_spec.lua`)
-- use the globals `describe`, `it`, `before_each` and `after_each`.

local root = vim.fn.getcwd()
package.path = root .. "/tests/?.lua;" .. package.path

local function new_node(name, parent)
  return { name = name, parent = parent, before = {}, after = {}, children = {}, tests = {} }
end

local top = new_node("", nil)
local current = top

function describe(name, fn)
  local node = new_node(name, current)
  table.insert(current.children, node)
  current = node
  fn()
  current = node.parent
end

function it(name, fn)
  table.insert(current.tests, { name = name, fn = fn })
end

function before_each(fn)
  table.insert(current.before, fn)
end

function after_each(fn)
  table.insert(current.after, fn)
end

local spec = vim.env.SPEC
local files
if spec and spec ~= "" then
  files = vim.fn.isdirectory(spec) == 1 and vim.fn.globpath(spec, "**/*_spec.lua", false, true) or { spec }
else
  files = vim.fn.globpath(root .. "/tests", "**/*_spec.lua", false, true)
end
table.sort(files)

for _, file in ipairs(files) do
  local fnode = new_node(vim.fn.fnamemodify(file, ":."), top)
  table.insert(top.children, fnode)
  current = fnode
  local ok, err = pcall(dofile, file)
  if not ok then
    table.insert(fnode.tests, {
      name = "load spec",
      fn = function()
        error(err, 0)
      end,
    })
  end
  current = top
end

local passed, failed, failures = 0, 0, {}

local function traceback(err)
  return debug.traceback(tostring(err), 2)
end

local function run_test(node, test, path)
  local hooks_before, hooks_after = {}, {}
  local chain = {}
  local n = node
  while n do
    table.insert(chain, 1, n)
    n = n.parent
  end
  for _, c in ipairs(chain) do
    vim.list_extend(hooks_before, c.before)
  end
  for i = #chain, 1, -1 do
    vim.list_extend(hooks_after, chain[i].after)
  end

  local err
  for _, hook in ipairs(hooks_before) do
    local ok, e = xpcall(hook, traceback)
    if not ok then
      err = e
      break
    end
  end
  if not err then
    local ok, e = xpcall(test.fn, traceback)
    if not ok then
      err = e
    end
  end
  for _, hook in ipairs(hooks_after) do
    local ok, e = xpcall(hook, traceback)
    if not ok and not err then
      err = e
    end
  end

  local label = path .. " " .. test.name
  if err then
    failed = failed + 1
    table.insert(failures, { label = label, err = err })
    io.stdout:write("  FAIL " .. test.name .. "\n")
  else
    passed = passed + 1
    io.stdout:write("  ok   " .. test.name .. "\n")
  end
end

local function run_node(node, path, depth)
  if node.name ~= "" then
    io.stdout:write(string.rep("  ", depth) .. node.name .. "\n")
    path = path == "" and node.name or (path .. " " .. node.name)
    depth = depth + 1
  end
  for _, test in ipairs(node.tests) do
    io.stdout:write(string.rep("  ", depth - 1))
    run_test(node, test, path)
  end
  for _, child in ipairs(node.children) do
    run_node(child, path, depth)
  end
end

run_node(top, "", 0)

io.stdout:write(string.format("\n%d passed, %d failed\n", passed, failed))
for _, f in ipairs(failures) do
  io.stdout:write("\nFAILED: " .. f.label .. "\n" .. f.err .. "\n")
end
io.stdout:flush()
os.exit(failed == 0 and 0 or 1)
