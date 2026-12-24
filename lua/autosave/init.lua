local config = require('autosave.config')

local M = {}

---@param buf? integer
---@return AutosaveStatus
function M.status(buf)
  return require('autosave.state').status(buf)
end

---@param opts ASConfig?
M.setup = function(opts)
  config.setup(opts)
  require('autosave.cmd').configure()
  if config.opts.enable == true then
    vim.g.autosave_state = true
    require('autosave.action').enable()
  else
    if vim.g.autosave_state then
      require('autosave.cmd').pause()
    end
    require('autosave.cmd').unload_autocmds()
    vim.g.autosave_state = false
    require('autosave.state').refresh_all()
  end
end

-- Hook function before activate the plugin
M.hook_before_enable = nil
-- Hook function after activate the plugin
M.hook_after_enable = nil

-- Hook function before disactivate the plugin
M.hook_before_disable = nil
-- Hook function after disactivate the plugin
M.hook_after_disable = nil

-- Hook function before saving
M.hook_before_saving = nil
-- Hook function after saving
M.hook_after_saving = nil

return M
