-- Claude Code を左右に 1 つずつ開く。
--   右 <leader>ac: claudecode.nvim。Neovim につながり、選択範囲の送信(<leader>as)と diff を受け持つ。
--   左 <leader>aC: Neovim とつながない素の claude。claudecode.nvim は端末を 1 つしか持てないので、
--                  snacks の terminal で別に開く。後からつなぎたいときは、左で /ide を打つ。
-- 幅は、片方だけならエディタと半分ずつ、両方なら Claude 2 つで半分ずつ。
-- キーで 2 つ目を開いたときは、間のウィンドウ(エディタ・neo-tree)を閉じて Claude だけを並べ、
-- 片方が閉じたら(キーで隠しても /exit でも)、閉じた側にエディタを 1 枚戻す。
-- <leader>as などキー以外で右が開いたときは閉じない。エディタは winminwidth の幅(5 桁)の細い列で残る。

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

-- 右端の枠(util/window_frame.lua)の場所取りウィンドウ。エディタとしては数えない。
local EDGE_FT = "window_frame_edge"

-- 左右の Claude のバッファと、どちら側か。/exit では claudecode.nvim が先に端末を手放すので、
-- 閉じたウィンドウが Claude だったかを、claudecode.nvim に聞かずに自分で覚えておく。
-- バッファ番号は使い回されないので、消えたバッファの分が残っても取り違えない。
---@type table<integer, "left"|"right">
local sides = {}

-- 間のウィンドウを閉じる直前に、真ん中で最後に見ていたファイル。戻すときに出す。
---@type integer?
local editor_buf = nil

-- tab の、Claude でも右端の枠でもない分割ウィンドウ(エディタ・neo-tree など)。
---@param tab integer
---@return integer[]
local function middle_wins(tab)
  local l, r = left_win(), right_win()
  return vim.tbl_filter(function(win)
    return win ~= l
      and win ~= r
      and vim.api.nvim_win_get_config(win).relative == ""
      and vim.bo[vim.api.nvim_win_get_buf(win)].filetype ~= EDGE_FT
  end, vim.api.nvim_tabpage_list_wins(tab))
end

-- 今のタブの Claude の幅を揃える。両方あるときは半分ずつ。間にエディタが残っていれば、
-- 区切り線 2 本と、エディタが縮める最小幅(winminwidth)を除いて分ける。最小幅を引かないと、
-- 足りない分が左だけから削られる。
local function balance()
  local l, r = left_win(), right_win()
  local columns = vim.o.columns
  if l and r then
    local rest = #middle_wins(0) == 0 and vim.api.nvim_win_get_width(l) + vim.api.nvim_win_get_width(r)
      or columns - 2 - vim.o.winminwidth
    local width = math.floor(rest / 2)
    vim.api.nvim_win_set_width(l, width)
    vim.api.nvim_win_set_width(r, rest - width)
  elseif l or r then
    vim.api.nvim_win_set_width(l or r, math.floor(columns / 2))
  end
end

-- キーで開閉したあとに呼ぶ。今のタブに Claude が 2 つ並んだら、間のウィンドウを閉じる。
-- 戻すファイルは、キーを押したウィンドウ(from)を優先し、無ければ間にある最初のファイル。
-- ダッシュボードのようにファイルでないものしか無ければ、戻すときは空のバッファにする。
---@param from integer キーを押したときのウィンドウ
local function after_toggle(from)
  local l, r = left_win(), right_win()
  for side, win in pairs({ left = l, right = r }) do
    sides[vim.api.nvim_win_get_buf(win)] = side
  end
  local tab = vim.api.nvim_get_current_tabpage()
  if l and r and vim.api.nvim_win_get_tabpage(l) == tab and vim.api.nvim_win_get_tabpage(r) == tab then
    local middle = middle_wins(tab)
    -- diff のタブ(diff_opts.open_in_new_tab)では、diff を閉じると答える前に消えるので残す。
    local reviewing = vim.iter(middle):any(function(win)
      return vim.wo[win].diff
    end)
    if #middle > 0 and not reviewing then
      editor_buf = nil
      for _, win in ipairs(vim.list_extend({ from }, middle)) do
        local buf = vim.tbl_contains(middle, win) and vim.api.nvim_win_get_buf(win)
        if buf and vim.bo[buf].buftype == "" then
          editor_buf = buf
          break
        end
      end
      for _, win in ipairs(middle) do
        pcall(vim.api.nvim_win_close, win, false)
      end
      -- 閉じた直後は、右端の枠が winminwidth まで広がっている。枠が 1 桁に戻るのは次の周回で、
      -- 戻った分は右の Claude に付くので、そのあとでもう一度分ける。
      vim.schedule(balance)
    end
  end
  balance()
end

-- Claude のウィンドウが閉じたあと、tab にエディタが 1 枚も無ければ、閉じた側に 1 枚戻す。
-- 残った Claude を分割して置くので、右端の枠より内側に入る。Claude がもう 1 つも無いとき
-- (枠だけが残ったとき)は、タブの左端に置く。
---@param side "left"|"right" 閉じた Claude の側
---@param tab integer
local function restore_editor(side, tab)
  if tab ~= vim.api.nvim_get_current_tabpage() or #middle_wins(tab) > 0 then
    return
  end
  local l, r = left_win(), right_win()
  if l and r then
    return -- 閉じたあとに開き直されている
  end
  -- :bd したバッファは消えずに一覧から外れるだけなので、一覧に無ければ残っていないとみなす。
  local buf = editor_buf
  if not (buf and vim.api.nvim_buf_is_valid(buf) and vim.bo[buf].buflisted) then
    buf = vim.api.nvim_create_buf(true, false)
  end
  local anchor = l or r
  vim.api.nvim_open_win(buf, false, { split = anchor and side or "left", win = anchor or -1 })
  balance()
end

local function toggle_right()
  local from = vim.api.nvim_get_current_win()
  vim.cmd("ClaudeCode")
  vim.schedule(function()
    after_toggle(from)
  end)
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
  local from = vim.api.nvim_get_current_win()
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
  vim.schedule(function()
    after_toggle(from)
  end)
end

return {
  {
    "coder/claudecode.nvim",
    init = function()
      local group = vim.api.nvim_create_augroup("claude_pair_balance", { clear = true })
      vim.api.nvim_create_autocmd("VimResized", { group = group, callback = balance })
      -- Claude のウィンドウが閉じたら、エディタを戻すか見る。閉じる途中に来るので、次の周回で数える。
      ---@param buf integer
      ---@param win integer?
      local function on_closing(buf, win)
        local side = sides[buf]
        if not (side and win) then
          return
        end
        local tab = vim.api.nvim_win_get_tabpage(win)
        vim.schedule(function()
          if vim.api.nvim_tabpage_is_valid(tab) then
            restore_editor(side, tab)
          end
        end)
      end
      vim.api.nvim_create_autocmd("WinClosed", {
        group = group,
        callback = function(args)
          on_closing(args.buf, tonumber(args.match))
        end,
      })
      -- 左を /exit で終えると、snacks は TermClose の中でウィンドウを閉じる。その autocmd は
      -- nested でないので WinClosed が来ない。終了の時点で拾っておく。
      vim.api.nvim_create_autocmd("TermClose", {
        group = group,
        callback = function(args)
          on_closing(args.buf, vim.fn.win_findbuf(args.buf)[1])
        end,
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
        -- Claude を 2 つ並べるとエディタが無くなるので、diff は新しいタブに全幅で開く。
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
