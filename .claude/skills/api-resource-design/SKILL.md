---
name: api-resource-design
description: HTTP API(REST)のエンドポイントを設計する指針(URL、メソッドの使い分け、取り消しのような CRUD でない操作、部分更新、レスポンスの命名・null・ID・日時、関連するリソースの返し方)。エンドポイントを足すとき、URL やメソッドに迷うとき、PUT と PATCH のどちらにするか決めるとき、JSON の命名や null の扱い・ID の形を決めるとき、1 つの画面のために API を何度も呼んでいるときに使う。一覧は api-list-design、エラーは http-error-response、バージョンは api-lifecycle を使う。
---

# エンドポイントの設計 (API Resource Design)

1 つのエンドポイントの URL、メソッド、リクエストとレスポンスの形を決める。呼び出し側を API と
同時にデプロイするかどうかを問わず、すべての API に当てる。

標準(RFC 9110 / 3986 / 7396 / 8259 / 9562 / 3339)が定義しているものはそれに従う。URL の
名前の付け方、フィールドの命名、ID の種類には標準が無いので、無いと書いたうえで決めている
([standards-compliance](../standards-compliance/SKILL.md) 第 5 節)。

関連: 一覧の返し方は [api-list-design](../api-list-design/SKILL.md)、エラーの形式とステータスは
[http-error-response](../http-error-response/SKILL.md)、受理の成否と業務結果、時間のかかる処理は
[operation-result-design](../operation-result-design/SKILL.md)、再送と流量は
[api-reliability](../api-reliability/SKILL.md)、バージョンと廃止は
[api-lifecycle](../api-lifecycle/SKILL.md)、編集の競合(ETag / `If-Match`)は
[edit-conflict-control](../edit-conflict-control/SKILL.md)。

## 1. URL はリソースを名詞で表す

```http
GET  /orders            # コレクション
GET  /orders/{id}       # 個
GET  /orders/{id}/lines # 親に強く属する子
```

- コレクションは複数形の名詞にする。動詞を URL に入れるのは、CRUD でない操作(第 3 節)だけ。
- 階層は、子が親なしに存在しないときだけ 1 段に限って使う。それ以外は ID で直接引く。
- RFC 3986 が決めているのは URI の構文だけで、名前の付け方の標準は無い。パスの綴り
  (ケバブケースなど)は、プロジェクトの既存に揃える。

## 2. メソッドは RFC 9110 の意味で使う

| メソッド | 使いどころ |
| --- | --- |
| GET | 取得 |
| POST | 作成、CRUD でない操作(第 3 節) |
| PUT | 全体の置き換えだけ |
| PATCH | 業務の規則を持たない属性の部分更新(第 4 節、RFC 5789) |
| DELETE | 削除 |

- GET で状態を変えない。安全なメソッドは、クローラやプリフェッチが勝手に呼ぶ(RFC 9110 9.2.1 節)。
- 作成は `POST /orders` で、`201 Created` と、作ったリソースの `Location` を返す。
- PUT は全体を送らせる。一部だけ送られた PUT では、欠けた属性を消すか残すかが曖昧になる。
- POST は冪等でないので、二重実行が困る操作は冪等キーで再送に耐えさせる
  ([api-reliability](../api-reliability/SKILL.md) 第 2 節)。

## 3. CRUD でない操作は `POST /{コレクション}/{id}/{動詞}`

```http
POST /orders/{id}/cancel
```

```python
class OrderViewSet(viewsets.GenericViewSet):
    @action(detail=True, methods=["post"])
    def cancel(self, request: Request, pk: str) -> Response: ...
```

```ts
app.post("/orders/:id/cancel", cancelOrderHandler)
```

- 操作の名前を、ドメインの振る舞い(`order.cancel()`)と usecase(`CancelOrder`)に 1 対 1 で
  対応させる([ddd-application-layer](../ddd-application-layer/SKILL.md) 第 2 節)。
- **状態を変える操作を、PATCH で `status` を書き換える形にしない。** ドメインの振る舞いと遷移の
  規則を素通りする([ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md)
  第 4 節、[ddd-state-transition](../ddd-state-transition/SKILL.md))。
- 成功したら、操作のあとのリソースを `200` で返す。時間がかかる操作は `202`
  ([operation-result-design](../operation-result-design/SKILL.md) 第 6 節)。
- 標準は無い。デファクトには `POST /orders/{id}:cancel`(Google AIP-136)や、取り消しそのものを
  リソースにする `POST /orders/{id}/cancellations` もある。DRF の `@action` と Hono のどちらでも
  素直に書け、振る舞いと 1 対 1 になるこの形を既定にする。

## 4. 部分更新は JSON Merge Patch

```http
PATCH /orders/{id}
Content-Type: application/merge-patch+json

{ "note": "置き配", "giftMessage": null }
```

- PATCH の本文は JSON Merge Patch(RFC 7396)にする。省略したメンバーは変えず、`null` を
  送ったメンバーは消す(RFC 7396 第 2 節)。配列は要素ごとではなく丸ごと置き換わる。
- **PATCH で直せるのは、業務の規則を持たない属性(名前、メモ、表示順)だけ。** 状態や、
  ほかの属性との整合が要る属性は、第 3 節の操作にする。
- JSON Patch(RFC 6902)は使わない。操作の列を送る形式で、ほとんどの画面には重い。
- 2 人が同時に直すおそれがあるなら、`If-Match` で競合を検出する
  ([edit-conflict-control](../edit-conflict-control/SKILL.md))。

## 5. レスポンスの形

### 命名

- フィールドの命名は、プロジェクトごとに 1 つに決めて混ぜない。新しいプロジェクトの既定は
  lowerCamelCase(Google AIP-140)。RFC 8259 は名前の付け方を決めておらず、標準は無い。
