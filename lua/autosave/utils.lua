local config = require('autosave.config')
local M = {}

---Show a plugin notification without replacing the user's notification handler.
---@param message string
---@param level? integer
function M.notify(message, level)
  vim.notify(message, level or vim.log.levels.INFO, { title = config.plugin_name })
end

---@param buf integer
---@return boolean
function M.can_save(buf, allow_missing)
  if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
    return false
  end
  local opts = vim.bo[buf]
  if opts.buftype ~= '' or not opts.modified or opts.readonly or not opts.modifiable then
    return false
  end
  local name = vim.api.nvim_buf_get_name(buf)
  local conditions = config.opts.conditions
  if name == '' or (conditions.exists and not allow_missing and vim.fn.filereadable(name) ~= 1) then
    return false
  end
  return not vim.tbl_contains(conditions.filename_is_not, vim.fn.fnamemodify(name, ':t'))
    and not vim.tbl_contains(conditions.filetype_is_not, opts.filetype)
end

return M
