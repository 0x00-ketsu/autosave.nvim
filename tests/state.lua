local action = require('autosave.action')
local autosave = require('autosave')
local cmd = require('autosave.cmd')
local path = vim.fn.tempname()
vim.fn.writefile({ 'old' }, path)
local buf = vim.fn.bufadd(path)
vim.fn.bufload(buf)
autosave.setup({ events = {}, prompt = { enable = false }, debounce_delay = 100 })
assert(autosave.status(buf).state == 'idle', 'unmodified buffer starts idle')
assert(not pcall(autosave.status, 999999), 'invalid buffer is rejected')
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'new' })
cmd.save(buf)
assert(autosave.status(buf).state == 'pending', 'scheduled buffer is pending')
assert(
  vim.wait(1000, function()
    return autosave.status(buf).state == 'saved'
  end),
  'saved state'
)
assert(vim.fn.readfile(path)[1] == 'new', 'status did not modify text')
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'unsaved edit' })
assert(autosave.status(buf).state == 'idle', 'a new unscheduled edit is not saved')
vim.api.nvim_buf_call(buf, function()
  vim.cmd('write')
end)
assert(autosave.status(buf).state == 'idle', 'manual write is not an autosave result')
autosave.setup({
  events = {},
  conditions = { filename_is_not = { vim.fn.fnamemodify(path, ':t') } },
})
local excluded = autosave.status(buf)
assert(excluded.state == 'excluded' and excluded.reason == 'filename_excluded', 'excluded reason')
action.disable()
assert(autosave.status(buf).state == 'disabled', 'disabled takes precedence')
vim.api.nvim_buf_delete(buf, { force = true })
assert(not pcall(autosave.status, buf), 'wiped buffer is invalid')
vim.fn.delete(path)
print('autosave state tests passed')
