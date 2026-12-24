local action = require('autosave.action')
local autosave = require('autosave')
local path = vim.fn.tempname() .. '.txt'
vim.fn.writefile({ 'old' }, path)
local buf = vim.fn.bufadd(path)
vim.fn.bufload(buf)
vim.api.nvim_set_current_buf(buf)
autosave.setup({ events = {}, prompt = { enable = false }, debounce_delay = 0 })
local group = vim.api.nvim_create_augroup('UnrelatedHandler', { clear = true })
vim.api.nvim_create_autocmd(
  'FileChangedShell',
  { group = group, pattern = '*.unrelated', callback = function() end }
)
local observer =
  vim.api.nvim_get_autocmds({ group = 'AUTOSAVE', event = 'FileChangedShell' })[1].callback
vim.v.fcs_choice = ''
observer({ buf = buf })
assert(vim.v.fcs_choice == 'ask', 'unrelated handlers must not suppress normal handling')
vim.api.nvim_del_augroup_by_id(group)
local matching = vim.api.nvim_create_augroup('MatchingHandler', { clear = true })
vim.api.nvim_create_autocmd('FileChangedShell', {
  group = matching,
  pattern = '*.txt',
  callback = function() end,
})
vim.v.fcs_choice = ''
observer({ buf = buf })
assert(vim.v.fcs_choice == '', 'matching handler retains control of the choice')
vim.api.nvim_del_augroup_by_id(matching)
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'local' })
action.disable()
local user_group = vim.api.nvim_create_augroup('DisabledUserHandler', { clear = true })
vim.api.nvim_create_autocmd(
  'FileChangedShell',
  { group = user_group, buffer = buf, callback = function() end }
)
vim.fn.writefile({ 'external' }, path)
local future = os.time() + 8
assert(vim.uv.fs_utime(path, future, future))
vim.cmd.checktime({ args = { tostring(buf) } })
action.disable()
action.enable()
assert(
  autosave.status(buf).state == 'conflict',
  'change noticed while disabled must remain blocked'
)
assert(vim.fn.readfile(path)[1] == 'external', 'external data remains intact')
vim.api.nvim_del_augroup_by_id(user_group)
action.disable()
vim.api.nvim_buf_delete(buf, { force = true })
vim.fn.delete(path)
print('autosave review regression tests passed')
