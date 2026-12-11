---
name: creating-stacked-prs
description: スタック PR をこの環境のルールで作るための上乗せ指針。前の PR に依存する PR を続けて出すとき(「次の PR を作って」「PR を複数出す」)、gh stack submit で PR を作るとき、スタックの PR を ready for review にするとき、スタックの PR にタイトルや本文を入れるときに使う。gh-stack のコマンド自体は公式の gh-stack スキル、PR の分け方の計画は micro-pr を使う。
allowed-tools:
  - Bash(gh *)
  - Bash(jq *)
---

# スタック PR の運用ルール

コマンドの使い方は公式スキル `gh-stack` にある(`gh skill install github/gh-stack`)。
init / add / submit / rebase / sync / merge の詳細、非対話フラグ、レイヤ設計は
そちらに従う。ここはその上に乗せる、この環境固有のルールだけ。

前の PR に依存する PR を 2 本以上出すときは、`gh pr create` ではなく gh stack で出す。
`gh pr create` で積むと、下の PR がマージされたあとの base の付け替えとリベースを手で追う
ことになる。互いに依存しない PR は、それぞれ trunk から切って `gh pr create` で出す。積むと、
無関係な下の PR のマージを待つことになる。単発の PR には関係しない。

どう分けるか(PR の単位、行数、積む順序)は [micro-pr](../micro-pr/SKILL.md)。
ここは分け終えたあとの出し方だけを扱う。

---

## 1. draft のまま作る

`gh stack submit` に `--draft` フラグはない(v0.1.0)。代わりに次のようにする。

```bash
gh stack submit --auto        # 新規 PR は draft で作られる
```

- **`--open` を渡さない。** これは "Mark new and existing PRs as ready for review" で、
  既存の PR まで ready にしてレビュー依頼が飛ぶ。
- 対話エディタでは新規 PR が既定で ready になる。`--auto` とは逆なので、
  エディタを開かない(= 常に `--auto`)。

---

## 2. タイトルと本文を日本語にする

`--auto` はタイトルを自動生成する(英語になりうる)。submit 後に直す。

```bash
gh stack view --json | jq -r '.branches[].pr.number'    # PR 番号を取る

gh pr edit <n> --title "feat: 認証基盤を追加" --body "$(cat <<'EOF'
## :rocket: 概要
このレイヤで何をしたか

## :sparkles: 変更点
- 変更点1

## :white_check_mark: テスト
- [ ] ユニットテスト実行
EOF
)"
```

- スタック全体の説明は一番下の PR に置き、上のレイヤは自分の差分だけを書く。
- レイヤ間の依存(「#12 の上に積んでいる」)は本文に書かなくてよい。
  GitHub のスタック表示が示す。

---

## 3. assignee を付ける

`--assignee` フラグもない。submit 後にまとめて付ける。

```bash
for n in $(gh stack view --json | jq -r '.branches[].pr.number'); do
  gh pr edit "$n" --add-assignee @me
done
```

---

## 4. ready にするのは下から順

```bash
gh pr ready <bottom-pr>     # 一番下から
gh pr ready <next-pr>
```

base が draft のままだと、その上の PR はマージできない。上だけ ready に
しても進まない。

- マージは `gh stack merge --yes`(`gh pr merge` はスタックで動かない — 公式スキル参照)。
- プロジェクト固有の条件(ADR とコードの同期など)があれば、
  ready にする前に全レイヤで満たす。プロジェクト側のスキルに従う。

---

## チェックリスト

- [ ] `gh stack submit --auto` で作り、`--open` を渡していない
- [ ] 全 PR が draft になっている
- [ ] タイトルと本文が日本語(自動生成のまま放置していない)
- [ ] スタック全体の説明が一番下の PR にあり、上は差分だけ
- [ ] 全 PR に assignee @me が付いている
- [ ] ready にするのは下から順
- [ ] プロジェクト固有のマージ条件を全レイヤで満たした
