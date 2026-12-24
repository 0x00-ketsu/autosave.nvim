vim.opt.runtimepath:prepend(vim.fn.getcwd())
local action = require('autosave.action')
local autosave = require('autosave')
local cmd = require('autosave.cmd')
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, 'p')
local function file(name)
  local path = dir .. '/' .. name
  vim.fn.writefile({ 'old' }, path)
  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  return buf, path
end
local function change(buf, text)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { text })
end
local function content(path)
  return vim.fn.readfile(path)[1]
end
local function setup(opts)
  opts = vim.tbl_extend(
    'force',
    { prompt = { enable = false }, events = {}, debounce_delay = 30 },
    opts or {}
  )
  autosave.setup(opts)
end
local a, pa = file('a.txt')
local b, pb = file('b.txt')
setup()
change(a, 'a1')
cmd.save(a)
vim.api.nvim_set_current_buf(b)
assert(
  vim.wait(500, function()
    return content(pa) == 'a1'
  end),
  'event buffer should be saved'
)
assert(content(pb) == 'old', 'current buffer must not replace event buffer')

change(a, 'a2')
cmd.save(a)
action.disable()
vim.wait(80)
assert(content(pa) == 'a1', 'disable must cancel pending save')
setup({ conditions = { filename_is_not = { 'b.txt' } }, write_all_buffers = true })
change(b, 'b1')
cmd.save(a)
assert(
  vim.wait(500, function()
    return content(pa) == 'a2'
  end),
  'eligible buffer should save'
)
assert(content(pb) == 'old', 'excluded buffer must not save')

local before, after = 0, 0
autosave.hook_before_saving = function()
  before = before + 1
end
autosave.hook_after_saving = function()
  after = after + 1
end
change(a, 'a3')
cmd.save(a)
assert(before == 0 and after == 0, 'hooks must not run while merely queued')
assert(vim.wait(500, function()
  return content(pa) == 'a3'
end))
assert(before == 1 and after == 1, 'hooks must surround actual batch')
autosave.hook_before_saving = function()
  vim.g.auto_save_abort = true
end
change(a, 'a4')
cmd.save(a)
vim.wait(80)
assert(content(pa) == 'a3', 'abort must prevent writing')
autosave.hook_before_saving = nil

local notifications = {}
local original_notify = vim.notify
vim.notify = function(message, level)
  notifications[#notifications + 1] = { message, level }
end
local fail_group = vim.api.nvim_create_augroup('AutosaveTestFailure', { clear = true })
vim.api.nvim_create_autocmd('BufWritePre', {
  group = fail_group,
  buffer = a,
  callback = function()
    error('simulated write failure')
  end,
})
local after_before_failure = after
cmd.save(a)
vim.wait(80)
cmd.save(a)
vim.wait(80)
assert(#notifications == 1, 'identical write failures must not flood notifications')
assert(notifications[1][2] == vim.log.levels.ERROR, 'write failures must be errors')
assert(content(pa) == 'a3' and vim.bo[a].modified, 'failed writes must preserve changes')
assert(after == after_before_failure, 'failed writes must not call the after hook')
vim.api.nvim_del_augroup_by_id(fail_group)
vim.fn.writefile({ 'external' }, pa)
local future = os.time() + 3
assert(vim.uv.fs_utime(pa, future, future))
cmd.save(a)
vim.wait(80)
assert(content(pa) == 'external' and vim.bo[a].modified, 'external changes must not be overwritten')
assert(#notifications == 2, 'a changed failure must be reported')
vim.notify = original_notify

setup({ enable = false })
assert(
  not vim.g.autosave_state and #vim.api.nvim_get_autocmds({ group = 'AUTOSAVE' }) == 0,
  'setup disable'
)
setup({ events = { 'BufLeave' } })
local events = vim.api.nvim_get_autocmds({ group = 'AUTOSAVE', event = 'BufLeave' })
assert(#events == 1 and events[1].event == 'BufLeave', 'custom events must replace defaults')
action.disable()
vim.api.nvim_buf_delete(a, { force = true })
vim.api.nvim_buf_delete(b, { force = true })
vim.fn.delete(dir, 'rf')
print('autosave tests passed')

dofile('tests/state.lua')

dofile('tests/conflict.lua')

dofile('tests/batch.lua')

dofile('tests/review_regressions.lua')

dofile('tests/interaction.lua')

dofile('tests/metadata.lua')

dofile('tests/events.lua')

dofile('tests/ctime.lua')

dofile('tests/conflict_config.lua')