- 既存の命名を書き換えるのは、呼び出し側を別にデプロイする API では破壊的変更になる
  ([api-lifecycle](../api-lifecycle/SKILL.md) 第 1 節)。

### 値が無いとき

- レスポンスのフィールドは常に出し、値が無ければ `null` にする。形が値によって変わらないので、
  OpenAPI のスキーマと TypeScript の型をそのまま書ける。
- 0 件のコレクションは値なので `[]` で返し、`null` にしない。
- PATCH のリクエストでは、省略は「変えない」、`null` は「消す」(第 4 節)。

### ID

- ID は文字列で返す。JSON の数値が実装をまたいで正確に一致するのは ±(2^53 − 1) までなので、
  桁の大きい整数は壊れる(RFC 8259 第 6 節)。
- 新しく作る ID は UUIDv7(RFC 9562)。DB の連番を外に出さない。件数や作成の順が読まれ、
  番号の推測で他人のリソースに当たる。
- 既存の ID が標準でない形(ULID など)でも、黙って書き換えない。食い違いとして報告し、判断を
  仰ぐ([standards-compliance](../standards-compliance/SKILL.md) 第 2 節)。

### 日時

```json
{ "createdAt": "2026-08-07T12:34:56Z" }
```

- **仕様には「ISO 8601」ではなく「RFC 3339」と書く。** RFC 3339 は ISO 8601 の曖昧さ
  (週番号、区切りのない表記、`24:00`)を除いたプロファイルで、「ISO 8601 で」と書くと
  解釈が割れる。
- 記録の時刻は UTC(`Z`)で返し、表示側でローカル時刻に直す。`Z` は「UTC の時刻は確かで、
  ローカルのオフセットは不明」を表す(RFC 9557)。オフセット付き(`+09:00`)は、その時刻に
  意味のある地域がある場合だけ使う。
- 日付だけの値(`2026-08-07`)と時刻付きの値を、同じフィールドに混ぜない。
- ドメイン側での時刻の持ち方は [ddd-modeling-primitives](../ddd-modeling-primitives/SKILL.md)。

## 6. 関連するリソースと呼び出しの回数

1 つの画面を出すために、呼び出し側に API を何度も呼ばせない。ネットワーク越しの呼び出しは、
1 回ごとの往復が中身の処理より高くつく(PoEAA の Remote Facade)。

- 親に強く属する子(注文の明細)は、親のレスポンスに常に入れる。第 1 節で親の下に置く子と同じ線。
- 別の集約(注文の顧客)は ID で返す。
- 別の集約もまとめて取る必要があるときは、呼び出し側のデプロイで束ね方を選ぶ
  ([api-lifecycle](../api-lifecycle/SKILL.md) の「当てる範囲」)。

| 呼び出し側 | 束ね方 |
| --- | --- |
| API と同時にデプロイする(同じリポジトリの画面) | 画面用のエンドポイントを作ってよい。画面が変わったら、呼び出し側と一緒に直せる |
| API と別にデプロイする | `include` で、展開したリソースを `included` に並べる。本体の形は変えない |
| 記録が無い | 先に、どちらなのかを記録に書く(api-lifecycle の「当てる範囲」) |

```http
GET /orders/{id}?include=customer
```

```json
{
  "id": "01938f4e-7c1a-7d2b-9f00-3a5e8c1b2d40",
  "customerId": "01938f2a-0b6e-7c55-8a10-6f2d9e4c7b11",
  "lines": [{ "productId": "01938f30-2c4d-7e8f-9a01-b2c3d4e5f607", "quantity": 2 }],
  "included": {
    "customers": [{ "id": "01938f2a-0b6e-7c55-8a10-6f2d9e4c7b11", "name": "山田商店" }]
  }
}
```

- `include` を受け付けるエンドポイントは、`included` を常に出す。要求が無ければ `{}`(第 5 節)。
  一覧でも同じ形にし、同じリソースは 1 回だけ並べる。
- `include` に指定できる名前は、許可したものだけにする。許可していない名前は `400`
  ([api-list-design](../api-list-design/SKILL.md) 第 2 節と同じ扱い)。展開は 1 段まで。
- 別にデプロイする呼び出し側に、画面用のエンドポイントを出さない。特定の画面の都合が契約として
  固まり、画面を直すたびに破壊的変更になる。
- 標準は無い。JSON:API の `include` を参考にした形。Stripe の `expand[]` は ID の文字列を
  オブジェクトに置き換えるので使わない。フィールドの型が値によって変わり、第 5 節の決まりと
  ぶつかる。

## チェックリスト

- [ ] URL がリソースを名詞で表し、動詞は CRUD でない操作だけにある
- [ ] GET で状態を変えていない。作成は 201 と `Location` を返す
- [ ] PUT は全体の置き換えだけに使っている
- [ ] 状態を変える操作が `POST /{コレクション}/{id}/{動詞}` で、ドメインの振る舞いと 1 対 1
- [ ] PATCH が JSON Merge Patch で、業務の規則を持たない属性だけを直す
- [ ] フィールドの命名がプロジェクトの中で 1 つに揃っている
- [ ] 値が無いフィールドを省略せず `null` で返し、0 件は `[]`
- [ ] ID が文字列で、新しい ID は UUIDv7。DB の連番を外に出していない
- [ ] 日時が RFC 3339 で、記録の時刻は UTC
- [ ] 親に強く属する子は親に含め、別の集約は ID で返す。束ねるなら、同時にデプロイする呼び出し側には画面用のエンドポイント、別にデプロイする呼び出し側には `include`
