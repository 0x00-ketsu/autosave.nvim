local action = require('autosave.action')
local autosave = require('autosave')
local cmd = require('autosave.cmd')
local dir = vim.fn.tempname()
vim.fn.mkdir(dir, 'p')
local function open_file(name)
  local path = dir .. '/' .. name
  vim.fn.writefile({ 'old' }, path)
  local buf = vim.fn.bufadd(path)
  vim.fn.bufload(buf)
  vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'local' })
  return buf, path
end
autosave.setup({ events = {}, debounce_delay = 0, prompt = { enable = false } })
local a, pa = open_file('changed')
vim.fn.writefile({ 'external data' }, pa)
local group = vim.api.nvim_create_augroup('AutosaveMetadataTest', { clear = true })
vim.api.nvim_create_autocmd('User', {
  group = group,
  pattern = 'AutosaveMetadataTest',
  callback = function()
    cmd.save(a)
  end,
})
vim.api.nvim_exec_autocmds('User', { pattern = 'AutosaveMetadataTest' })
assert(vim.fn.readfile(pa)[1] == 'external data', 'deferred check must not overwrite')
assert(autosave.status(a).state == 'conflict', 'metadata change must be a conflict')
local b, pb = open_file('deleted')
vim.fn.delete(pb)
cmd.save(b)
assert(vim.fn.filereadable(pb) == 0, 'deleted file must not be silently recreated')
assert(autosave.status(b).state == 'conflict', 'deleted file must be a conflict')
vim.api.nvim_del_augroup_by_id(group)
action.disable()
vim.api.nvim_buf_delete(a, { force = true })
vim.api.nvim_buf_delete(b, { force = true })
vim.fn.delete(dir, 'rf')
print('autosave metadata tests passed')
