-- Ctrl+h/j/k/l move between Neovim windows and Rex panes as one grid.
--
-- Rex sends these keys to a pane whose foreground program is Neovim
-- (.config/rex/init.lua), so Neovim decides: it moves to the next window in
-- that direction, and at the edge of its own layout it asks Rex to focus the
-- neighbouring pane instead. Loaded only inside Rex ($REX_BLOCK set), where it
-- takes the place of vim-kitty-navigator.

local directions = { h = "left", j = "down", k = "up", l = "right" }

local function is_float(win)
	return vim.api.nvim_win_get_config(win).relative ~= ""
end

-- The split window under a floating one, or nil. Sidebars such as the snacks
-- explorer are floats drawn over a placeholder split, and directions are only
-- meaningful from the split: `wincmd h` from a float jumps to the previous
-- window rather than looking left.
local function split_under(win)
	local row, col = unpack(vim.api.nvim_win_get_position(win))
	for _, w in ipairs(vim.api.nvim_tabpage_list_wins(0)) do
		if not is_float(w) then
			local r, c = unpack(vim.api.nvim_win_get_position(w))
			if row >= r and row < r + vim.api.nvim_win_get_height(w)
				and col >= c and col < c + vim.api.nvim_win_get_width(w) then
				return w
			end
		end
	end
end

local function navigate(key)
	local cur = vim.api.nvim_get_current_win()
	local from = is_float(cur) and split_under(cur) or cur
	local target = vim.api.nvim_win_call(from, function()
		return vim.fn.win_getid(vim.fn.winnr(key))
	end)
	if target ~= from then
		vim.api.nvim_set_current_win(target)
		return
	end
	-- At the edge. `rex focus` acts on the session holding $REX_BLOCK. --wrap
	-- matches Rex's own pane.focus binding, which wraps at the edge of the layout.
	vim.system({ "rex", "focus", directions[key], "--wrap" }, { detach = true })
end

for key, direction in pairs(directions) do
	vim.keymap.set("n", "<C-" .. key .. ">", function()
		navigate(key)
	end, { desc = "Move to the " .. direction .. " window or Rex pane" })
end
