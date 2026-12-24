---@class ASConfig
---@field enable? boolean
---@field prompt? Config.prompt
---@field events? string[]
---@field conditions? Config.conditions
---@field conflict_detection? boolean
---@field write_all_buffers? boolean
---@field debounce_delay? number

---@class OptConfig
---@field enable boolean
---@field prompt Config.prompt
---@field events string[]
---@field conditions Config.conditions
---@field conflict_detection boolean
---@field write_all_buffers boolean
---@field debounce_delay number

---@class Config.prompt
---@field enable boolean
---@field style string
---@field message string | fun(): string

---@class Config.conditions
---@field exists boolean
---@field modifiable boolean
---@field filename_is_not string[]
---@field filetype_is_not string[]

---@class AutosaveStatus
---@field state 'disabled'|'pending'|'excluded'|'conflict'|'error'|'saved'|'idle'
---@field reason? string
---@field last_result? 'saved'|'conflict'|'error'
---@field bufnr integer
---@field path string
---@field enabled boolean
