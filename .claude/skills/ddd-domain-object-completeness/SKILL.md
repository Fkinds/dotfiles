---
name: ddd-domain-object-completeness
description: ドメインオブジェクト(エンティティ・値オブジェクト・集約)を常に完全かつ妥当な状態に保つ(Always-Valid)ための設計指針。ドメイン層を設計・レビューするとき、不変条件・バリデーション・ドメインの振る舞いの置き場所に迷ったとき、ドメインモデル貧血症(Anemic Domain Model)を直すときに使う。前提は Python の dataclasses で、TypeScript での書き方も持つ。コンストラクタの書き方は class-purity、状態とフラグは ddd-state-transition を使う。
---

# DDD: ドメインオブジェクトの完全性 (Domain Object Completeness)

ドメインオブジェクト(エンティティ・値オブジェクト・集約)を、常に妥当(always-valid)な状態に
保つための、このリポジトリでの書き方。

前提は Python 標準ライブラリの `dataclasses`(`kw_only=True` は 3.10 以降)。ドメイン層は
stdlib だけに依存し、Django にも外部ライブラリにも依存しない。TypeScript で書くときは
[typescript.md](typescript.md)。

関連: 組み立てる側は [ddd-application-layer](../ddd-application-layer/SKILL.md)、
金額・時間・識別子・数量は [ddd-modeling-primitives](../ddd-modeling-primitives/SKILL.md)、
状態とライフサイクルは [ddd-state-transition](../ddd-state-transition/SKILL.md)、
テストは [ddd-testing-strategy](../ddd-testing-strategy/SKILL.md)、
既存コードからの移行は [ddd-legacy-refactoring](../ddd-legacy-refactoring/SKILL.md)、
置き場所は正しいのに書きにくいときは [ddd-supple-design](../ddd-supple-design/SKILL.md)、
構築時に検証以外のこと(分岐、外部の読み込み、「まだ」の `None`)をしていないかは
[class-purity](../class-purity/SKILL.md)。

## 1. Always-Valid なドメインモデル

すべての不変条件を構築時に強制する。

- 値オブジェクトもエンティティも `@dataclass(frozen=True, kw_only=True)` にし、`__post_init__`
  で検証する。`frozen=True` が代入を封じるので、不変性を自前で実装しなくてよい。
- **構築してから `validate()` を呼ぶ形にしない。** 不正な状態を構築できないようにする。
  Django の `full_clean()` に慣れていると、この順序で書きがちになる。
- `__post_init__` が送出した例外はインターフェース層で変換し、500 ではなくクライアントエラー
  (例: 422)にする。以下の例は簡潔さのため `ValueError` を使うが、実プロジェクトでは
  `DomainError` を基底とする独自例外にする([exception-design](../exception-design/SKILL.md))。

```python
@dataclass(frozen=True, kw_only=True)
class Email(ValueObject):
    value: str

    def __post_init__(self) -> None:
        if "@" not in self.value:
            raise ValueError(f"不正なメールアドレス: {self.value!r}")
```

派生値は `__post_init__` でセットせず、生成側(業務上の名前を付けた `classmethod`)で計算して
コンストラクタに渡す。`__post_init__` で `object.__setattr__` を使いたくなったら、コンストラクタが
値を決めている([class-purity](../class-purity/SKILL.md) の §3)。

## 2. エンティティ vs 値オブジェクト

既定は値オブジェクトにする。ライフサイクルと連続した同一性を持つものだけをエンティティにする。

### 共通のスーパータイプを継承する(独自実装しない)

`Entity` / `ValueObject` の共通基底クラスを 1 つずつ用意し、すべてのドメインオブジェクトは
それを継承する。基底クラスを各所で独自実装しない。

```python
import uuid
from dataclasses import dataclass, field


@dataclass(frozen=True, kw_only=True)
class ValueObject:
    """値による等価性(dataclass のデフォルト)をそのまま使う。"""


@dataclass(frozen=True, kw_only=True, eq=False)
class Entity:
    """安定した id と、id ベースの等価性を提供する。"""

    id: uuid.UUID = field(default_factory=uuid.uuid4)  # uuid7 等

    def __eq__(self, other: object) -> bool:
        return isinstance(other, Entity) and self.id == other.id

    def __hash__(self) -> int:
        return hash(self.id)
```

