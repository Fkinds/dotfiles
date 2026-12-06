---
name: adapter-design
description: 外界と接続するアダプタ(インバウンドの入口と、アウトバウンドの外部 API クライアント)の実装指針。外部 API クライアントを書くとき、GraphQL の API を呼ぶとき、cron や CLI から usecase を呼びたいとき、リトライやタイムアウトをどこに置くか迷うとき、テストや開発で本物の API を叩きたくないとき、認証と認可の置き場所を決めるとき、通知やメールを送る処理を組むときに使う。境界を引くかどうかは clean-architecture-boundaries、API 側の冪等キーやレートリミットは api-reliability を使う。
---

# アダプタの設計 (Adapters)

境界を引くと決めた後に、アダプタをどう実装するか。境界を引くかどうかは
[clean-architecture-boundaries](../clean-architecture-boundaries/SKILL.md)、リポジトリ
(永続化アダプタ)は [ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md)、
他コンテキストの ACL は [ddd-bounded-context](../ddd-bounded-context/SKILL.md)。

## 1. インバウンド — 入口の責務

HTTP view、管理コマンド、イベントハンドラ、cron / Celery のどの入口も、やることは 3 つ。

1. 外部の入力を Command DTO に変換する(DTO の形と変換は [dto-domain-mapping](../dto-domain-mapping/SKILL.md))
2. usecase を呼ぶ
3. 結果を外部の形式に変換する

それ以外の判断が出てきたら usecase へ移す。入口が増えても usecase は変えない。変えたく
なったら、usecase が特定の入口に依存している。

| 入口 | 固有の関心 |
| --- | --- |
| HTTP view | 認証、ステータスコード、シリアライズ |
| 管理コマンド (`BaseCommand`) | 引数パース、標準出力、終了コード |
| イベントハンドラ | 冪等性、失敗時の再送 |
| 定期実行 (cron / Celery) | 実行間隔、多重起動の防止 |

**入口をまたいで共通化するのは、usecase の組み立て(composition root の `build_xxx`)だけ。**
共通の基底クラスは作らない。各入口の固有の関心はまったく別物で、まとめると基底クラスが
条件分岐だらけになる。組み立ては [ddd-application-layer](../ddd-application-layer/SKILL.md)。

## 2. 認証と認可の位置

| | 何を決めるか | どこ | 理由 |
| --- | --- | --- | --- |
| 認証 | 誰か | インバウンドアダプタ | HTTP ヘッダやセッションの解釈は外界の関心 |
| 認可: 操作の可否 | この役割はこの操作をしてよいか | usecase の入口 | アプリケーションの都合。入口が変わっても同じ |
| 認可: 業務ルール | この人はこのデータに対して何ができるか | ドメイン | 業務ルールそのもの |

```python
# インバウンド: 認証を解決し、id にして渡す
command = CancelOrderCommand(order_id=order_id, actor_id=str(request.user.id))

# usecase: 操作の可否
if not self._permissions.can(command.actor_id, "order.cancel"):
    raise PermissionDenied(...)

# ドメイン: 業務ルールとしての可否
def cancel(self, *, actor: ActorId) -> "Order":
    if self.customer_id != actor and not self.is_operator(actor):
        raise NotOrderOwner(...)
```

- usecase には `request.user` ではなく id を渡す。Django のオブジェクトを内側へ持ち込まない。
- **「自分のデータだけ」のような業務ルールは、ドメインが守る。** view の
  `permission_classes` だけに任せると、CLI や cron から迂回できる。
- `PermissionDenied` はアプリケーション層の例外にする。認可の失敗は業務ルール違反ではない
  ([exception-design](../exception-design/SKILL.md))。

## 3. アウトバウンド — 外部 API クライアント

抽象は使う側(usecases か domain)が必要な操作だけで定義し、実装はインフラ層に置く。

```python
# usecases/ports.py
class CreditChecker(Protocol):
    def check(self, *, customer_id: CustomerId) -> CreditRating: ...


# infrastructure/adapters/credit_bureau.py
class CreditBureauAdapter(CreditChecker):
    def __init__(self, *, base_url: str, api_key: str, timeout: float) -> None:
        ...                                    # 設定は注入される

    def check(self, *, customer_id: CustomerId) -> CreditRating:
        try:
            res = self._session.get(..., timeout=self._timeout)
            res.raise_for_status()
        except requests.Timeout as e:
            raise CreditCheckUnavailable(...) from e      # 意味のある例外に翻訳する
        return self._to_rating(res.json())                # 自分の型へ翻訳する

    def _to_rating(self, payload: dict) -> CreditRating:
        match payload["grade"]:
            case "A" | "B": return CreditRating.GOOD
            case "C":       return CreditRating.FAIR
            case _:         raise ValueError(f"未知の格付け: {payload['grade']!r}")
```

