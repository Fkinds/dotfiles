-- Claude Code を左右に 1 つずつ開く。
--   右 <leader>ac: claudecode.nvim。Neovim につながり、選択範囲の送信(<leader>as)と diff を受け持つ。
--   左 <leader>aC: Neovim とつながない素の claude。claudecode.nvim は端末を 1 つしか持てないので、
--                  snacks の terminal で別に開く。後からつなぎたいときは、左で /ide を打つ。
-- 幅は、片方だけならエディタと半分ずつ、両方なら Claude 2 つで半分ずつ
-- (エディタは winminwidth の幅の細い列になる。LazyVim の既定は 5 桁)。

-- 起動時の cwd を ~/Work 固定ではなく「今いるバッファのプロジェクトルート」にする。
-- マーカーは toggleterm の register_cli (terminal.lua) と揃えている。
local ROOT_MARKERS = { "docker-compose.yml", "compose.yml", "pyproject.toml", ".git" }

---@param start string
---@return string
local function project_root(start)
  return vim.fs.root(start, ROOT_MARKERS) or start
end

-- 左の Claude。Snacks.terminal.toggle は cmd と cwd で端末を見分けるため、別プロジェクトの
-- バッファで押すと隠れずに 2 つ目が開いてしまう。右と同じく cwd を起動時に固定したいので、自分で持つ。
---@type snacks.win?
local left = nil

---@return integer?
local function left_win()
  return left and left:win_valid() and left.win or nil
end

-- claudecode.nvim が読み込まれていなければ、右の Claude は開いていない。
---@return integer?
local function right_win()
  local terminal = package.loaded["claudecode.terminal"]
  local buf = terminal and terminal.get_active_terminal_bufnr()
  local win = buf and vim.fn.bufwinid(buf) or -1
  return win ~= -1 and win or nil
end

-- 今のタブの Claude の幅を揃える。両方あるときは、区切り線 2 本と、エディタが縮める最小幅
-- (winminwidth)を除いて半分ずつ。最小幅を引かないと、足りない分が左だけから削られる。
local function balance()
  local l, r = left_win(), right_win()
  local columns = vim.o.columns
  if l and r then
    local rest = columns - 2 - vim.o.winminwidth
    local width = math.floor(rest / 2)
    vim.api.nvim_win_set_width(l, width)
    vim.api.nvim_win_set_width(r, rest - width)
  elseif l or r then
    vim.api.nvim_win_set_width(l or r, math.floor(columns / 2))
  end
end

local function toggle_right()
  vim.cmd("ClaudeCode")
  vim.schedule(balance)
end

-- 左の claude が動いているか。jobwait の 0 タイムアウトは、実行中なら -1 を返す。
---@return boolean
local function left_running()
  if not (left and left:buf_valid()) then
    return false
  end
  local job = vim.b[left.buf].terminal_job_id
  return job ~= nil and vim.fn.jobwait({ job }, 0)[1] == -1
end

-- キーで閉じても隠すだけで、セッションは残す。/exit で終えたら端末も閉じ(auto_close)、
-- 次に押したときは新しいセッションで起動する。snacks は終了コードが 0 以外だと端末を残すので、
-- 異常終了した端末は、ここで閉じて作り直す。
local function toggle_left()
  if left_running() then
    left:toggle()
  else
    if left and left:buf_valid() then
      left:close()
    end
    local file = vim.api.nvim_buf_get_name(0)
    local start = (vim.bo.buftype == "" and file ~= "") and vim.fs.dirname(file) or vim.fn.getcwd()
    left = Snacks.terminal.open("claude", {
      cwd = project_root(start),
      win = { position = "left", width = 0.5 },
    })
  end
  vim.schedule(balance)
end

return {
  {
    "coder/claudecode.nvim",
    init = function()
      vim.api.nvim_create_autocmd("VimResized", {
        group = vim.api.nvim_create_augroup("claude_pair_balance", { clear = true }),
        callback = balance,
      })
    end,
    opts = {
      terminal = {
        split_side = "right", -- Claude は右カラムに出す
        split_width_percentage = 0.5, -- エディタと同じ幅（既定は 0.30）
        -- ctx.file_dir = 起動時に開いていたファイルのディレクトリ / ctx.cwd = nvim の getcwd。
        -- 注意: cwd は ClaudeCode 起動(spawn)時に一度だけ確定する。別プロジェクトで
        -- 開き直したいときは :ClaudeCodeStop してから再度 <leader>ac で起動する。
        cwd_provider = function(ctx)
          return project_root((ctx and (ctx.file_dir or ctx.cwd)) or vim.fn.getcwd())
        end,
      },
      diff_opts = {
        -- Claude を 2 つ並べるとエディタが 1 桁しか残らないので、diff は新しいタブに全幅で開く。
        -- diff を受け入れるキーは置いておらず Claude の入力欄で答えるので、そのタブにも Claude を出す。
        open_in_new_tab = true,
        hide_terminal_in_new_tab = false,
      },
    },
    cmd = {
      "ClaudeCode",
      "ClaudeCodeSend",
      "ClaudeCodeFocus",
      "ClaudeCodeStart",
      "ClaudeCodeStop",
    },
    keys = {
      { "<leader>ac", toggle_right, desc = "Claude Code (右)" },
      { "<leader>as", "<cmd>ClaudeCodeSend<cr>", mode = "v", desc = "Send to Claude Code" },
    },
  },
  -- 左は claudecode.nvim を使わないので、押しただけで claudecode.nvim を読み込まないよう snacks に置く。
  {
    "folke/snacks.nvim",
    keys = {
      { "<leader>aC", toggle_left, desc = "Claude Code (左)" },
    },
  },
}
