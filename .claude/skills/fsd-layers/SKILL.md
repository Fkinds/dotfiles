---
name: fsd-layers
description: Feature-Sliced Design (FSD) のレイヤー構成そのもの(レイヤー・スライス・セグメント・Public API)を扱う。新しいコードをどのレイヤーに置くか迷ったとき、レイヤーをまたぐ import を書くとき、循環 import や逆流を直すとき、そもそも FSD を採用すべきか決めるとき、FSD を導入・レビューするときに使う。各レイヤーの中身は fsd-app-layer などレイヤー別のスキルを使う。
---

# FSD: レイヤーとスライス (Layers)

FSD の用語と標準の依存ルールの説明は省く。ここにあるのは、このリポジトリでの置き場所の
決め方と、標準より厳しくしている点。レイヤー単体の中身は
[fsd-app-layer](../fsd-app-layer/SKILL.md) /
[fsd-pages-layer](../fsd-pages-layer/SKILL.md) /
[fsd-widgets-layer](../fsd-widgets-layer/SKILL.md) /
[fsd-features-layer](../fsd-features-layer/SKILL.md) /
[fsd-entities-layer](../fsd-entities-layer/SKILL.md) /
[fsd-shared-layer](../fsd-shared-layer/SKILL.md)。
モジュール間の依存を測る一般論は [component-design](../component-design/SKILL.md)。

## 1. 置き場所を決める

レイヤーは `app` / `pages` / `widgets` / `features` / `entities` / `shared` の 6 枚。
`processes/` は廃止されたレイヤーなので作らない。

**1 か所でしか使わないコードは、使う場所(そのページ、そのスライス)に置く。** 2 か所目の
利用者が現れてから下ろす。FSD 2.1 の pages first と同じ方針で、先に下ろすと、汎用に見えて
汎用でない API がレイヤーに固定される。

下ろすときの行き先は、下位のレイヤーから順に判定し、最初に当たったレイヤーにする。

1. 業務の語彙が 1 つも出てこない → `shared`
2. 業務の名詞そのもの(Project, User, Schedule)を表す → `entities`
3. ユーザーが起こす操作(作成する、絞り込む、ログインする)を動詞で言える → `features`
4. 複数の feature / entity を束ねた、どのページにも置ける塊 → `widgets`
5. URL と 1 対 1 で対応する画面 → `pages`
6. アプリ全体の起動・設定 → `app`

判定できないときは、そのコードが何を知っているかを見る。API のエンドポイントを
知っていれば shared ではない。ボタンの文言を知っていれば entities ではない。

行き先の 2 つのレイヤーで迷ったら、使う側に近い上位にする。さらに下ろすのは、下位でないと
使えない利用者が現れてからでよい。

## 2. 依存の向きと、違反の直し方

`app → pages → widgets → features → entities → shared` の下向きだけを許す。レイヤーを
飛ばす import(`pages` → `shared`)は正しい。逆流させると下位レイヤーが単独で使えなくなり、
同一レイヤーのスライス間 import(cross-import)を許すとスライスを独立して削除・移動
できなくなる。

違反の直し方は次の 3 つのどれか。

| 状況 | 直し方 |
| --- | --- |
| 共通の部品を使い回したい | 共通部分を下位レイヤーへ下ろす |
| 2 つを組み合わせたい | 上位レイヤーで合成する(props で渡す) |
| 片方が本質的に片方を含む | 同じスライスに統合する(境界の引き直し) |

`@x`(特定のスライスにだけ公開する cross-import)を使ってよいのは entities 同士だけ。
features 同士で使いたくなったら、上位で合成すべきものを下位で繋ごうとしている。
使い方は [fsd-entities-layer](../fsd-entities-layer/SKILL.md)。

## 3. スライスとセグメント

- スライス名はドメインの語彙にする。`utils` / `helpers` / `common` / `misc` のような名前は
  何が入るかを決めないので、あらゆるものが集まる。
- `shared` と `app` はスライスを持たず、セグメントを直下に置く。
- **セグメントは `ui` / `model` / `api` / `lib` / `config` の 5 つに限る。** FSD は独自の
  セグメントを認めているが、このリポジトリでは増やさない。増やすと置き場所の判断が
  人によってぶれる。`lib/` はそのスライス専用のユーティリティだけ。
- セグメントは実際に要るものだけ作る。`ui/` と `model/` で足りることが多い。

## 4. Public API は `index.ts`

スライスの外からは `index.ts` だけを通す。内部セグメントを直接 import されると、内部構造が
外部契約になり、改名できなくなる。

- `index.ts` に `export *` と書かず、公開するものを選んで export する。全部出すと、内部の
  改名がそのまま破壊的変更になる。
- スライスの内部では相対パスで直接 import する。自分の `index.ts` を経由すると循環 import に
  なる。
- `shared` は 1 枚の `index.ts` にまとめず、セグメント単位(`@/shared/ui`、`@/shared/api`)で
  公開する。1 枚のバレルだと、1 つ import しただけで shared 全体が読み込まれる。

## 5. FSD の外に置くもの

- ルーティングライブラリが要求するディレクトリ(TanStack Router の `routes/`、Next.js の
  `app/`)は FSD のレイヤーではない。中身は `pages` のスライスを呼ぶだけにし、ロジックを
  書かない。
- 自動生成ファイル(`routeTree.gen.ts`、OpenAPI やスキーマからの生成物)は手で編集しない。
  次の生成で消える。取り込む先は `shared/api`。
- テストと Storybook は、対象と同じスライスに置く。別のツリーに切り出さない。

## 6. 採用するか、どこから入れるか

**FSD を入れない判断を先にする。** FSD はスライス間の移動と Public API の維持にコストが
かかる。画面が数枚の社内ツール、個人開発、短期のプロトタイプ、作り直しが前提の仕様では、
そのコストだけが残る。画面と機能が多く、複数人で長く改修するなら入れる。

入れるときも、6 レイヤーを最初から作らない。空のレイヤーディレクトリは置かない。

- 最初は `app` / `pages` / `shared` の 3 枚で始める。
- `features` と `entities` は、同じ操作や業務データを 2 つ目のページでも使うときに切り出す。
  1 つのページが太っただけなら、そのページの中でファイルを分ける。
- `widgets` は、同じ塊を 2 つ目のページでも使うときに作る。

既存コードを移すときの順序:

1. ドメイン非依存のものを `shared` に集める(影響が小さく、効果が出やすい)。
2. 業務の名詞ごとに `entities` を切る。
3. 画面から操作単位で `features` を抜く。
4. 依存の向きを機械的に検査する仕組みを入れる。人のレビューだけでは維持できない。
   設定例は [enforcement.md](enforcement.md)(steiger / dependency-cruiser / ESLint)。

## チェックリスト

- [ ] FSD を入れる規模か。入れるなら 3 枚から始めたか
- [ ] 1 か所でしか使わないものは使う場所に置いた。下ろすときは判定の順で最初に当たったレイヤーにした(迷ったら上位)
- [ ] import が下向きだけで、同一レイヤーのスライス間 import がない。`@x` は entities 同士だけ
- [ ] スライス名がドメインの語彙で、セグメントが 5 つの範囲に収まっている
- [ ] 外からの import が `index.ts` を通り、`export *` がない。`shared` はセグメント単位で公開
- [ ] ルーティング用ディレクトリと生成物を FSD のレイヤーに混ぜていない
- [ ] 依存の向きが機械的に検査されている
