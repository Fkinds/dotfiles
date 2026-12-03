---
name: ddd-read-model-cqrs
description: 読み取り側(クエリ)を書き込み側(集約)から分離する設計指針(CQRS、query service、投影と結果整合)。一覧・検索・ダッシュボードを実装するとき、リポジトリに検索メソッドが増え始めたとき、表示都合で集約が肥大化しているとき、N+1 や JOIN の重さがドメイン層に染み出したときに使う。
---

# DDD: 読み取りモデルと CQRS (Read Model / CQRS)

集約は書き込み(不変条件を守って状態を変える)のための構造で、表示のための構造ではない。
読み取りを集約経由で行うと、一覧画面のための派生フィールドが集約に生え、境界が崩れていく。

前提: Django + Django ORM。書き込み側のドメイン層は stdlib のみに依存するが、読み取り側は
その制約の外にある(第 4 節)。

集約とリポジトリの責務は
[ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md)、
書き込み側のユースケースは
[ddd-application-layer](../ddd-application-layer/SKILL.md)、
投影の非同期化は
[ddd-domain-events](../ddd-domain-events/SKILL.md)。

## 1. 分ける理由

読み取りは画面 1 つ(複数集約をまたぐ)を単位にし、形は UI が決め、結果整合でよいことが
多く、非正規化やインデックスで速度を優先する。集約 1 つを単位に強整合で正しさを優先する
書き込み側とは、要求が違う。同じモデルで両方を満たそうとすると、歪むのはたいてい集約のほう。

## 2. 読み取りはリポジトリを通さない

リポジトリは集約まるごとの取得と保存だけを持つ。検索・絞り込み・集計・一覧は持たせない。

```python
# NG: リポジトリが検索メソッド置き場になっている
class OrderRepository(ABC):
    def find_by_id(self, order_id: OrderId) -> Order | None: ...
    def find_by_status_and_date_range(self, ...) -> list[Order]: ...      # ← 読み取り
    def search_with_customer_name(self, keyword: str) -> list[Order]: ... # ← 読み取り
    def count_by_month(self) -> dict[str, int]: ...                       # ← 読み取り
```

- 一覧に 100 件出すために、集約を 100 個構築し、不変条件を 100 回検査し、DTO に詰め替えることになる。
- 集約は境界の全体を読むので、`prefetch_related` が膨らむ。
- 「注文一覧に顧客名を出す」は 2 集約にまたがる。リポジトリでやると、`Order` に
  `customer_name` を持たせたくなる。

### 見分け方

**状態を変えない処理は、例外なく読み取りの経路に置く。** `find_by_id` が書き込み側に残るのは、
戻り値を変更して保存するためで、表示のためではない。

## 3. query service — 読み取り専用の入口

読み取りは、リポジトリとは別のクエリサービスに置き、DTO を返す。

```python
from abc import ABC, abstractmethod
from dataclasses import dataclass
from datetime import datetime
from decimal import Decimal


@dataclass(frozen=True, kw_only=True)
class OrderListItem:
    """画面が必要とする形。集約の形ではない。"""

    order_id: str
    customer_name: str      # 別集約の値。読み取りなので持ってよい
    total: Decimal
    status: str
    placed_at: datetime


class OrderQueryService(ABC):
    @abstractmethod
    def list_recent(self, *, limit: int, status: str | None) -> list[OrderListItem]: ...
```

- 返すのは frozen dataclass の DTO(または `TypedDict`)。エンティティや値オブジェクトを返すと、
  呼び出し側がドメインの振る舞いを呼べてしまう。
- DTO は画面単位で作り、`OrderListItem` と `OrderDetail` を共通化しない。読み取り DTO の
  重複は、画面の変更をドメインに波及させないための正しいコスト。
- 抽象を置くかは選択。テストで差し替えるか、実装を切り替える見込みがあるときだけ `ABC` を置き、
  そうでなければ具象クラス 1 つでよい。書き込み側のリポジトリ抽象(依存性逆転のために置く)とは
  事情が違う。
- query service は読み取り専用で、`save` / `update` を持たせない。

## 4. 読み取り側は Django ORM を直接使ってよい

**読み取り側には「ドメイン層は stdlib のみ」の制約を持ち込まず、ORM を直接使う。**

