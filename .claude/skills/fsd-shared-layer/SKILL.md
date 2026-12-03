---
name: fsd-shared-layer
description: Feature-Sliced Design (FSD) の shared レイヤーの設計指針。shared にコードを置こうとしているとき、共通化した部品の置き場所に迷うとき、shared が肥大化してきたとき、UI キットや API クライアントを設計するとき、import が重くビルドが遅いときに使う。
---

# FSD: shared レイヤー

業務を何も知らないコードだけが入る。レイヤーの選び方と依存ルールは
[fsd-layers](../fsd-layers/SKILL.md)。すぐ上の
[fsd-entities-layer](../fsd-entities-layer/SKILL.md) との線引きが最も問われる。
`shared` には全レイヤーが依存するので、ここの変更はアプリ全体に効く。

## 1. 入れてよいかの判断

判定は 1 つ。このファイルを別のプロジェクトにそのままコピーして、意味が通るか。通らないなら
shared ではない。

| 判定 | 例 |
| --- | --- |
| shared に入る | `Button`, `formatDate`, `httpClient`, `useDebounce`, `ROUTES` |
| 入らない(entities へ) | `ProjectCard`, `projectSchema`, `fetchProjects`, `PROJECT_STATUS` |

境界にあるものの見分け方:

- 業務の名詞が型名・変数名・ファイル名に出てきたら shared ではない。全レイヤーがドメインの
  一部に依存することになる。
- 特定の API エンドポイントを知っていたら shared ではない。エンドポイントを知らない HTTP
  クライアントは shared。
- **今は 1 か所でしか使っていないが汎用に見えるものは、使う場所に置いたままにする。** 2 か所目が
  現れてから下ろす。先に下ろすと、汎用に見えて汎用でない API が固定される。

## 2. 構成と公開

- スライスを持たず、セグメント(`ui/` / `api/` / `lib/` / `config/`)を直下に置く。
  `shared/user/` のようなドメイン名のディレクトリを作りたくなったら、entities に置くべき
  ものが混ざっている。
- `shared/index.ts` を作らず、セグメント単位(`@/shared/ui`、`@/shared/api`)で公開する。
  1 枚のバレルにすると、1 つ import しただけで shared 全体が読み込まれ、ビルドの分割も
  効かなくなる。セグメント配下が大きくなったら、さらに 1 段下(`@/shared/ui/button`)で
  公開する。

## 3. `shared/ui` — UI キット

業務の語彙を持たない表示部品だけを置く。`Badge` は shared、`ProjectStatusBadge` は entities。

- サーバーと通信しない(`shared/api` を import しない)。
- グローバル状態を読まず、props と自分の内部状態だけで動く。
- 業務のルールを持たない(「金額が 0 なら赤」は entities の仕事)。

**MUI などの UI ライブラリを全部ラップしない。** 中身のないラッパーは追うファイルを増やし、
ライブラリのドキュメントも使えなくする。ラップしないものは、各レイヤーからライブラリを直接
import してよい。

| ラップする | しない |
| --- | --- |
| プロジェクトの既定値を毎回書いている(`variant` / `size` / `margin` の固定) | ライブラリのコンポーネントをそのまま使えば済むもの |
| 差し替えの可能性が現実にある | 「いつか差し替えるかも」だけのもの |
| ライブラリに無い組み合わせを作った(`ConfirmDialog` など) | 名前を変えただけの薄い再 export |

外部ライブラリはサブパスから import する(`import Button from "@mui/material/Button"`)。
`@mui/material` の入口を経由すると 2,000 を超えるモジュールを読み込み、開発時のビルドと
初回読み込みが数秒単位で遅くなる。

- Next.js の `optimizePackageImports` に相当する機構は Vite に無いので、ビルド設定では
  消せない。import の書き方で避ける。
- 自作スライスのバレルは維持する。数個から数十の re-export で、ライブラリの数千とは桁が
  違い、Public API の利点が上回る。
- ラップした `shared/ui` の内部でも、ライブラリはサブパスから import する。

## 4. `shared/api` — 通信基盤

置くのは、エンドポイントを知らない土台(`client.ts` に baseURL・共通ヘッダ・認証トークンの
付与、`error.ts` にエラーの正規化)。個々のリクエストは entities / features の `api/` に置く。

- 通信エラーと HTTP エラーを自分の型に正規化するのは、ここの 1 か所だけ。各所で `res.ok` を
  判定し直すと、エラー処理の形が場所ごとにずれる。RFC 9457(Problem Details)を使っている
  なら、その解釈もここに閉じる([standards-compliance](../standards-compliance/SKILL.md))。
- 認証トークンの付与とリフレッシュもここに置き、呼び出し側に漏らさない。
- 型生成物(OpenAPI / RPC クライアントの型)の取り込み先もここ。生成物は編集しない。次の
  生成で消える。
- `QueryClient` はここで生成しない。生成も Provider も `app`([fsd-app-layer](../fsd-app-layer/SKILL.md))。
  401 でキャッシュを消すように、API クライアントからキャッシュを触る必要があるなら、
  クライアントはコールバックを受け取り、`app` がそれを渡す。

## 5. `shared/lib` — ユーティリティ

- `lib/` の直下にファイルを平置きせず、用途ごとにディレクトリを切る(`date/`、`validation/`、
  `hooks/`)。
- `utils.ts` / `helpers.ts` / `misc.ts` は作らない。何が入るかを決めない名前は、あらゆるものを
  集める。
- 1 か所でしか使わない関数は、使う側のスライスの `lib/` に置く。
- 外部ライブラリで済むものを自作しない。

## 6. `shared/config` — 定数と環境変数

- 環境変数(`import.meta.env` / `process.env`)を読むのはここだけにする。他のレイヤーに
  散らばると、必要な設定を一覧できず、未設定に実行時まで気付かない。
- 起動時に検証し、足りなければ例外で落とす。
- ルート定義、ページサイズ、日付フォーマットのような業務に依らない定数もここ。ステータスの
  表示名のような業務語彙は entities へ。

## チェックリスト

- [ ] 別のプロジェクトにコピーして意味が通る。業務の名詞が出ていない
- [ ] スライスを作らずセグメント直下に置き、`shared/index.ts` を作らずセグメント単位で公開している
- [ ] `shared/ui` が通信もグローバル状態の参照もしていない
- [ ] UI ライブラリのラッパーに、既定値・組み合わせ・差し替えの実際の理由がある
- [ ] 外部ライブラリをサブパスから import している
- [ ] エンドポイントを知る関数が `shared/api` に入っておらず、エラーの正規化が 1 か所に閉じている
- [ ] `lib/` が用途別に分かれ、`utils` / `helpers` になっていない
- [ ] 環境変数の読み取りと検証が `shared/config` だけで行われている
- [ ] 2 か所目の利用者が現れてから下ろしている
