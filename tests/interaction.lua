local autosave = require('autosave')
local cmd = require('autosave.cmd')
local state = require('autosave.state')
local path = vim.fn.tempname()
vim.fn.writefile({ 'disk' }, path)
local buf = vim.fn.bufadd(path)
vim.fn.bufload(buf)
vim.api.nvim_set_current_buf(buf)
autosave.setup({ events = {}, debounce_delay = 0, prompt = { enable = false } })
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'local' })
state.result(buf, 'conflict', 'external change')
local original = vim.ui.select
local actions = { 1, 'Compare differences' }
vim.ui.select = function(items, _, callback)
  local choice = table.remove(actions, 1)
  callback(type(choice) == 'number' and items[choice] or choice)
end
cmd.failures(true)
assert(vim.wo.diff, 'disk comparison opens in diff mode')
assert(vim.api.nvim_buf_get_lines(0, 0, -1, false)[1] == 'disk', 'disk side shows file')
assert(not vim.bo.modifiable, 'disk side is read-only')
vim.cmd('normal q')
assert(vim.api.nvim_get_current_buf() == buf and not vim.wo.diff, 'q closes comparison')
assert(autosave.status(buf).state == 'conflict', 'comparison keeps conflict')
actions = { 1, 'Keep buffer and overwrite disk', 'Cancel' }
cmd.failures(true)
assert(vim.fn.readfile(path)[1] == 'disk', 'cancelling does not overwrite')
vim.fn.writefile({ 'changed after comparison' }, path)
actions = { 1, 'Keep buffer and overwrite disk', 'Confirm' }
cmd.failures(true)
assert(vim.fn.readfile(path)[1] == 'changed after comparison', 'stale comparison cannot overwrite')
actions = { 1, 'Compare differences' }
cmd.failures(true)
vim.cmd('normal q')
actions = { 1, 'Keep buffer and overwrite disk', 'Confirm' }
cmd.failures(true)
assert(vim.fn.readfile(path)[1] == 'local', 'confirmed overwrite saves buffer')
assert(autosave.status(buf).state ~= 'conflict', 'confirmed overwrite resolves conflict')
vim.ui.select = original
require('autosave.action').disable()
vim.api.nvim_buf_delete(buf, { force = true })
vim.fn.delete(path)
print('autosave interaction tests passed')