- `id` に使う UUID の版(v4 / v7)は RFC 9562 が定める([standards-compliance](../standards-compliance/SKILL.md))。
- エンティティも frozen にし、可変にせず `dataclasses.replace(...)` で新しいインスタンスを返して
  「変化」させる。

### エンティティのサブクラスにも `eq=False` を付ける

**エンティティのサブクラスは `@dataclass(frozen=True, kw_only=True, eq=False)` で装飾する。**
`eq=False` を省くと、`dataclass` が全フィールドで `__eq__` を再生成し、エラーも出ないまま
値による等価性に退行する。`frozen` なクラスを継承するサブクラスも `frozen=True` にする
(混在は `TypeError`)。

```python
@dataclass(frozen=True, kw_only=True, eq=False)  # eq=False を忘れない
class Order(Entity):
    status: OrderStatus
    lines: tuple[OrderLine, ...]

    def cancel(self) -> "Order":
        return replace(self, status=OrderStatus.CANCELLED)
```

## 3. 集約ルートが不変条件を守る

メンバーをまたぐ不変条件はルートの `__post_init__` に置き、ルートが(再)構築されるたびに
検査する。外部はルートへの参照だけを持ち、他の集約へは id で到達する。

```python
@dataclass(frozen=True, kw_only=True, eq=False)
class Order(Entity):
    lines: tuple[OrderLine, ...]
    customer_id: CustomerId  # 別集約は id で参照(オブジェクトを埋め込まない)

    def __post_init__(self) -> None:
        if not self.lines:
            raise ValueError("注文には少なくとも1行が必要")
```

境界の引き方と永続化は [ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md)、
集約をまたぐ整合性は [ddd-domain-events](../ddd-domain-events/SKILL.md)。

## 4. 振る舞いをデータと一緒に置く(貧血症にしない)

- ビジネスロジックは `domain/` の値オブジェクト / エンティティに置く。
  Django モデル(永続化専用)、serializer、usecase には置かない。
- 生の状態アクセスではなく、意図を表す振る舞いを公開する(`order.status = "cancelled"` ではなく
  `order.cancel()`)。読み取りは `@property` で公開し、setter は持たない。
- エンティティと値オブジェクトの外に判断を置いてよいのは、複数の集約の状態に依存する判定を
  表す仕様だけ。ドメインサービスは作らない([ddd-domain-service-specification](../ddd-domain-service-specification/SKILL.md))。

エンティティがフィールドしか持たない、usecase がフィールド単位で書き換えている、同じ検証を
呼び出し側ごとに繰り返している、のどれかがあれば、ルールをドメインオブジェクトに移す。

## 5. 妥当な範囲だけを型で表す

ルールを持つ値は、裸の `str` / `int` ではなく `Enum`・`frozenset`・小さな値オブジェクト
(`Email`・`Isbn`・`Money`)で表す。ルールを型に押し込めば、すべての呼び出し側がそれを継承する。
型・構築時の検査・DB の制約のどれが、どの経路で違反を止めているかを比べるときは
[guarantee-map](../guarantee-map/SKILL.md)。

## チェックリスト

- [ ] すべての不変条件を構築時に強制している(構築してから検証していない)
- [ ] 既定は値オブジェクト。どちらも `frozen=True, kw_only=True` で、共通の `Entity` / `ValueObject` を継承している
- [ ] エンティティのサブクラスに `eq=False` が付いている
- [ ] 「変化」は `dataclasses.replace(...)` で新しいインスタンスを返している
- [ ] メンバーをまたぐ不変条件はルートが検査し、他の集約は id で参照している
- [ ] 振る舞いがドメインオブジェクト(値オブジェクト・エンティティ・仕様)にあり、model・serializer・usecase に取り残されていない
- [ ] ルールを持つ値を `Enum` / 値オブジェクトで表している
