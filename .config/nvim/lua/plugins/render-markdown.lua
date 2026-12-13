-- Render markdown in the buffer: headings, code blocks, tables, checkboxes,
-- callouts and links are drawn with extmarks over the text, so motions, search
-- and markdown-oxide work as in any buffer. The cursor line shows raw text.
return {
	"MeanderingProgrammer/render-markdown.nvim",
	ft = { "markdown" },
	dependencies = {
		"nvim-treesitter/nvim-treesitter",
		"nvim-tree/nvim-web-devicons",
		"folke/which-key.nvim",
	},
	config = function()
		require("render-markdown").setup({
			-- Rendered in normal, command and terminal mode; raw while inserting.
			render_modes = { "n", "c", "t" },
		})

		local wk = require("which-key")
		wk.add({
			{ "<leader>mm", "<cmd>RenderMarkdown toggle<CR>", desc = "[M]arkdown Toggle Rendering", mode = "n", icon = "󰽉" },
			{ "<leader>mp", "<cmd>RenderMarkdown preview<CR>", desc = "[M]arkdown [P]review in Split", mode = "n", icon = "󰍹" },
		})
	end,
}
