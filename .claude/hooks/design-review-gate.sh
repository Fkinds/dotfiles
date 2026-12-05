#!/usr/bin/env bash
# PreToolUse (Bash) hook。PR を作るコマンド(gh pr create / gh stack submit)の前に、
# そのブランチで design-review を走らせたかを確かめ、走らせていなければ止める。
#
#   design-review-gate.sh                  hook として呼ぶ(標準入力に hook の JSON)
#   design-review-gate.sh mark reviewed    今のブランチで design-review を走らせたと記録する
#   design-review-gate.sh mark skipped     ユーザーが点検を見送ると言ったことを記録する
#
# 記録はリポジトリとブランチごとに 1 つ。差分が文書と設定だけのときは止めない。
# git の外、ブランチの無い HEAD、比べる既定ブランチが無いときは、判定できないので止めない。

set -u
state_root="${HOME}/.claude/design-review-state"

# 記録のパス。リポジトリのルートのハッシュと、ブランチ名(/ は % に置き換える)で作る。
record_path() {
  local top branch
  top=$(git -C "$1" rev-parse --show-toplevel 2>/dev/null) || return 1
  branch=$(git -C "$1" symbolic-ref --quiet --short HEAD 2>/dev/null) || return 1
  printf '%s/%s/%s' "$state_root" "$(printf '%s' "$top" | shasum | cut -c1-16)" "${branch//\//%}"
}

if [ "${1:-}" = mark ]; then
  case "${2:-}" in
  reviewed | skipped) ;;
  *)
    echo "usage: $0 mark reviewed|skipped" >&2
    exit 64
    ;;
  esac
  path=$(record_path "$PWD") || {
    echo "git のブランチの中で実行してください" >&2
    exit 1
  }
  mkdir -p "${path%/*}" && printf '%s %s\n' "$2" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" >"$path"
  echo "記録しました: $2"
  exit 0
fi

input=$(cat)
command=$(jq -r '.tool_input.command // empty' <<<"$input" 2>/dev/null) || exit 0
cwd=$(jq -r '.cwd // empty' <<<"$input" 2>/dev/null)
[ -n "$cwd" ] || cwd=$PWD

# 行頭か、; & | ( の直後に置かれたものだけを見る。コミットメッセージの中の言及では止めない。
grep -Eq '(^|[;&|(])[[:space:]]*gh[[:space:]]+(pr[[:space:]]+create|stack[[:space:]]+submit)([[:space:]]|$)' \
  <<<"$command" || exit 0

path=$(record_path "$cwd") || exit 0
[ -e "$path" ] && exit 0

base=""
for ref in origin/HEAD origin/main origin/master; do
  if git -C "$cwd" rev-parse --verify --quiet "$ref" >/dev/null; then
    base=$ref
    break
  fi
done
[ -n "$base" ] || exit 0

# 文書と設定(lock ファイルを含む)以外の変更が無ければ止めない。
code=$(git -C "$cwd" diff --name-only "$base...HEAD" 2>/dev/null |
  grep -Ev '\.(md|json|ya?ml|toml|lock|txt)$|(^|/)\.git(ignore|attributes)$')
[ -n "$code" ] || exit 0

branch=$(git -C "$cwd" symbolic-ref --quiet --short HEAD)
cat >&2 <<EOF
このブランチ($branch)では、まだ design-review を走らせていません。PR を作る前に、design-review スキルで設計を点検してください。点検が終わると design-review がこのブランチを記録するので、次からは止まりません。
ユーザーが点検を見送ると言った場合に限り、
  bash ~/.claude/hooks/design-review-gate.sh mark skipped
で見送りを記録してから、もう一度実行してください。自分の判断で見送らないでください。
EOF
exit 2
