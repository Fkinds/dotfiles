---
name: http-error-response
description: HTTP API がエラーを返すときの形式を決める指針(Problem Details / RFC 9457、ステータスコードは RFC 9110)。API のエラーレスポンスの形を決めるとき、エラー JSON に何を入れるか迷うとき、ステータスコードの選択で迷うとき、既存の独自エラー形式を見直すとき、エラーの文言をクライアントに出すときに使う。却下をエラーとして返すかどうかは operation-result-design を使う。
---

# HTTP エラーレスポンスの設計 (Problem Details)

エラーの形式は自分で発明せず、RFC 9457 に従う。クライアント側のライブラリもフレームワークも
それを前提にしている。

そもそもエラーとして返すべきかは [operation-result-design](../operation-result-design/SKILL.md)、
アプリ内部の例外の型とメッセージは [exception-design](../exception-design/SKILL.md)、
バージョニングと廃止の伝え方は [api-lifecycle](../api-lifecycle/SKILL.md)。HTTP 以外も含めた
標準の索引と、規格の現行版の確かめ方は [standards-compliance](../standards-compliance/SKILL.md)。

## 1. Problem Details を既定にする

RFC 9457(2023)は RFC 7807(2016)の後継で、拡張メンバーが公式に認められた。

```http
HTTP/1.1 422 Unprocessable Content
Content-Type: application/problem+json

{
  "type": "https://example.com/probs/insufficient-balance",
  "title": "残高が不足しています",
  "status": 422,
  "detail": "送金額 12000 円に対し、残高は 8000 円です。",
  "instance": "/transfers/01H8X...",
  "code": "INSUFFICIENT_BALANCE",
  "balance": 8000
}
```

- `Content-Type` は `application/problem+json` にする。`application/json` のままだと、
  クライアントは正常なレスポンスと区別できない。
- `type` は問題の種類を表し、クライアントはこれで分岐する。`title` はその種類ごとに固定し、
  この 1 回に固有の事情は `detail` に書く。`title` に個別の事情を書くと、`type` 単位で
  扱えなくなる。
- 該当する `type` がない汎用のエラーは `"type": "about:blank"`(既定値)にし、`title` を
  HTTP のステータス名(`"Not Found"` など)にする。

## 2. `type` の URI は解決できなくてよい

`type` は識別子で、取得先ではない。人が読める説明を置けるなら置く。

- 自社ドメインの URI(`https://example.com/probs/...`)か、HTTP で引けないことを示す URN
  (`urn:problem-type:insufficient-balance`)にする。
- 一度公開した `type` の意味は変えない。クライアントの分岐が壊れる。意味が変わるなら新しい
  `type` を作る。

## 3. 拡張メンバーで業務の情報を足す

業務の情報は `detail` の文章に埋め込まず、トップレベルの拡張メンバーで返す。

```json
{
  "type": "https://example.com/probs/validation-error",
  "title": "入力に誤りがあります",
  "status": 422,
  "errors": [
    { "field": "email", "code": "INVALID_FORMAT", "message": "形式が正しくありません" },
    { "field": "age",   "code": "OUT_OF_RANGE",   "message": "0 以上で入力してください" }
  ]
}
```

- フィールド単位のエラーは、最初の 1 件で打ち切らず全件を配列で返す。フォームは全項目を
  一度に直したい。
- `code` は列挙値にし、文言(`message` / `title` / `detail`)と分ける。クライアントは
  `type` か `code` で分岐し、文言は表示にだけ使う。文言で分岐すると、文言の修正や翻訳で壊れる。
- 内部の例外クラス名・スタックトレース・SQL は入れない。内部向けの情報は、相関 ID
  (`instance` かログ ID)でログと紐付ける。

## 4. ステータスコードは RFC 9110 を正典にする

RFC 9110(2022, Internet Standard)が HTTP のセマンティクスを統合した。RFC 2616 や 7231 を
根拠にしない。

