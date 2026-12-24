local action = require('autosave.action')
local autosave = require('autosave')
local cmd = require('autosave.cmd')
local path = vim.fn.tempname()
vim.fn.writefile({ 'disk original' }, path)
local buf = vim.fn.bufadd(path)
vim.fn.bufload(buf)
vim.api.nvim_set_current_buf(buf)
vim.bo[buf].autoread = false
autosave.setup({ events = {}, prompt = { enable = false }, debounce_delay = 0 })
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'local edit' })
local user_called = 0
local g = vim.api.nvim_create_augroup('UserFileChange', { clear = true })
vim.api.nvim_create_autocmd('FileChangedShell', {
  group = g,
  buffer = buf,
  callback = function()
    user_called = user_called + 1
  end,
})
vim.fn.writefile({ 'external edit' }, path)
local future = os.time() + 5
assert(vim.uv.fs_utime(path, future, future))
vim.cmd.checktime({ args = { tostring(buf) } })
assert(user_called == 1, 'existing file-change handler must run')
assert(autosave.status(buf).state == 'conflict', 'change observed before save must become conflict')
cmd.save(buf)
assert(vim.fn.readfile(path)[1] == 'external edit', 'auto save must not overwrite conflict')
action.disable()
assert(autosave.status(buf).state == 'conflict', 'conflict remains visible when disabled')
action.enable()
assert(autosave.status(buf).state == 'conflict', 'conflict survives disable and enable')
vim.cmd('edit!')
assert(autosave.status(buf).state ~= 'conflict', 'manual reload resolves conflict')
vim.bo[buf].autoread = true
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'second local edit' })
vim.fn.writefile({ 'second external edit' }, path)
assert(vim.uv.fs_utime(path, future + 5, future + 5))
vim.cmd.checktime({ args = { tostring(buf) } })
assert(autosave.status(buf).state == 'conflict', 'autoread must preserve modified buffers')
assert(vim.fn.readfile(path)[1] == 'second external edit', 'external content remains intact')
vim.api.nvim_del_augroup_by_id(g)
action.disable()
vim.api.nvim_buf_delete(buf, { force = true })
vim.fn.delete(path)
print('autosave conflict tests passed')