アダプタが持つもの: 接続の詳細(URL、認証ヘッダ、形式)、外部形式から自分の型への翻訳、
外部の例外から意味のある例外への翻訳(`raise ... from e`)、リトライとタイムアウト(第 4 節)。
翻訳先の例外型はポートと同じ位置に置く([exception-design](../exception-design/SKILL.md) 第 3 節)。

アダプタが持たないもの: 業務判断(「格付け C なら断る」は usecase かドメイン)、
トランザクション(境界は usecase)、設定の読み込み(`settings` を読まず引数で受け取る)。

**未知の値は既定値に落とさず、例外にする**(上の `case _`)。既定値に落とすと、相手の
仕様変更に気付けない。

**GraphQL の API を呼ぶなら、[graphql.md](graphql.md) を読む。** connection のページング、
HTTP 200 で返る `errors`、`@deprecated`、クエリのコストは、REST と扱いが違う。

1 つのポートに、本物を叩く Real、副作用なしで検証できる Fake、何もしない Noop の 3 つの
実装を用意する。どれを使うかは設定で決め、選択と import は composition root に閉じる。
アプリの import グラフに本番アダプタが残ると、テストでも SDK の初期化や認証情報の要求が走る。
切り替えの実装は [ddd-application-layer](../ddd-application-layer/SKILL.md) 第 5 節。

## 4. リトライとタイムアウト

| 関心 | どこ | 理由 |
| --- | --- | --- |
| タイムアウト | アダプタ | `requests` の既定は無期限。相手が止まるとワーカーが枯渇するので、必ず明示する |
| リトライ(短期・同一プロセス内) | アダプタ | 一時的失敗の吸収は技術的関心。usecase は知らない |
| サーキットブレーカ | アダプタ | 相手の障害を内側に伝播させない |
| 長期のリトライ(数分〜数日) | プロセスマネージャ | 業務の関心([ddd-long-running-process](../ddd-long-running-process/SKILL.md)) |
| 冪等キーの値 | 呼び出し側 | どの操作の再送かは業務が知っている |

- リトライするのは一時的失敗(タイムアウト、5xx、429)だけ。4xx は再試行しても同じ
  ([operation-result-design](../operation-result-design/SKILL.md))。429(RFC 6585)には
  `Retry-After`(RFC 9110)に従う([standards-compliance](../standards-compliance/SKILL.md))。
- **副作用のある呼び出しをリトライするなら、冪等キーを付ける。** 付けないと二重実行に
  なる。API を提供する側の実装は [api-reliability](../api-reliability/SKILL.md)。
- リトライの上限を超えたら、`None` を返さず意味のある例外を投げる。

## 5. 通知・メール・ファイル

送信も外部依存なので、usecase から `send_mail(...)` を直接呼ばず、ポートを通す。

```python
class OrderNotifier(Protocol):
    def notify_cancelled(self, *, order_id: OrderId, to: Email) -> None: ...
```

- 抽象は業務の言葉で名付ける(`send_email` ではなく `notify_cancelled`)。手段がメールから
  SMS に変わっても、内側は変わらない。
- 送信はトランザクションの確定後に、イベントハンドラから行う
  ([ddd-domain-events](../ddd-domain-events/SKILL.md))。本文の組み立てはアダプタ側。
- **送信の失敗で業務処理を失敗させない。** 通知が飛ばなくても、注文の取り消しは成立している。

## 6. アダプタのテスト

| 対象 | やり方 |
| --- | --- |
| 翻訳ロジック(`_to_rating`)とエラー変換 | 純粋な単体テスト。未知の値で例外になるケースを含める |
| HTTP のやり取り | 記録したレスポンスを `responses` / `respx` などで再生する |
| リトライ・タイムアウト | スタブでエラーを返し、回数と挙動を検証する |
| 相手が仕様どおりか | 契約テストを別に用意し、通常の CI から外す(手動か日次) |
| usecase 側 | Protocol を実装したフェイクを注入する([ddd-testing-strategy](../ddd-testing-strategy/SKILL.md)) |

アダプタのバグはほぼ翻訳とエラー変換に出る。未知の値のテストは、相手の仕様変更を検出する
唯一の手段になる。

## チェックリスト

- [ ] 入口の責務が「DTO へ変換 → usecase → 外部形式へ変換」だけで、共通化は composition root だけ
- [ ] 認証はアダプタ、操作の可否は usecase、業務ルールとしての可否はドメイン。内側へは id を渡す
- [ ] アウトバウンドの抽象を使う側が定義し、アダプタが外部形式と外部の例外を翻訳している
- [ ] 未知の値で例外になる
- [ ] タイムアウトを明示し、リトライとサーキットブレーカがアダプタ内に閉じている
- [ ] 副作用のある再送に冪等キーがある。長期のリトライはプロセスマネージャ側にある
- [ ] 通知の抽象が業務の言葉で、送信の失敗が業務の失敗になっていない
- [ ] アダプタが `settings` を読まず、設定を引数で受け取る
- [ ] 翻訳とエラー変換の単体テストがあり、CI で実物の外部 API を叩いていない
