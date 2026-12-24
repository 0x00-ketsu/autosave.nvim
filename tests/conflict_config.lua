local autosave = require('autosave')
local cmd = require('autosave.cmd')
local state = require('autosave.state')
local path = vim.fn.tempname()
vim.fn.writefile({ 'disk' }, path)
local buf = vim.fn.bufadd(path)
vim.fn.bufload(buf)
autosave.setup({ events = {}, debounce_delay = 0, prompt = { enable = false } })
state.result(buf, 'conflict', 'external change')
autosave.setup({
  conflict_detection = false,
  events = {},
  debounce_delay = 0,
  prompt = { enable = false },
})
assert(autosave.status(buf).state ~= 'conflict', 'disabling detection clears conflicts')
assert(
  #vim.api.nvim_get_autocmds({ group = 'AUTOSAVE', event = 'FileChangedShell' }) == 0,
  'disabled detection removes the file-change handler'
)
vim.api.nvim_buf_set_lines(buf, 0, -1, false, { 'edited' })
cmd.save(buf)
assert(vim.fn.readfile(path)[1] == 'edited', 'disabled detection allows normal saves')
autosave.setup({ events = {}, debounce_delay = 0, prompt = { enable = false } })
assert(
  #vim.api.nvim_get_autocmds({ group = 'AUTOSAVE', event = 'FileChangedShell' }) == 1,
  'detection is enabled by default'
)
require('autosave.action').disable()
vim.api.nvim_buf_delete(buf, { force = true })
vim.fn.delete(path)
print('autosave conflict configuration tests passed')
