---@type OptConfig
local defaults = {
  enable = true,
  prompt = {
    enable = true,
    style = 'stdout',
    message = function()
      return 'Autosave: saved at ' .. vim.fn.strftime('%H:%M:%S')
    end,
  },
  events = { 'InsertLeave', 'TextChanged' },
  conditions = {
    exists = true,
    modifiable = true,
    filename_is_not = {},
    filetype_is_not = {},
  },
  conflict_detection = true,
  write_all_buffers = false,
  debounce_delay = 135,
}

local M = { plugin_name = 'autosave.nvim' }

---@type OptConfig
M.opts = nil

---Assign options
---
---@param opts ASConfig?
M.setup = function(opts)
  M.opts = vim.tbl_deep_extend('force', {}, defaults, opts or {})
  if opts and opts.events ~= nil then
    M.opts.events = vim.deepcopy(opts.events)
  end
  if opts and opts.conditions then
    for _, key in ipairs({ 'filename_is_not', 'filetype_is_not' }) do
      if opts.conditions[key] ~= nil then
        M.opts.conditions[key] = vim.deepcopy(opts.conditions[key])
      end
    end
  end
end

M.setup()

return M
