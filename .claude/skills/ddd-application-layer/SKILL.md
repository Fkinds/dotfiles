---
name: ddd-application-layer
description: アプリケーション層(ユースケース / application service)の設計指針。usecase を設計・レビューするとき、ビジネスロジックが usecase に溜まってきたとき、依存性注入と composition root で依存をどこで組み立てるか決めるとき、トランザクション境界を決めるとき、テストや開発で本番のアダプタを動かしたくないとき、view や serializer から何を呼ぶか決めるときに使う。境界を引くかどうかは clean-architecture-boundaries、一覧・検索の読み取りは ddd-read-model-cqrs を使う。
---

# DDD: アプリケーション層 (Application Layer / Use Cases)

ドメインを組み立てるだけの薄い層。ここにビジネスルールが溜まると、ドメイン層が貧血になる。

前提は Python 標準ライブラリの `dataclasses`。ドメイン層は stdlib だけに依存する。
アプリケーション層はドメイン層に依存してよいが、Django には依存しない(トランザクション制御
だけは例外。第 3 節)。

関連: ドメインオブジェクトの設計は [ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md)、
境界を引くべきかと Presenter / 出力ポートの判断は [clean-architecture-boundaries](../clean-architecture-boundaries/SKILL.md)、
Django 固有の落とし穴は [ddd-django-pitfalls](../ddd-django-pitfalls/SKILL.md)、
既存の `XxxService` を解体する手順は [ddd-legacy-refactoring](../ddd-legacy-refactoring/SKILL.md)。

## 1. 責務: 組み立てるだけ

**アプリケーション層がやってよいことは、次の 5 つだけ。**

| やること | 例 |
| --- | --- |
| リポジトリから集約を取得する | `order = self._orders.find_by_id(order_id)` |
| ドメインの振る舞いを 1 回呼ぶ | `cancelled = order.cancel()` |
| リポジトリで保存する | `self._orders.save(cancelled)` |
| イベントをディスパッチする | `self._bus.publish(event)` |
| ドメインオブジェクトを DTO に詰め替えて返す | `return CancelOrderOutput.from_domain(...)` |

これ以外が出てきたら、置き場所を移す。

- 業務ルールの判断(`if order.status == "shipped": raise ...`)は集約へ。
- フィールド単位の状態変更(`order.status = CANCELLED`)は、意図を表すメソッド 1 つにする。
- 複数集約の同時更新は、1 トランザクション 1 集約に直す
  ([ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md))。
- 表示のための整形(通貨記号、日付フォーマット、i18n)はインターフェース層へ。

判定基準: usecase 内の `if` / ループ / 計算がドメインの言葉で説明できるなら、ドメイン層に
属する。「出荷済みなら取り消せない」はドメインの言葉、「集約が見つからなければ 404 用の例外を
投げる」はアプリケーションの言葉。ドメインモデルを選んだ機能では、ドメインの言葉の判断を usecase に
書くことを禁じている([domain-logic-patterns](../domain-logic-patterns/SKILL.md) 第 6 節)。判断の置き場所が
見つからなくても、ドメインサービスには逃がさない([ddd-domain-service-specification](../ddd-domain-service-specification/SKILL.md))。

## 2. 1 ユースケース = 1 クラス = 1 public メソッド

```python
class CancelOrder:
    def __init__(self, orders: OrderRepository, bus: EventBus) -> None:
        self._orders = orders
        self._bus = bus

    def execute(self, command: CancelOrderCommand) -> CancelOrderOutput:
        order = self._orders.find_by_id(OrderId(value=command.order_id))
        if order is None:
            raise OrderNotFound(command.order_id)

        cancelled = order.cancel(reason=CancellationReason(value=command.reason))
        drained, events = cancelled.pull_events()

        self._orders.save(drained)
        for event in events:
            self._bus.publish(event)

        return CancelOrderOutput.from_domain(drained)
```

- クラス名は動詞句(`CancelOrder` / `PlaceOrder`)。public メソッドは 1 つ
  (`execute` / `__call__`。名前はプロジェクト内で統一する)。
- `OrderService` のような名詞のクラスに複数のユースケースを詰めない。依存が合算され、
  どのメソッドが何を必要とするのか分からなくなる。

## 3. トランザクション境界はユースケース

**トランザクションを開始・確定する場所は usecase の 1 か所だけ。** ドメイン層は
`django.db` を import せず、リポジトリ実装は独自にコミットせず、view / serializer も
トランザクションを張らない。張る場所が複数あると、どこで確定するか分からなくなる。

```python
from django.db import transaction


class CancelOrder:
    def execute(self, command: CancelOrderCommand) -> CancelOrderOutput:
        with transaction.atomic():
            order = self._orders.find_by_id(...)
            ...
            self._orders.save(drained)
            # 確定後にディスパッチ(ロールバックされたら飛ばない)
            for event in events:
                transaction.on_commit(lambda e=event: self._bus.publish(e))
        return CancelOrderOutput.from_domain(drained)
```

`django.db.transaction` を usecase に直接書くか、`UnitOfWork` 抽象で包むかは選んでよい。
包むなら、抽象はアプリケーション層、実装はインフラ層に置く。包むかどうかの判断と、
`durable=True` で入れ子を防ぐ書き方は [unit-of-work-identity-map](../unit-of-work-identity-map/SKILL.md)
第 3 節。イベントのディスパッチ順序は [ddd-domain-events](../ddd-domain-events/SKILL.md)。

## 4. 入出力は DTO — ドメインオブジェクトを外に出さない

