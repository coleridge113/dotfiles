-- Migrated from tmux (~/.tmux.conf). Prefix is `.

local leader = "`"

-- Bind a key that follows the leader, like tmux's prefix table.
local function bind(key, action, args)
  rex.bind(leader .. ">" .. key, action, args)
end

rex.mode("repeat", { exclusive = true })
bind("ctrl+r", "client.mode.enter", { name = "repeat" })
rex.bind("repeat/enter", "client.mode.exit")
rex.bind("repeat/escape", "client.mode.exit")

-- Press the leader twice to send it to the terminal.
bind(leader, "pane.send_key", { key = leader })

bind("h", "pane.focus", { direction = "left" })
bind("j", "pane.focus", { direction = "down" })
bind("k", "pane.focus", { direction = "up" })
bind("l", "pane.focus", { direction = "right" })
bind("n", "client.tab.next")
bind("p", "client.tab.previous")

-- Leader, then 1-9 jumps to that tab (tabs count from 1).
for i = 1, 9 do
  bind(tostring(i), "client.tab.goto", { index = i })
end

bind("v", "pane.split", { direction = "right" })
bind("-", "pane.split", { direction = "down" })

bind("shift+,", "pane.move", { direction = "up" })
bind("shift+.", "pane.move", { direction = "down" })

bind("shift+h", "pane.resize", { amount = 5, direction = "left" })
rex.bind("repeat/shift+h", "pane.resize", { amount = 5, direction = "left" })
bind("shift+j", "pane.resize", { amount = 5, direction = "down" })
rex.bind("repeat/shift+j", "pane.resize", { amount = 5, direction = "down" })
bind("shift+k", "pane.resize", { amount = 5, direction = "up" })
rex.bind("repeat/shift+k", "pane.resize", { amount = 5, direction = "up" })
bind("shift+l", "pane.resize", { amount = 5, direction = "right" })
rex.bind("repeat/shift+l", "pane.resize", { amount = 5, direction = "right" })

bind("c", "client.tab.new")
bind("shift+7", "client.tab.close")
bind("s", "session.switch")

bind("r", "client.config.reload")

bind(",", "client.tab.rename")

bind("[", "pane.copy_mode.enter")

bind("shift+4", "session.rename")

bind("shift+;", "client.palette.toggle")

-- Leader-f: open a floating pane if this tab has none; otherwise toggle the
-- existing one (minimize it if shown, restore and focus it if minimized).
rex.action{
  name = "toggle_floating",
  title = "Toggle Floating Pane",
  run = function(ctx)
    local view = rex.session.view{}
    if not view then
      rex.client.queue("pane.new_floating")
      return
    end

    -- The tab holding the focused block, else the active tab.
    local win
    for _, w in ipairs(view.windows or {}) do
      for _, layer in ipairs(w.layers or {}) do
        for _, b in ipairs(layer.blocks or {}) do
          if b.block_id == ctx.block_id then win = w end
        end
      end
      if not win and w.window_id == view.active_window_id then win = w end
    end

    -- Front-most floating layer (layers run back to front).
    local float
    for _, layer in ipairs(win and win.layers or {}) do
      if layer.kind ~= "tiled" then float = layer end
    end

    if not float then
      rex.client.queue("pane.new_floating")
    elseif float.state == "minimized" then
      rex.session.set_layer_state{ layer_id = float.layer_id, state = "normal", focus = true }
    else
      rex.session.set_layer_state{ layer_id = float.layer_id, state = "minimized" }
    end
  end,
}
bind("f", "toggle_floating")
bind("m", "pane.minimize_floating")
bind("shift+m", "pane.minimize_all_floating")
