# dotfiles

Neovim ([LazyVim](https://github.com/LazyVim/LazyVim)) と Claude Code の個人設定。
`~/.config/nvim` と `~/.claude` 配下から、このリポジトリへ symlink を張って使う。

```text
init.lua / lua/ / lazy-lock.json / lazyvim.json   Neovim
.claude/settings.json                            Claude Code 本体の設定
.claude/skills/                                  スキル
.claude/agents/                                  サブエージェント定義
.claude/hooks/                                   hook スクリプト
.claude/bin/                                     エージェント一覧ダッシュボード
.claude/statusline.sh                            ステータスライン
```

## セットアップ

```bash
git clone <this-repo> ~/Work/dotfiles
cd ~/Work/dotfiles

# .claude/settings.json 用の filter（先に設定する。詳細は下の注記）
git config filter.strip-automode.clean "jq 'del(.autoMode)'"
git config filter.strip-automode.smudge cat
git config filter.strip-automode.required true

# Neovim
ln -sfn ~/Work/dotfiles ~/.config/nvim

# Claude Code
ln -sfn ~/Work/dotfiles/.claude/settings.json ~/.claude/settings.json
ln -sfn ~/Work/dotfiles/.claude/statusline.sh ~/.claude/statusline.sh
ln -sfn ~/Work/dotfiles/.claude/skills        ~/.claude/skills
ln -sfn ~/Work/dotfiles/.claude/agents        ~/.claude/agents
ln -sfn ~/Work/dotfiles/.claude/hooks         ~/.claude/hooks
ln -sfn ~/Work/dotfiles/.claude/bin           ~/.claude/bin
ln -sfn ~/Work/dotfiles/.claude/CLAUDE.user.md ~/.claude/CLAUDE.md

# MCP サーバー(~/.claude.json に入るので symlink では揃わない。要 gh auth login と uv)
# プロファイル名は dev のもの。本番を渡さない
AWS_MCP_PROFILE=<dev のプロファイル> ~/.claude/bin/setup-mcp.sh
```

グリフ(`  🐍 ◉`)を出すのに Nerd Font が要る。ターミナルは Ghostty 前提。

`~/.claude/settings.json` はこのリポジトリへの symlink なので、Claude Code の
auto mode が集めた環境情報(`autoMode`)がそのまま public なここに書き込まれる。
内部システム名や本番 env のパスを載せられないため、`.gitattributes` の filter で
**コミット時にだけ `autoMode` を落とす**。手元のファイルには残るので auto mode は
そのまま動く。`jq` が要る。

filter の実体は git config なのでリポジトリには持ち込めず、**設定を忘れても git は
何も言わずに素通しする**(`required = true` は filter が定義済みで失敗したときに
効くもので、未定義には効かない)。clone したら真っ先に設定し、効いていることを
確かめる。

```bash
git config --get filter.strip-automode.clean   # jq 'del(.autoMode)' が出れば設定済み

# 実際に落ちるかの確認。false が出れば効いている
git add .claude/settings.json && git show :.claude/settings.json | jq 'has("autoMode")'
```

`gh skill` で入れた外部スキルは追跡していないので、新しいマシンでは入れ直す
(導入済みの一覧は [CLAUDE.md](CLAUDE.md#外部スキル-gh-skill))。

## Neovim

LazyVim のスターターに、Claude Code と Python(uv)まわりを足したもの。

| キー | 動作 |
| --- | --- |
| `<leader>ac` / `<leader>as` | Claude Code を右に開閉 / 選択範囲を右の Claude へ送る |
| `<leader>aC` | もう 1 つの Claude Code を左に開閉(Neovim とはつながない) |
| `<leader>ad` | エージェント一覧をサイドバーで開閉 |
| `<leader>tt` `<leader>tf` `<leader>tv` | ターミナル(横 / フロート / 縦) |
| `<leader>cu` / `<leader>cU` | ruff format + check (+ ty) をプロジェクト / 現在のファイルへ |
| `<leader>cx` | 現在のファイルを `uv run python` で実行 |
| `<leader>g*` | fugitive による git 操作。`<leader>gc` はコミットメッセージを Claude が書く |
| `<leader>mm` `<leader>mp` `<leader>mt` | markdown を Ghostty 上で描画 |

`<leader>ac` と `<leader>aC` で Claude を 2 つとも開くと、間のエディタと neo-tree は閉じて
Claude だけが並ぶ。片方を閉じると(キーでも `/exit` でも)、閉じた側に直前のファイルが戻る。
2 つ並べている間にファイルを開くと、picker ではいた側の Claude が隠れてそこに出て、
Claude に開かせると右端に出る。

`:Docker` / `:Aws` / `:Cdk` は、その CLI をターミナルで走らせるコマンド。

## Claude Code

- **スキル** — DDD / クリーンアーキテクチャ / FSD / Web API / テストの設計指針を、
  自動起動する単位に切ったもの。書き方は `skill-authoring`、点検は `skill-review`。
- **サブエージェント** — 変更前の影響範囲、差分のテストの抜け、握り潰された例外、古いコメント、
  TypeScript の型の弱点、Django マイグレーションの本番での危険、既存コードのドメインモデル候補を
  調べて報告する。変更の設計は、物差しごとに分けた 7 つの点検役(共通の設計、DDD のドメイン
  オブジェクト、DDD の集約、提供する HTTP API、フロントエンド、テストの書き方、何が何を担保して
  いるか)が見て、`design-review` スキルが束ねる。リファクタリング前の特性テストを書くものもある。開発フローのどの段で使うかは
  下の表。書き方は `agent-authoring`、点検は `agent-review`。
- **エージェント一覧** — 起動中のセッションを一覧する常駐ダッシュボード。
  承認待ちのセッションが上に来る。

  ```bash
  ~/.claude/bin/agent-dashboard.sh          # 常駐
  ~/.claude/bin/agent-dashboard.sh --once   # 1 回だけ描画
  ```

- **ステータスライン** — `dir  branch  python` を Powerline 風に出す。
  Neovim の `:terminal` の中では、`$NVIM` 経由で nvim の cwd に追従する。
- **hook** — `SKILL.md` を編集しようとすると `skill-guard.sh` が上のスキルを案内し、
  `agent-state.sh` がセッションの状態をダッシュボード用に書き出す。`design-review-gate.sh` は、
  そのブランチで `design-review` を走らせるまで `gh pr create` と `gh stack submit` を止める。

### 開発フローとの対応

設計と実装は往復が要るので主会話で進め、スキルを参照する。サブエージェントは、読む量が多く
結果だけを受け取ればよい調査・点検を受け持つ。

| 段 | サブエージェント | スキル・コマンド |
| --- | --- | --- |
| 着手前の把握 | `impact-analyzer` `domain-model-extractor` `characterization-test-writer` | — |
| 設計・実装 | — | `grilling`、設計の各スキル(DDD / クリーンアーキテクチャ / FSD / Web API) |
| テスト | `pr-test-analyzer` | `test-design-techniques` `ddd-testing-strategy` `test-harness` `guarantee-map` |
| PR 前の自己レビュー | `design-review` が束ねる: `design-reviewer` `ddd-domain-object-reviewer` `ddd-aggregate-reviewer` `api-reviewer` `frontend-reviewer` `test-reviewer` `guarantee-reviewer`<br>単独で使う: `comment-analyzer` `silent-failure-hunter` `ts-type-design-analyzer` `django-migration-reviewer` | `design-review`(PR の前に hook が求める) `/code-review` `/simplify` |
| PR・CI | — | `micro-pr` `creating-stacked-prs` `/ship` `/steward` |
| 保守 | `security-auditor` | `security-audit` |

各パーツの詳しい作りは [CLAUDE.md](CLAUDE.md) にある。