usecase の入口と出口の両方を DTO で塞ぐ。これが層の境界の実体。
DTO の種類の分け方と変換の置き場所は [dto-domain-mapping](../dto-domain-mapping/SKILL.md)。

```python
@dataclass(frozen=True, kw_only=True)
class CancelOrderCommand:
    """入力。プリミティブで受け、usecase 内で値オブジェクトに変換する。"""

    order_id: str
    reason: str


@dataclass(frozen=True, kw_only=True)
class CancelOrderOutput:
    """出力。ドメインオブジェクトそのものを返さない。"""

    order_id: str
    status: str
    cancelled_at: datetime

    @classmethod
    def from_domain(cls, order: Order) -> "CancelOrderOutput":
        return cls(order_id=str(order.id), status=order.status.value, cancelled_at=order.cancelled_at)
```

- 入力の Command はプリミティブで受け、usecase の中で値オブジェクトへ変換する。変換で
  `ValueError` が出るのは正常な経路(第 6 節で HTTP に変換する)。
- 出力で集約をそのまま返すと、呼び出し側が `order.cancel()` を呼べてしまい、トランザクション
  境界の外でドメインの振る舞いが動く。
- usecase は `Request` やリクエストの型(serializer・pydantic のモデル)を受け取らない。DRF に依存すると、テストに HTTP が要る。

## 5. 依存性注入と composition root

- usecase は抽象だけをコンストラクタで受け取り、自分で具象を作らない。
- 具象の選択は composition root の 1 か所に閉じる。
- テストでは in-memory 実装を差し込み、usecase のテストを DB なしで動かす
  ([ddd-testing-strategy](../ddd-testing-strategy/SKILL.md))。
- メール送信や外部 API のような副作用も抽象にする。usecase が `requests.post(...)` を直接
  書いたら、インフラ層が漏れている。

実装(ファクトリ関数、設定による Real / Fake / Noop の切り替え、`apps.py` の `ready()`、
スコープの決め方、DI コンテナを入れるかの判断)は [composition-root.md](composition-root.md)。

## 6. エラーはアプリケーション層で分類し、インターフェース層で変換する

```text
ドメイン例外 (ValueError / 不変条件違反)  → 422 Unprocessable Content
アプリケーション例外 (NotFound)           → 404 Not Found
認可失敗 (PermissionDenied)               → 403 Forbidden
競合 (楽観ロック失敗)                     → 409 Conflict
それ以外                                  → 500(バグとして落とす)
```

- ドメイン層は HTTP を知らず、ドメイン固有の例外を投げるだけ。例外クラスの型階層・
  エラーコード・メッセージの向き先は [exception-design](../exception-design/SKILL.md)。
- 変換は view / exception handler の 1 か所にまとめる(DRF なら custom exception handler)。
  usecase ごとに try/except を書き散らさない。
- `except Exception: pass` のような握り潰しは、不変条件の違反を無かったことにする。
- 処理した結果として記録する否定的な結果(審査の却下など)は、例外ではなく戻り値で返す
  ([operation-result-design](../operation-result-design/SKILL.md) 第 1 節)。
- 集約が存在しないのは業務ルール違反ではなくアプリケーションの都合なので、`OrderNotFound` は
  アプリケーション層に置く。

## 7. 層の依存方向とディレクトリ構成

依存は常に内向き。

| ディレクトリ | 中身 | 知ってよいもの |
| --- | --- | --- |
| `interfaces/` | Django view / リクエストの型(pydantic など)/ URL | usecases、domain |
| `usecases/` | ユースケース + DTO、`exceptions.py`(`OrderNotFound` など) | domain(Django は `transaction` だけ) |
| `domain/` | エンティティ・値オブジェクト・集約・リポジトリ抽象 | stdlib だけ |
| `infrastructure/` | リポジトリ実装 / Django モデル / EventBus 実装 / composition root | domain の抽象を実装する |

- `domain/` から `usecases/` を import したら、層が壊れている。目視や場当たりの grep では
  見落とすので、同梱の検査を CI に入れる([layer-enforcement.md](layer-enforcement.md) /
  `scripts/check_layers.py`)。
- DTO は usecase と同じファイルに置いてよい(セットで動くため)。膨らんだら `usecases/dto/` へ。

## 8. 読み取りはユースケースにしない

その処理が状態を変えないなら、usecase ではなく読み取りパスにする。一覧・検索・詳細表示で
集約を再構成してから DTO に詰め替えるのは、無駄で遅い。読み取りは query service へ
([ddd-read-model-cqrs](../ddd-read-model-cqrs/SKILL.md))。

## チェックリスト

- [ ] usecase は「取得 → ドメインの振る舞い → 保存 → イベント → DTO」だけをしている
- [ ] ドメインの言葉で説明できる `if` や計算が usecase に残っていない
- [ ] 1 ユースケース = 1 クラス = 1 public メソッド
- [ ] トランザクション境界は usecase の 1 か所。リポジトリと view が張っていない
- [ ] 入力は Command DTO、出力は Output DTO。集約や Django / DRF のオブジェクトが境界を越えていない
- [ ] 依存は抽象だけをコンストラクタ注入し、具象の選択は `infrastructure/` の composition root にある
- [ ] usecase のテストが DB なしで動く
- [ ] 例外は層ごとに分類され、HTTP への変換が 1 か所にまとまっている
- [ ] 層の検査が CI で回っている
- [ ] 状態を変えない処理を usecase にしていない
