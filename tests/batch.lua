local action = require('autosave.action')
local autosave = require('autosave')
local cmd = require('autosave.cmd')
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, 'p')
local function buffer(name)
  local path = dir .. '/' .. name
  vim.fn.writefile({ 'old' }, path)
  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'changed' })
  return buf, path
end
local a, pa = buffer('fail.txt')
local b, pb = buffer('ok.txt')
local messages = {}
local notify = vim.notify
vim.notify = function(msg, level)
  messages[#messages + 1] = { msg, level }
end
local group = vim.api.nvim_create_augroup('BatchFailureTest', { clear = true })
vim.api.nvim_create_autocmd('BufWritePre', {
  group = group,
  buffer = a,
  callback = function()
    error('test failure')
  end,
})
autosave.setup({
  events = {},
  prompt = { enable = false },
  write_all_buffers = true,
  debounce_delay = 0,
})
cmd.save(a)
assert(vim.fn.readfile(pb)[1] == 'changed', 'healthy buffer must save')
assert(vim.fn.readfile(pa)[1] == 'old', 'failing buffer must remain unchanged on disk')
assert(
  #messages == 1 and messages[1][1]:match('saved 1') and messages[1][1]:match('failed 1'),
  'partial batch summary'
)
assert(autosave.status(a).state == 'error', 'error status recorded')
assert(autosave.status(b).state == 'saved', 'success status recorded')
vim.cmd.source('plugin/autosave.vim')
vim.api.nvim_set_current_buf(b)
local output = vim.fn.execute('ASStatus')
assert(
  output:find('fail.txt', 1, true) and output:find('error', 1, true),
  'status command includes other errors'
)
assert(not vim.bo[b].modified and vim.bo[a].modified, 'status command is read-only')
vim.api.nvim_buf_set_lines(b, 0, -1, false, { 'changed again' })
cmd.save(a)
assert(#messages == 1, 'same failure summary is deduplicated')
vim.api.nvim_del_augroup_by_id(group)
local group2 = vim.api.nvim_create_augroup('BatchFailureTest2', { clear = true })
vim.api.nvim_create_autocmd('BufWritePre', {
  group = group2,
  buffer = b,
  callback = function()
    error('different failure')
  end,
})
vim.api.nvim_buf_set_lines(b, 0, -1, false, { 'new failure' })
cmd.save(b)
assert(#messages == 2, 'a different failing buffer must be reported even with equal counts')
vim.api.nvim_del_augroup_by_id(group2)
cmd.save(b)
assert(autosave.status(b).state == 'saved', 'a successful retry clears the error')
local group3 = vim.api.nvim_create_augroup('BatchFailureTest3', { clear = true })
vim.api.nvim_create_autocmd('BufWritePre', {
  group = group3,
  buffer = b,
  callback = function()
    error('different failure')
  end,
})
vim.api.nvim_buf_set_lines(b, 0, -1, false, { 'failure again' })
cmd.save(b)
assert(#messages == 3, 'success resets summary deduplication')
vim.api.nvim_del_augroup_by_id(group3)
vim.notify = notify
action.disable()
vim.api.nvim_buf_delete(a, { force = true })
vim.api.nvim_buf_delete(b, { force = true })
vim.fn.delete(dir, 'rf')
print('autosave batch tests passed')
