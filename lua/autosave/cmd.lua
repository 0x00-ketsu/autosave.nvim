local autosave = require('autosave')
local config = require('autosave.config')
local state = require('autosave.state')
local utils = require('autosave.utils')

local M = {}
local timers = {}
local generation = 0
local failures = {}
local sequence = 0
local pending = {}
local last_summary
local batch_active = false
local disabled_snapshots = {}
local compared_snapshots = {}
local disk_snapshots = {}
local content_snapshots = {}
local max_digest_bytes = 4 * 1024 * 1024

local function cancel_timers()
  generation = generation + 1
  state.clear_pending()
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

local conflict_reason = 'file changed externally; resolve the conflict before saving'

local function disk_identity(buf)
  if not vim.api.nvim_buf_is_valid(buf) or not vim.api.nvim_buf_is_loaded(buf) then
    return nil
  end
  local name = vim.api.nvim_buf_get_name(buf)
  if name == '' or vim.bo[buf].buftype ~= '' then
    return nil
  end
  local stat = vim.uv.fs_stat(name)
  if not stat then
    return 'missing:' .. name
  end
  return table.concat({
    name,
    stat.dev,
    stat.ino,
    stat.size,
    stat.mtime.sec,
    stat.mtime.nsec,
    stat.ctime.sec,
    stat.ctime.nsec,
  }, ':')
end

