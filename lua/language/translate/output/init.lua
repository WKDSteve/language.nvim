---@module 'language.translate.output'
---@brief Delivers translated text to its destination (popup/replace/buffer/…).
---@description
--- `popup` (the default) is read-only and non-mutating, shown via
--- `ui.kit` (hard dependency, matches the rest of the plugin's UI).
--- `replace`/`insert` mutate the source buffer; `buffer`/`vsplit`/`split`/`tab`
--- open the translation in a new, normal (writable, named-on-save) buffer;
--- `clipboard`/`notify` are non-mutating side channels.

require("language.config.@types")

local api = vim.api

local M = {}

---@internal
---Set lines of the source buffer, or say why it cannot be done (it is read-only for edits, 'modifiable' is off).
---@param bufnr integer
---@param first integer        0-based
---@param last integer         0-based, exclusive
---@param lines string[]
---@return nil
local function set_lines(bufnr, first, last, lines)
  local ok, err = pcall(api.nvim_buf_set_lines, bufnr, first, last, false, lines)
  if not ok then
    require("lib.nvim.notify")
      .create("[language.translate]")
      .error("Could not write translation: " .. tostring(err))
  end
end

---@internal
---Replace a buffer line range with translated lines.
---@param bufnr integer
---@param s integer            1-based inclusive
---@param e integer            1-based inclusive
---@param lines string[]
---@return nil
local function out_replace(bufnr, s, e, lines)
  if not api.nvim_buf_is_valid(bufnr) then
    return
  end
  set_lines(bufnr, s - 1, e, lines)
end

---@internal
---Insert translated lines just below the range.
---@param bufnr integer
---@param _s integer
---@param e integer
---@param lines string[]
---@return nil
local function out_insert(bufnr, _s, e, lines)
  if not api.nvim_buf_is_valid(bufnr) then
    return
  end
  set_lines(bufnr, e, e, lines)
end

---@internal
---Show translated lines in a read-only, cursor-anchored kit popup. Focusable
---(scrollable/yankable) and closes with q/<Esc> (kit's `nice_quit`).
---@param lines string[]
---@param title string|nil
---@return nil
local function out_popup(lines, title)
  local width = 1
  for _, l in ipairs(lines) do
    width = math.max(width, vim.fn.strdisplaywidth(l))
  end
  width = math.min(width + 2, math.floor(vim.o.columns * 0.8))
  local height = math.min(#lines, math.floor(vim.o.lines * 0.6))

  require("ui.kit").surface.open({
    lines = lines,
    title = title and (" " .. title .. " ") or nil,
    relative = "cursor",
    width = math.max(width, 10),
    height = math.max(height, 1),
    enter = true,
    nice_quit = true,
    modifiable = false,
    filetype = "language-translate-popup",
  })
end

---Where the user was while asking for a translation.
---@class Language.Translate.Asked
---@field win integer
---@field buf integer  what the window showed

---Show `buf` in the window it was asked for, or beside it. The focus goes there only when the user is still in that
---window. When the window is closed, or `buf` would take the place of another buffer, it stays hidden and the user is
---told its number.
---@param buf integer
---@param layout "buffer"|"vsplit"|"split"|"tab"
---@param asked Language.Translate.Asked|nil  nil: the current window
---@return nil
function M.show(buf, layout, asked)
  local function open()
    if layout == "vsplit" then
      vim.cmd("vsplit")
    elseif layout == "split" then
      vim.cmd("split")
    elseif layout == "tab" then
      -- not `tabnew`: it leaves an empty buffer behind in the list
      vim.cmd("tab split")
    elseif vim.wo.winfixbuf then
      -- a window that keeps its buffer (a tree, a list): beside it instead of nowhere
      vim.cmd("split")
    end
    -- (a split takes the option along)
    api.nvim_set_option_value("winfixbuf", false, { scope = "local", win = 0 })
    api.nvim_win_set_buf(0, buf)
  end

  if not asked then
    open()
  elseif
    not api.nvim_win_is_valid(asked.win)
    or (layout == "buffer" and api.nvim_win_get_buf(asked.win) ~= asked.buf)
  then
    require("lib.nvim.notify").create("[language.translate]").info(
      ("The translation is ready, but its window is closed or shows something else: :buffer %d"):format(
        buf
      )
    )
  elseif api.nvim_get_current_win() == asked.win then
    open()
  else
    api.nvim_win_call(asked.win, open)
  end
end

---@internal
---Open `lines` in a fresh, normal (writable) unnamed buffer, optionally inside
---a new split/tab first. Inherits the source buffer's filetype when given.
---@param lines string[]
---@param layout "buffer"|"vsplit"|"split"|"tab"
---@param source_bufnr integer|nil
---@param asked Language.Translate.Asked|nil
---@return nil
local function out_new_buffer(lines, layout, source_bufnr, asked)
  local buf = api.nvim_create_buf(true, false)
  api.nvim_buf_set_lines(buf, 0, -1, false, lines)
  M.show(buf, layout, asked)

  if source_bufnr and api.nvim_buf_is_valid(source_bufnr) then
    local ft = api.nvim_get_option_value("filetype", { buf = source_bufnr })
    if ft and ft ~= "" then
      vim.bo[buf].filetype = ft
    end
  end
end

---Deliver `lines` via `mode`.
---@param mode LanguageTranslateOutput
---@param lines string[]
---@param ctx { bufnr: integer, s: integer, e: integer, target?: string, asked?: Language.Translate.Asked }
---@return nil
function M.apply(mode, lines, ctx)
  if mode == "replace" then
    out_replace(ctx.bufnr, ctx.s, ctx.e, lines)
  elseif mode == "insert" then
    out_insert(ctx.bufnr, ctx.s, ctx.e, lines)
  elseif mode == "buffer" or mode == "vsplit" or mode == "split" or mode == "tab" then
    ---@cast mode "buffer"|"vsplit"|"split"|"tab"
    out_new_buffer(lines, mode, ctx.bufnr, ctx.asked)
  elseif mode == "clipboard" then
    local text = table.concat(lines, "\n")
    -- `vim.fn.setreg("+", text)` does not raise when there is no clipboard
    -- provider -- it silently does nothing -- so a bare pcall around it was
    -- never proof the system clipboard actually received anything. This
    -- goes through lib.nvim's verified writer instead, which confirms the
    -- register round-trip before reporting success and falls back to an
    -- external tool (xclip/wl-copy/pbcopy/clip.exe) when there is none.
    require("lib.nvim.cross.copy_to_clipboard")(text)
    -- The unnamed register is ordinary Vim state, not tied to any clipboard
    -- provider, so a plain setreg is fine here.
    pcall(vim.fn.setreg, '"', text)
  elseif mode == "notify" then
    require("lib.nvim.notify").create("[language.translate]").info(table.concat(lines, "\n"))
  else -- "popup" and any unknown mode
    out_popup(lines, ctx.target)
  end
end

return M
