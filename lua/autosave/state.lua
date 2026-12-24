local config = require('autosave.config')
local M = {}
local records = {}

local function record(buf)
  records[buf] = records[buf] or {}
  return records[buf]
end

function M.pending(buf, value)
  record(buf).pending = value
  M.changed(buf)
end

function M.result(buf, result, reason)
  local item = record(buf)
  item.pending = false
  item.last_result = result
  if result == 'error' or result == 'conflict' then
    item.failure = result
    item.reason = reason
  else
    item.failure = nil
    item.reason = nil
  end
  M.changed(buf)
end

function M.clear_pending()
  for buf, item in pairs(records) do
    item.pending = false
    M.changed(buf)
  end
end

function M.refresh_all()
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      M.changed(buf)
    end
  end
end

function M.is_conflict(buf)
  return records[buf] and records[buf].failure == 'conflict' or false
end

function M.resolve(buf, result)
  local item = record(buf)
  item.failure = nil
  item.reason = nil
  item.last_result = result
  M.changed(buf)
end

local function exclusion(buf)
  local opts = vim.bo[buf]
  if not vim.api.nvim_buf_is_loaded(buf) then
    return 'unloaded'
  end
  if opts.buftype ~= '' then
    return 'special_buffer'
  end
  if opts.readonly then
    return 'readonly'
  end
  if not opts.modifiable then
    return 'unmodifiable'
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == '' then
    return 'unnamed'
  end
  local conditions = config.opts.conditions
  if conditions.exists and vim.fn.filereadable(name) ~= 1 then
    return 'file_missing'
  end
  if vim.tbl_contains(conditions.filename_is_not, vim.fn.fnamemodify(name, ':t')) then
    return 'filename_excluded'
  end
  if vim.tbl_contains(conditions.filetype_is_not, opts.filetype) then
    return 'filetype_excluded'
  end
end

function M.status(buf)
  buf = buf or vim.api.nvim_get_current_buf()
  if buf == 0 then
    buf = vim.api.nvim_get_current_buf()
  end
  if type(buf) ~= 'number' or not vim.api.nvim_buf_is_valid(buf) then
    error('Invalid buffer: ' .. tostring(buf))
  end
  local item = records[buf] or {}
  local state, reason
  if item.failure then
    state, reason = item.failure, item.reason
  elseif not vim.g.autosave_state then
    state = 'disabled'
  else
    reason = exclusion(buf)
    if reason then
      state = 'excluded'
    elseif item.pending then
      state = 'pending'
    elseif item.last_result == 'saved' and not vim.bo[buf].modified then
      state = 'saved'
    else
      state = 'idle'
    end
  end
  return {
    state = state,
    reason = reason,
    last_result = item.last_result,
    bufnr = buf,
    path = vim.api.nvim_buf_get_name(buf),
    enabled = vim.g.autosave_state == true,
  }
end

local previous = {}
function M.changed(buf)
  if not vim.api.nvim_buf_is_valid(buf) then
    return
  end
  local status = M.status(buf)
  local signature = vim.inspect(status)
  if previous[buf] == signature then
    return
  end
  previous[buf] = signature
  vim.schedule(function()
    if vim.api.nvim_buf_is_valid(buf) then
      vim.api.nvim_exec_autocmds(
        'User',
        { pattern = 'AutosaveStatusChanged', data = { bufnr = buf, status = status } }
      )
    end
  end)
end

local group = vim.api.nvim_create_augroup('AutosaveState', { clear = true })
vim.api.nvim_create_autocmd({ 'BufDelete', 'BufWipeout' }, {
  group = group,
  callback = function(event)
    records[event.buf] = nil
    previous[event.buf] = nil
  end,
})
vim.api.nvim_create_autocmd({ 'TextChanged', 'TextChangedI', 'BufEnter' }, {
  group = group,
  callback = function(event)
    M.changed(event.buf)
  end,
})
vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufWritePost' }, {
  group = group,
  callback = function(event)
    M.resolve(event.buf, nil)
  end,
})

return M