-- Bound synchronous I/O; an unavailable or unstable digest keeps conflict protection enabled.
local function read_content_snapshot(buf)
  local before = disk_identity(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  local stat = vim.uv.fs_stat(name)
  if not before or not stat or stat.type ~= 'file' or stat.size > max_digest_bytes then
    return nil
  end
  local fd = vim.uv.fs_open(name, 'r', 438)
  if not fd then
    return nil
  end
  local data = vim.uv.fs_read(fd, stat.size, 0)
  vim.uv.fs_close(fd)
  if not data or #data ~= stat.size or before ~= disk_identity(buf) then
    return nil
  end
  local ok, digest = pcall(vim.fn.sha256, data)
  if not ok or before ~= disk_identity(buf) then
    return nil
  end
  return { identity = before, stat = stat, digest = digest }
end

local function remember_disk(buf)
  if not config.opts.conflict_detection then
    return
  end
  disk_snapshots[buf] = disk_identity(buf)
  content_snapshots[buf] = read_content_snapshot(buf)
end

local function reconcile_ctime(buf)
  local baseline = content_snapshots[buf]
  local old_identity = disk_snapshots[buf]
  local stat = vim.uv.fs_stat(vim.api.nvim_buf_get_name(buf))
  if not baseline or baseline.identity ~= old_identity or not stat then
    return false
  end
  local old = baseline.stat
  if
    old.dev ~= stat.dev
    or old.ino ~= stat.ino
    or old.mode ~= stat.mode
    or old.size ~= stat.size
    or old.mtime.sec ~= stat.mtime.sec
    or old.mtime.nsec ~= stat.mtime.nsec
  then
    return false
  end
  local current = read_content_snapshot(buf)
  if not current or current.digest ~= baseline.digest then
    return false
  end
  disk_snapshots[buf] = current.identity
  content_snapshots[buf] = current
  return true
end

for _, buf in ipairs(vim.api.nvim_list_bufs()) do
  remember_disk(buf)
end

function M.configure()
  if not config.opts.conflict_detection then
    disk_snapshots = {}
    content_snapshots = {}
    disabled_snapshots = {}
    compared_snapshots = {}
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if state.is_conflict(buf) then
        state.resolve(buf, nil)
        failures[buf] = nil
      end
    end
  else
    for _, buf in ipairs(vim.api.nvim_list_bufs()) do
      if
        vim.api.nvim_buf_is_loaded(buf)
        and not vim.bo[buf].modified
        and not disk_snapshots[buf]
      then
        remember_disk(buf)
      end
    end
  end
end

function M.pause()
  disabled_snapshots = {}
  if not config.opts.conflict_detection then
    return
  end
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    disabled_snapshots[buf] = disk_identity(buf)
  end
end

function M.resume()
  for buf, before in pairs(config.opts.conflict_detection and disabled_snapshots or {}) do
    if
      vim.api.nvim_buf_is_valid(buf)
      and vim.api.nvim_buf_is_loaded(buf)
      and vim.bo[buf].modified
      and disk_identity(buf) ~= before
      and not reconcile_ctime(buf)
    then
      state.result(buf, 'conflict', conflict_reason)
      vim.schedule(function()
        if vim.g.autosave_state and state.is_conflict(buf) then
          report_failure(buf, conflict_reason)
        end
      end)
    end
  end
  disabled_snapshots = {}
end

local snapshots_group = vim.api.nvim_create_augroup('AutosaveDisabledSnapshots', { clear = true })
vim.api.nvim_create_autocmd(
  { 'BufReadPost', 'BufNewFile', 'BufWritePost', 'BufDelete', 'BufWipeout' },
  {
    group = snapshots_group,
    callback = function(event)
      failures[event.buf] = nil
      local removed = event.event == 'BufWipeout' or event.event == 'BufDelete'
      if removed then
        disk_snapshots[event.buf] = nil
        content_snapshots[event.buf] = nil
      else
        remember_disk(event.buf)
      end
      compared_snapshots[event.buf] = nil
      if event.event == 'BufWritePost' and not batch_active then
        last_summary = nil
      end
      if not vim.g.autosave_state then
        disabled_snapshots[event.buf] = not removed and disk_identity(event.buf) or nil
      end
    end,
  }
)

local function has_matching_handler(buf, own_group)
  local name = vim.api.nvim_buf_get_name(buf)
  local tail = vim.fn.fnamemodify(name, ':t')
  for _, autocmd in ipairs(vim.api.nvim_get_autocmds({ event = 'FileChangedShell' })) do
    if autocmd.group ~= own_group then
      if autocmd.buflocal then
        if autocmd.buf == buf then
          return true
        end
      else
        local ok, regex = pcall(vim.fn.glob2regpat, autocmd.pattern)
        if ok and (vim.fn.match(name, regex) >= 0 or vim.fn.match(tail, regex) >= 0) then
          return true
        end
      end
    end
  end
  return false
end

local function save_batch(trigger_buf)
  local buffers = config.opts.write_all_buffers and vim.api.nvim_list_bufs() or { trigger_buf }
  local candidates = {}
  for _, buf in ipairs(buffers) do
    if utils.can_save(buf, true) then
      local before = disk_snapshots[buf]
      if
        config.opts.conflict_detection
        and before
        and disk_identity(buf) ~= before
        and not reconcile_ctime(buf)
      then
        state.result(buf, 'conflict', conflict_reason)
      end
    end
    if utils.can_save(buf) or state.is_conflict(buf) then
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

  local saved, failed, conflict_count = 0, 0, 0
  local details = {}
  batch_active = true
  for _, buf in ipairs(candidates) do
    if utils.can_save(buf) or state.is_conflict(buf) then
      if
        config.opts.conflict_detection
        and disk_snapshots[buf]
        and disk_identity(buf) ~= disk_snapshots[buf]
        and not reconcile_ctime(buf)
      then
        state.result(buf, 'conflict', conflict_reason)
      end
      local checked, check_err = pcall(vim.cmd.checktime, { args = { tostring(buf) } })
      local ok, err
      if not checked then
        ok, err = false, check_err
      elseif state.is_conflict(buf) then
        ok, err = false, conflict_reason
      else
        ok, err = pcall(vim.api.nvim_buf_call, buf, function()
          vim.cmd('silent write')
        end)
      end
      if ok then
        state.result(buf, 'saved')
        failures[buf] = nil
        saved = saved + 1
      else
        failed = failed + 1
        local kind = state.is_conflict(buf) and 'conflict' or 'error'
        local reason = tostring(err):match('^[^\n]+') or tostring(err)
        state.result(buf, kind, reason)
        if kind == 'conflict' then
          conflict_count = conflict_count + 1
        end
        details[#details + 1] = tostring(buf) .. ':' .. kind .. ':' .. reason
      end
    end
  end
  batch_active = false
  if failed > 0 then
    table.sort(details)
    local signature = saved .. ':' .. table.concat(details, '|')
    if signature ~= last_summary then
      last_summary = signature
      if saved > 0 then
        utils.notify(
          ('Autosave: saved %d, failed %d (%d conflicts); see :ASFailures'):format(
            saved,
            failed,
            conflict_count
          ),
          vim.log.levels.ERROR
        )
      else
        for _, buf in ipairs(candidates) do
          local status = state.status(buf)
          if status.state == 'error' or status.state == 'conflict' then
            report_failure(buf, status.reason)
          end
        end
      end
    end
  elseif saved > 0 then
    last_summary = nil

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

local function failure_buffers(conflicts_only)
  local items = {}
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if vim.api.nvim_buf_is_loaded(buf) then
      local s = state.status(buf)
      if s.state == 'conflict' or (not conflicts_only and s.state == 'error') then
        items[#items + 1] = { buf = buf, status = s }
      end
    end
  end
  return items
end

local function compare(buf)
  local name = vim.api.nvim_buf_get_name(buf)
  local lines = vim.fn.filereadable(name) == 1 and vim.fn.readfile(name) or {}
  compared_snapshots[buf] = disk_identity(buf)
  local source = vim.fn.bufwinid(buf)
  local source_created = source == -1
  if source == -1 then
    vim.cmd('sbuffer ' .. buf)
    source = vim.api.nvim_get_current_win()
  else
    vim.api.nvim_set_current_win(source)
  end
  local source_diff = vim.wo[source].diff
  vim.cmd('diffthis')
  vim.cmd('rightbelow vsplit')
  local scratch = vim.api.nvim_create_buf(false, true)
  vim.api.nvim_win_set_buf(0, scratch)
  vim.api.nvim_buf_set_lines(scratch, 0, -1, false, lines)
  vim.bo[scratch].modifiable = false
  vim.bo[scratch].bufhidden = 'wipe'
  vim.cmd('diffthis')
  vim.keymap.set('n', 'q', function()
    vim.cmd('close')
    if source_created and vim.api.nvim_win_is_valid(source) then
      vim.api.nvim_win_close(source, true)
    elseif vim.api.nvim_win_is_valid(source) and not source_diff then
      vim.api.nvim_win_call(source, function()
        vim.cmd('diffoff')
      end)
    end
  end, { buffer = scratch, desc = 'Close autosave comparison' })
end

local function conflict_display_path(path)
  local cwd = vim.fn.getcwd()
  local home = vim.uv.os_homedir()
  local function within(base)
    base = base:gsub('/+$', '')
    return base ~= '' and path:sub(1, #base + 1) == base .. '/'
  end
  if within(cwd) then
    return path:sub(#cwd:gsub('/+$', '') + 2)
  end
  if home and within(home) then
    return '~/' .. path:sub(#home:gsub('/+$', '') + 2)
  end
  return path
end

local function resolve_conflict(buf)
  local path = vim.api.nvim_buf_get_name(buf)
  local before = disk_identity(buf)
  local display_path = conflict_display_path(path)
  vim.ui.select(
    { 'Compare differences', 'Reload from disk', 'Keep buffer and overwrite disk', 'Cancel' },
    { prompt = 'Resolve conflict: ' .. display_path },
    function(choice)
      if not choice or choice == 'Cancel' or not vim.api.nvim_buf_is_valid(buf) then
        return
      end
      if choice == 'Compare differences' then
        return compare(buf)
      end
      if choice == 'Reload from disk' and vim.fn.filereadable(path) ~= 1 then
        return utils.notify('Cannot reload: the file is missing.', vim.log.levels.WARN)
      end
      if
        choice == 'Keep buffer and overwrite disk'
        and compared_snapshots[buf]
        and compared_snapshots[buf] ~= before
      then
        return utils.notify('File changed after comparison; review it again.', vim.log.levels.WARN)
      end
      vim.ui.select(
        { 'Cancel', 'Confirm' },
        { prompt = choice .. ': ' .. display_path .. '?' },
        function(answer)
          if answer ~= 'Confirm' or not vim.api.nvim_buf_is_valid(buf) then
            return
          end
          if disk_identity(buf) ~= before then
            return utils.notify(
              'File changed again; review the latest disk content.',
              vim.log.levels.WARN
            )
          end
          local ok, err = pcall(vim.api.nvim_buf_call, buf, function()
            vim.cmd(choice == 'Reload from disk' and 'edit!' or 'write!')
          end)
          if ok then
            compared_snapshots[buf] = nil
          end
          if not ok then
            utils.notify('Autosave: ' .. tostring(err), vim.log.levels.ERROR)
          end
        end
      )
    end
  )
end

function M.failures(conflicts_only)
  local items = failure_buffers(conflicts_only)
  if #items == 0 then
    return utils.notify(conflicts_only and 'No autosave conflicts.' or 'No autosave failures.')
  end
  vim.ui.select(items, {
    prompt = conflicts_only and 'Autosave conflicts' or 'Autosave failures',
    format_item = function(item)
      local path = conflicts_only and conflict_display_path(item.status.path) or item.status.path
      return ('%s: %s (%s)'):format(path, item.status.state, item.status.reason or '')
    end,
  }, function(item)
    if item and item.status.state == 'conflict' and vim.api.nvim_buf_is_valid(item.buf) then
      resolve_conflict(item.buf)
    end
  end)
end

---Schedule a save for the event's buffer.
---@param buf? integer
function M.save(buf)
  buf = type(buf) == 'number' and buf or vim.api.nvim_get_current_buf()
  if not vim.g.autosave_state then
    return
  end
  if not config.opts.write_all_buffers and not utils.can_save(buf, true) then
    return
  end
  local delay = config.opts.debounce_delay
  if delay <= 0 then
    save_batch(buf)
    return
  end
  local key = config.opts.write_all_buffers and 0 or buf
  if key == 0 then
    state.clear_pending()
    for _, candidate in ipairs(vim.api.nvim_list_bufs()) do
      if utils.can_save(candidate, true) then
        state.pending(candidate, true)
      end
    end
  else
    state.pending(buf, true)
  end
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
      if key == 0 then
        state.clear_pending()
      else
        state.pending(buf, false)
      end
      save_batch(buf)
    end)
  end)
end

function M.load_autocmds()
  M.unload_autocmds()
  local group = vim.api.nvim_create_augroup('AUTOSAVE', { clear = true })
  if config.opts.conflict_detection then
    vim.api.nvim_create_autocmd('FileChangedShell', {
      group = group,
      callback = function(event)
        if vim.api.nvim_buf_is_valid(event.buf) and vim.bo[event.buf].modified then
          state.result(event.buf, 'conflict', conflict_reason)
          if batch_active then
            return
          end
          vim.schedule(function()
            if vim.g.autosave_state and state.is_conflict(event.buf) then
              report_failure(event.buf, conflict_reason)
            end
          end)
        elseif not has_matching_handler(event.buf, group) then
          -- Preserve Neovim's default handling for clean buffers when no other handler exists.
          vim.v.fcs_choice = 'ask'
        end
      end,
    })
  end
  if #config.opts.events > 0 then
    vim.api.nvim_create_autocmd(config.opts.events, {
      group = group,
      callback = function(event)
        M.save(event.buf)
      end,
    })
  end
end

function M.status()
  local current = vim.api.nvim_get_current_buf()
  local lines = {}
  local function add(buf, status)
    local name = vim.api.nvim_buf_get_name(buf)
    if name == '' then
      name = '[No Name]'
    end
    lines[#lines + 1] = ('%s: %s%s'):format(
      name,
      status.state,
      status.reason and (' (' .. status.reason .. ')') or ''
    )
  end
  add(current, state.status(current))
  for _, buf in ipairs(vim.api.nvim_list_bufs()) do
    if buf ~= current and vim.api.nvim_buf_is_loaded(buf) then
      local status = state.status(buf)
      if
        status.state == 'conflict'
        or status.state == 'error'
        or (
          status.state == 'disabled'
          and (status.last_result == 'conflict' or status.last_result == 'error')
        )
      then
        add(buf, status)
      end
    end
  end
  print(table.concat(lines, '\n'))
end

function M.unload_autocmds()
  cancel_timers()
  local group = vim.api.nvim_create_augroup('AUTOSAVE', { clear = true })
  vim.api.nvim_clear_autocmds({ group = group })
end

return M
