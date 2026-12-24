local autosave = require('autosave')
local config = require('autosave.config')
local utils = require('autosave.utils')

local M = {}
local timers = {}
local generation = 0
local failures = {}
local conflicts = {}
local sequence = 0
local pending = {}

local function cancel_timers()
  generation = generation + 1
  pending = {}
  for key, timer in pairs(timers) do
    timer:stop()
    timer:close()
    timers[key] = nil
  end
end

local function report_failure(buf, err)
  local name = vim.api.nvim_buf_is_valid(buf) and vim.api.nvim_buf_get_name(buf) or tostring(buf)
  local message = name .. ': ' .. (tostring(err):match('^[^\n]+') or tostring(err))
  if failures[buf] ~= message then
    failures[buf] = message
    utils.notify('Autosave failed: ' .. message, vim.log.levels.ERROR)
  end
end

local function save_batch(trigger_buf)
  local buffers = config.opts.write_all_buffers and vim.api.nvim_list_bufs() or { trigger_buf }
  local candidates = {}
  for _, buf in ipairs(buffers) do
    if utils.can_save(buf) then
      candidates[#candidates + 1] = buf
    end
  end
  if #candidates == 0 then
    return
  end

  local context = vim.api.nvim_buf_is_valid(trigger_buf) and trigger_buf or candidates[1]
  vim.g.auto_save_abort = false
  if autosave.hook_before_saving then
    vim.api.nvim_buf_call(context, autosave.hook_before_saving)
  end
  if vim.g.auto_save_abort or not vim.g.autosave_state then
    return
  end

  local saved, failed = 0, 0
  for _, buf in ipairs(candidates) do
    if utils.can_save(buf) then
      local check_group = vim.api.nvim_create_augroup('AutosaveChecktime', { clear = true })
      vim.api.nvim_create_autocmd('FileChangedShell', {
        group = check_group,
        buffer = buf,
        callback = function()
          conflicts[buf] = true
        end,
      })
      local checked, check_err = pcall(vim.cmd.checktime, { args = { tostring(buf) } })
      vim.api.nvim_del_augroup_by_id(check_group)
      local ok, err
      if not checked then
        ok, err = false, check_err
      elseif conflicts[buf] then
        ok, err = false, 'file changed externally; resolve the conflict before saving'
      else
        ok, err = pcall(vim.api.nvim_buf_call, buf, function()
          vim.cmd('silent write')
        end)
      end
      if ok then
        failures[buf] = nil
        saved = saved + 1
      else
        failed = failed + 1
        report_failure(buf, err)
      end
    end
  end
  if saved > 0 and failed == 0 then
    if autosave.hook_after_saving then
      vim.api.nvim_buf_call(context, autosave.hook_after_saving)
    end
    local prompt = config.opts.prompt
    if prompt.enable then
      local message = type(prompt.message) == 'function' and prompt.message()
        or tostring(prompt.message)
      if prompt.style == 'notify' then
        utils.notify(message)
      else
        print(message)
      end
    end
  end
end

---Schedule a save for the event's buffer.
---@param buf? integer
function M.save(buf)
  buf = type(buf) == 'number' and buf or vim.api.nvim_get_current_buf()
  if not vim.g.autosave_state then
    return
  end
  if not config.opts.write_all_buffers and not utils.can_save(buf) then
    return
  end
  local delay = config.opts.debounce_delay
  if delay <= 0 then
    save_batch(buf)
    return
  end
  local key = config.opts.write_all_buffers and 0 or buf
  local timer = timers[key]
  if not timer then
    timer = assert(vim.uv.new_timer())
    timers[key] = timer
  end
  timer:stop()
  sequence = sequence + 1
  local token = sequence
  pending[key] = token
  local scheduled_generation = generation
  timer:start(delay, 0, function()
    vim.schedule(function()
      if scheduled_generation ~= generation or timers[key] ~= timer or pending[key] ~= token then
        return
      end
      timers[key] = nil
      pending[key] = nil
      timer:close()
      save_batch(buf)
    end)
  end)
end

function M.load_autocmds()
  M.unload_autocmds()
  local group = vim.api.nvim_create_augroup('AUTOSAVE', { clear = true })
  if #config.opts.events > 0 then
    vim.api.nvim_create_autocmd(config.opts.events, {
      group = group,
      callback = function(event)
        M.save(event.buf)
      end,
    })
  end
  vim.api.nvim_create_autocmd({ 'BufReadPost', 'BufWritePost' }, {
    group = group,
    callback = function(event)
      conflicts[event.buf] = nil
      failures[event.buf] = nil
    end,
  })
end

function M.unload_autocmds()
  cancel_timers()
  local group = vim.api.nvim_create_augroup('AUTOSAVE', { clear = true })
  vim.api.nvim_clear_autocmds({ group = group })
end

return M
