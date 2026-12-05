# GraphQL の API を呼ぶアダプタ

外部の GraphQL API を呼ぶアウトバウンドのアダプタで、REST と違って気を付けることだけを置く。
ポートの切り方、外部の型と例外の翻訳、タイムアウトとリトライは本文(SKILL.md 第 3・4 節)の
とおりで、GraphQL でも変わらない。

GraphQL の言語と実行は GraphQL 仕様(現行は September 2026 版)が定める。HTTP での運び方
(GraphQL over HTTP)と connection のページング(Relay Cursor Connections)は標準になって
いない。前者は策定中で、後者はデファクト。

## 1. connection のページングは最後まで辿る

```python
class GraphQLOrderHistory(OrderHistory):
    _QUERY = gql("""
        query Orders($customerId: ID!, $after: String) {
          customer(id: $customerId) {
            orders(first: 100, after: $after) {
              pageInfo { hasNextPage endCursor }
              edges { node { id status total { amount currency } } }
            }
          }
        }
    """)
    _MAX_PAGES = 50

    def orders_of(self, *, customer_id: CustomerId) -> list[Order]:
        orders: list[Order] = []
        after: str | None = None
        for _ in range(self._MAX_PAGES):
            data = self._execute(self._QUERY, {"customerId": str(customer_id), "after": after})
            conn = data["customer"]["orders"]
            orders += [self._to_order(edge["node"]) for edge in conn["edges"]]
            if not conn["pageInfo"]["hasNextPage"]:
                return orders
            after = conn["pageInfo"]["endCursor"]
        raise OrderHistoryTooLarge(customer_id=customer_id, pages=self._MAX_PAGES)
```

- **`first: N` の 1 回で終わらせない。** N 件を超えた分が、エラーも出ずに黙って落ちる。
  `pageInfo.hasNextPage` が `false` になるまで `after: endCursor` で取り続ける。
- 件数の上限はサーバーが決める。上限を超えた `first` は、エラーになるか黙って切り詰められる。
  どちらでも `hasNextPage` は正しく返るので、それだけを見る。
- ページ数に上限を設け、超えたら例外にする。黙って打ち切ると、取りこぼしに戻る。
- 1 件だけ要るときも、件数が 1 件と決まっていないなら `hasNextPage` を見る。2 件目が
  あったら、それは前提の破れなので例外にする。

## 2. `errors` が 1 つでもあれば失敗にする

GraphQL は、一部のフィールドの解決に失敗しても、そのフィールドを `null` にして残りを返す。
失敗は `errors` に `path` 付きで並ぶ(仕様の「Handling Execution Errors」)。HTTP のステータス
では分からない。`application/json` で返すサーバーは、この場合も 200 を返す。

```python
    def _execute(self, query: DocumentNode, variables: dict) -> dict:
        try:
            return self._client.execute(query, variable_values=variables)
        except TransportQueryError as e:    # errors が 1 つでもあれば gql が投げる
            raise OrderHistoryQueryFailed(errors=e.errors) from e
```

- `errors` が 1 つでもあれば、呼び出し全体を失敗として、アダプタの例外に言い換える。
  `data` があっても使わない。欠けたフィールドは `null` で届き、本当に値が無いのか、取れ
  なかったのかを区別できないまま下流へ流れる。
- 部分的な結果を使ってよいのは、そのフィールドが欠けても業務が成り立つときだけ。そのときは
  アダプタのコードに、どのフィールドが欠けてよいかと、その理由をコメントで書く。
- ライブラリの既定を確かめる。Python の `gql` は `errors` があれば `TransportQueryError` を
  投げる(`get_execution_result=True` を渡すと投げない)。`fetch` で直に呼ぶなら、`errors` を
  自分で見る。
- `errors[].extensions` の中身(エラーコードなど)はサーバーごとに違う。一時的な失敗か
  恒久的な失敗かは、提供元のドキュメントで確かめて言い換える
  ([operation-result-design](../operation-result-design/SKILL.md) 第 5 節)。

## 3. クエリの書き方

- 値は変数で渡す。クエリの文字列に値を埋め込まない。エスケープ漏れでクエリが壊れ、
  サーバー側でクエリのキャッシュも効かない。
- 要るフィールドだけを取る。取ったフィールドはすべて、廃止されたときに壊れる場所になる。
- 列挙値と union の `__typename` は、知らない値で例外にする(SKILL.md 第 3 節の「未知の値」)。
  GraphQL のスキーマは、バージョンを切らずに値を足していく。

## 4. `@deprecated` に気付く

GraphQL はバージョンを付けず、フィールドに `@deprecated(reason: ...)` を付けてから消す。
呼び出し側が気付かないと、消された日に壊れる。

- 提供元のスキーマをリポジトリに置き、CI でクエリをそのスキーマに対して検証する。
- 検証に `NoDeprecatedCustomRule`(`graphql-core` / `graphql-js` にある)を足し、廃止予定の
  フィールドを使っていたら失敗させる。
- スキーマは定期的に取り直して差分を見る。取り直しは人が見て取り込む。CI で自動に
  取り込むと、廃止に気付く場所が無くなる。

## 5. クエリのコストとレート制限

GraphQL のレート制限は、リクエストの回数ではなく、クエリのコスト(取るノードの数や深さ)で
数えることが多い。数え方に標準は無く、提供元ごとに違う。

- 提供元のドキュメントで、コストの数え方と上限、残りの知らせ方(レスポンスの
  `extensions` か、ヘッダか)を確かめて、アダプタのコメントに書く。
- 制限に当たったら、一時的な失敗としてリトライする。待つ時間は、提供元の知らせ方
  (`Retry-After` やリセット時刻)に従う(SKILL.md 第 4 節)。
- ページを並列に取りにいかない。制限に当たりやすくなり、`endCursor` を順に辿る形とも
  合わない。

## チェックリスト

- [ ] connection を `hasNextPage` が `false` になるまで辿り、ページ数の上限を超えたら例外にする
- [ ] `errors` が 1 つでもあればアダプタの例外に言い換え、部分的な結果を使う箇所には理由のコメントがある
- [ ] 値を変数で渡し、要るフィールドだけを取っている
- [ ] 知らない列挙値と `__typename` で例外になる
- [ ] CI でクエリを提供元のスキーマと `NoDeprecatedCustomRule` で検証している
- [ ] コストの数え方と上限をコメントに書き、制限に当たったら待ってリトライする