| 状況 | コード | 補足 |
| --- | --- | --- |
| 構文が壊れている(JSON として読めない) | 400 | |
| 構文は正しいが、内容が業務ルールに反する | 422 | 400 と区別する |
| 未認証 / トークン切れ | 401 | `WWW-Authenticate` を付ける |
| 認証済みだが権限がない | 403 | 存在を隠すなら 404 |
| 対象がない | 404 | |
| そのメソッドを許していない | 405 | `Allow` を付ける |
| 前提条件・同時更新の衝突 | 409 | 楽観ロックの競合 |
| 流量超過 | 429 | RFC 6585。[api-reliability](../api-reliability/SKILL.md) |
| こちらの不具合 | 500 | 原因をクライアントに晒さない |
| 依存先が落ちている / 一時的 | 503 | `Retry-After` を付ける |

- 400 は「パースできない」、422 は「読めたが受け付けられない」。クライアントの直し方が
  違うので、すべてを 400 にまとめない。
- **審査の却下のように、処理した結果として記録する否定的な結果は 2xx とボディで返す。**
  4xx は「リクエストを直せ」という意味で、直しても結果が変わらないものには使わない。
  残高不足の送金のように、処理する前に断るものは 422(第 1 節の例)。区別の基準は
  [operation-result-design](../operation-result-design/SKILL.md) 第 1 節。逆に、すべてを
  200 で返してボディに `"error": true` を入れると、HTTP のリトライ・キャッシュ・監視が効かない。
- リトライしてよいかをステータスで伝える。5xx と 429 はリトライ可、4xx の大半は不可。
  429 と 503 には `Retry-After` を付ける。

## 5. 日時は RFC 3339 の UTC で返す

```json
{ "created_at": "2026-08-07T12:34:56Z" }
```

- **仕様には「ISO 8601」ではなく「RFC 3339」と書く。** RFC 3339 は ISO 8601 の曖昧さ
  (週番号、区切りのない表記、`24:00`)を除いたプロファイルで、「ISO 8601 で」と書くと
  解釈が割れる。
- UTC(`Z`)で返し、表示側でローカル時刻に直す。オフセット付き(`+09:00`)は、その時刻に
  意味のある地域がある場合だけ使う。
- 日付だけの値(`2026-08-07`)と時刻付きの値を、同じフィールドに混ぜない。
- ドメイン側での時刻の持ち方は [ddd-modeling-primitives](../ddd-modeling-primitives/SKILL.md)。

## 6. フレームワーク側の現実

Django / DRF は標準で Problem Details に対応していない。例外からレスポンスへの変換を、DRF なら
`EXCEPTION_HANDLER`、Django なら middleware の 1 か所に集約し、view ごとに整形しない
([ddd-application-layer](../ddd-application-layer/SKILL.md))。JS / TS 系も標準では非対応なので、
同じく 1 か所で組み立てる。

既存の独自形式がある API に後から入れるときは、新しいエンドポイントから Problem Details に
し、既存は据え置く。形式の変更は破壊的変更になる([api-lifecycle](../api-lifecycle/SKILL.md))。

## チェックリスト

- [ ] エラーを RFC 9457 の形で、`application/problem+json` として返している
- [ ] `type` が自社ドメインの URI か URN で、公開後に意味を変えていない
- [ ] `title` は種類ごとに固定、`detail` は個別の事情
- [ ] 業務情報を拡張メンバーで返し、機械可読な `code` と表示用の文言を分けている
- [ ] バリデーションエラーを全件、配列で返している
- [ ] 内部の例外クラス名・スタックトレース・SQL を返していない
- [ ] ステータスを RFC 9110 に基づいて選び、400 と 422 を区別している
- [ ] 業務上の否定的結果を 4xx にしていない
- [ ] 429 / 503 に `Retry-After` を付けている
- [ ] 日時が RFC 3339 の UTC
- [ ] 例外からレスポンスへの変換が 1 か所に集約されている
