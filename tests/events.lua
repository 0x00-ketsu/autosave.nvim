local action = require('autosave.action')
local autosave = require('autosave')
local state = require('autosave.state')
local path = vim.fn.tempname()
vim.fn.writefile({ 'old' }, path)
local buf = vim.fn.bufadd(path)
vim.fn.bufload(buf)
autosave.setup({ events = {}, prompt = { enable = false } })
local seen = {}
local group = vim.api.nvim_create_augroup('AutosaveStatusEventsTest', { clear = true })
vim.api.nvim_create_autocmd('User', {
  group = group,
  pattern = 'AutosaveStatusChanged',
  callback = function(event)
    if event.data.bufnr == buf then
      table.insert(seen, event.data.status.state)
    end
  end,
})
state.result(buf, 'conflict', 'changed')
assert(vim.wait(500, function()
  return vim.tbl_contains(seen, 'conflict')
end))
local count = #seen
state.result(buf, 'conflict', 'changed')
vim.wait(25)
assert(#seen == count, 'identical status event is deduplicated')
action.disable()
assert(autosave.status(buf).state == 'conflict' and not autosave.status(buf).enabled)
assert(
  vim.wait(500, function()
    return #seen > count
  end),
  'disabled flag change sends event'
)
vim.api.nvim_del_augroup_by_id(group)
vim.api.nvim_buf_delete(buf, { force = true })
vim.fn.delete(path)
print('autosave status event tests passed')
