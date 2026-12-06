-- Live check against a running Rex server:
--   rex do test/live.lua block=<block id>
-- Prints what the picker would list for that pane.
package.path = "lua/?.lua;lua/?/init.lua;" .. package.path
local links = require("smart_links")
local ctx = { session_id = rex.session_id, block_id = rex.args.block or rex.block_id }
for _, item in ipairs(links._items(ctx)) do
  local a = item.action
  local target = a.url or a.path and (a.path .. (a.lnum and (":" .. a.lnum) or "")) or (a.argv and table.concat(a.argv, " ")) or ""
  print(string.format("%-10s %-42s %-18s %s", item.kind, item.title, item.detail, target))
end