```python
class DjangoOrderQueryService(OrderQueryService):
    def list_recent(self, *, limit: int, status: str | None) -> list[OrderListItem]:
        qs = (
            OrderModel.objects
            .select_related("customer")
            .order_by("-placed_at")
        )
        if status is not None:
            qs = qs.filter(status=status)

        rows = qs.values(
            "id", "customer__name", "total", "status", "placed_at",
        )[:limit]

        return [
            OrderListItem(
                order_id=str(r["id"]),
                customer_name=r["customer__name"],
                total=r["total"],
                status=r["status"],
                placed_at=r["placed_at"],
            )
            for r in rows
        ]
```

- `.values()` / `.annotate()` / 生 SQL を使ってよい。重いレポートは DB ビューやマテリアライズド
  ビューでもよい。ドメインの不変条件はここに関与しない。
- ここで `Order(...)` を組み立て始めたら、それは書き込み側の仕事。集約を再構成しない。
- query service より上(view / serializer)に QuerySet を渡さない。遅延評価がテンプレートまで
  漏れると、どこでクエリが走るか追えなくなる。DTO に詰めてから返す。

### 置き場所

```text
domain/
└── repositories/order_repository.py        # 書き込み側の抽象
usecases/
├── cancel_order.py                         # 書き込み
└── queries/
    └── order_query_service.py              # 読み取りの抽象 + DTO
infrastructure/
├── repositories/django_order_repository.py
└── queries/django_order_query_service.py   # ORM を使う実装
```

読み取り DTO と query service の抽象は、ドメイン層ではなくアプリケーション層に置く。
ドメインの概念ではなく、画面というアプリケーションの都合だから。

## 5. CQRS はどこまでやるか

| 段階 | 内容 | いつ |
| --- | --- | --- |
| 1. 読み書きの経路を分ける | 同一 DB・同一テーブル。query service と repository を分けるだけ | 既定。ここから始める |
| 2. 読み取り専用のテーブル/ビューを作る | 非正規化した投影テーブルを同じ DB に持つ | 集計が重い、JOIN が深い |
| 3. 読み取り用ストアを分ける | 別 DB / 検索エンジン。イベントで投影 | 読み取りの負荷特性が明確に違う |

**段階 1 で始め、先へ進むのは測って遅いと分かったときだけにする。** 段階 2 以降は結果整合を
受け入れることになり、「保存したのに一覧に出ない」という UX 上の問題を持ち込む。

## 6. 投影 (Projection) と結果整合

段階 2 以降で読み取り用テーブルを持つ場合、更新方法は 2 つ。

| 方式 | 整合性 | 使いどころ |
| --- | --- | --- |
| 同期投影(同じトランザクションで更新) | 強整合 | 投影先が同じ DB にあり、更新が軽い |
| イベント投影(ドメインイベントのハンドラで更新) | 結果整合 | 投影が重い / 別ストア |

イベント投影のハンドラは [ddd-domain-events](../ddd-domain-events/SKILL.md) と同じ制約に従う。

- 冪等に書く。同じイベントが 2 回届く前提で、「+1 する」ではなく「この値にする」。
- 投影ハンドラは読み取りモデルだけを更新し、集約に触らない。
- イベントログか元テーブルから投影を作り直せるようにする。直す手段がないと、壊れた投影を
  運用で戻せない。
- 読み取りの遅れを UI で織り込む(「反映まで数秒かかります」)。遅れが許されない画面は
  段階 1 のままにする。

## チェックリスト

- [ ] 状態を変えない処理をリポジトリ経由にしていない。リポジトリに検索・集計メソッドがない
- [ ] query service が返すのは画面単位の DTO。エンティティ・値オブジェクト・QuerySet を返していない
- [ ] 読み取り実装で集約を再構成していない(`.values()` などで直接 DTO へ)
- [ ] 読み取り側の抽象と DTO はアプリケーション層、ORM を使う実装はインフラ層にある
- [ ] CQRS は段階 1 から始め、先へ進む判断は測定に基づいている
- [ ] 投影のハンドラは冪等で、読み取りモデルだけを更新し、投影を再構築できる
- [ ] 結果整合による表示の遅れを UI が織り込んでいる
