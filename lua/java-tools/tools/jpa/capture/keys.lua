---@mod java-tools.tools.jpa.capture.keys keys of the capture buffer

local M = {}

---Sets the keys of a capture view.
---@param view java-tools.capture.View
---@param current fun(): table|nil The running capture, or the last one.
---@param capture table The capture module, for pause and stop.
function M.set(view, current, capture)
  local replay = require('java-tools.tools.jpa.capture.replay')
  local views = require('java-tools.tools.jpa.capture.view')
  local util = require('java-tools.core.util')

  ---Runs `fn` with the capture and the statement under the cursor.
  local function with(fn)
    return function()
      local r = views.at(view)
      local st = current()

      if r and st then
        fn(st, r)
      end
    end
  end

  local keys = {
    {
      '<CR>',
      function()
        views.toggle(view)
      end,
      'Values and frames',
    },
    { 'gd', with(function(st, r)
      replay.jump(st.root, r)
    end), 'Go to the place that ran it' },
    { 'r', with(function(st, r)
      replay.sql(st.root, st.hello or {}, r)
    end), 'Run again in the SQL console' },
    { 'R', with(function(st, r)
      replay.jpql(st.root, r)
    end), 'Run the repository method as JPQL' },
    { 'e', with(function(st, r)
      replay.explain(st.root, st.hello or {}, r, false)
    end), 'Plan' },
    { 'E', with(function(st, r)
      replay.explain(st.root, st.hello or {}, r, true)
    end), 'Measured plan' },
    {
      'n',
      function()
        views.filter(view)
      end,
      'Only N+1 selects',
    },
    {
      'p',
      function()
        capture.pause()
      end,
      'Pause or resume',
    },
    {
      'C',
      function()
        require('java-tools.tools.jpa.capture.store').clear(view.store)
        views.changed(view, true)
      end,
      'Clear',
    },
    {
      'S',
      function()
        capture.stop('Capture stopped')
      end,
      'Stop capturing',
    },
    { 'q', '<cmd>close<cr>', 'Close' },
  }

  for _, k in ipairs(keys) do
    vim.keymap.set('n', k[1], k[2], { buffer = view.buf, nowait = true, desc = k[3] })
  end

  vim.keymap.set('n', '?', function()
    util.notify(table.concat(
      vim.tbl_map(function(k)
        return ('%-5s %s'):format(k[1], k[3])
      end, keys),
      '\n'
    ))
  end, { buffer = view.buf, nowait = true, desc = 'Keys' })
end

return M
