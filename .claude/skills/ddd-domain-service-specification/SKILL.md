---
name: ddd-domain-service-specification
description: 集約に収まらないドメインロジックの置き場所(ドメインサービス、仕様パターン、ファクトリ)を決める設計指針。ロジックがどのオブジェクトにも自然に属さないとき、複数の集約をまたぐ判定を書くとき、`XxxService` を作ろうとしているとき、生成手順が複雑になってきたときに使う。ユースケースの組み立て(アプリケーションサービス)は ddd-application-layer を使う。
---

# DDD: ドメインサービス・仕様・ファクトリ (Domain Service / Specification / Factory)

エンティティにも値オブジェクトにも自然に属さないロジックの置き場所。各パターンの定義は書かない。
ここにあるのは、このリポジトリで使ってよい条件。すべてドメイン層なので stdlib だけに依存する。

関連: usecase との線引きは [ddd-application-layer](../ddd-application-layer/SKILL.md)、
すでにある `XxxService` を解体する手順は [ddd-legacy-refactoring](../ddd-legacy-refactoring/SKILL.md)
(ここは新しく作る前の判断)、仕様を組み合わせて宣言的に書く設計は
[ddd-supple-design](../ddd-supple-design/SKILL.md)。

## 1. まず「置けない」ことを疑う

**ドメインサービスは最後の手段。** 安易に作ると、usecase と同じロジックの掃き溜めになる。
作る前に、この順で検討する。

1. その値オブジェクト / エンティティのメソッドにできないか。引数のオブジェクトが 1 つなら、
   たいていどちらかのメソッドになる(`MoneyService.add` ではなく `Money.add`)。
2. 新しい値オブジェクトを作れば収まらないか。「2 つの値から 3 つ目を計算する」は、多くの場合
   その 3 つ目が値オブジェクト。
3. 関係するものが同じ集約内なら、集約ルートのメソッドにする。
4. ここまでで置けなければ、ドメインサービスにする。

ドメインサービスの数がエンティティの数を超えたら、貧血症を疑う
([ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md))。

## 2. ドメインサービスを名乗ってよい条件

次の 3 つを全部満たすときだけ。

1. ドメインの言葉で説明できる操作である(業務の人が「それは〜だ」と言える)。
2. どの単一のエンティティ / 値オブジェクトにも自然に属さない。特に、複数の集約やオブジェクトが
   対等に関わる。
3. 状態を持たない。同じ入力なら常に同じ結果。

| 例 | なぜサービスか |
| --- | --- |
| 通貨換算 (`ExchangeService`) | `Money` にも `ExchangeRate` にも一方的には属さない |
| 重複チェック(メールアドレスの一意性) | 単一の `User` からは判定できない(集合の性質) |
| 移送 (`TransferService`: 口座 A → 口座 B) | 2 つの口座が対等。どちらのメソッドでもない |
| 料金プランの適用可否判定 | `Plan` と `Customer` の両方の状態に依存する |

- 依存を持つとしても抽象だけ。重複チェックのようにリポジトリが要るなら、ドメイン層の
  リポジトリ抽象を受け取る。
- 返すのはドメインオブジェクトで、保存はしない。ドメインサービスがリポジトリの `save` を
  呼んだら、それは usecase になっている。
- 名前は業務の言葉(`TransferService`)、置き場所は `domain/services/`。手順を組み立てる
  usecase(動詞句の `TransferMoney`、`usecases/`)とは別物で、トランザクションも知らない。

## 3. 仕様パターン (Specification)

「条件を満たすか」という判定に名前を付けたいときに使う。

使う:

- 同じ判定が複数箇所(集約・usecase・バリデーション)で必要。
- 条件を実行時に組み合わせる(ユーザーが絞り込み条件を選ぶ)。
- 条件そのものが業務の関心で、名前を付ける価値がある(「優良顧客」「出荷可能な注文」)。

使わない:

- 1 か所でしか使わない単純な条件。集約のメソッド 1 つ(`order.can_ship()`)で足りる。
- 条件が 2 個しかないのに、`And` / `Or` / `Not` の枠組みを先に作る。
- **仕様を DB クエリに変換する(`to_query()` を生やす)。** 仕様はメモリ上のオブジェクトへの
  判定で、取得ではない。ドメイン層に永続化の関心が入るので、絞り込み検索は
  [ddd-read-model-cqrs](../ddd-read-model-cqrs/SKILL.md) の query service に置く。

## 4. ファクトリ (Factory)

生成が複雑なときだけ、生成の責務を切り出す。集約全体をまとめて組み立てる、複数の入力から
派生値を計算する、入力によって別のサブタイプを返す、のどれかのとき。

まずは集約ルートの `classmethod` に置く。

```python
@dataclass(frozen=True, kw_only=True)
class Order(Entity):
    lines: tuple[OrderLine, ...]
    total: Money

    @classmethod
    def place(cls, *, customer_id: CustomerId, items: tuple[CartItem, ...]) -> "Order":
        if not items:
            raise ValueError("空のカートからは注文できない")
        lines = tuple(OrderLine.from_cart_item(i) for i in items)
        return cls(
            customer_id=customer_id,
            lines=lines,
            total=sum((line.subtotal for line in lines), start=Money.zero()),
        )
```

- 独立したファクトリクラスは、生成に他の集約や外部の値が必要なときだけ。`classmethod` に
  置いてよいのは純粋な生成だけ([class-purity](../class-purity/SKILL.md))。
- ファクトリも最後は通常のコンストラクタを通り、`__post_init__` の検証を迂回しない。
- リポジトリからの復元はファクトリの仕事ではない。復元も通常のコンストラクタを通す
  ([ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md))。
- ID 採番や現在時刻は引数で受け取る。ファクトリの中で `datetime.now()` を呼ぶとテストできない。

## チェックリスト

- [ ] そのロジックを値オブジェクト / エンティティ / 集約ルートに置けないことを確認した
- [ ] ドメインサービスが 3 条件を満たし、stdlib だけに依存し、保存もトランザクションもしない
- [ ] ドメインサービスの数がエンティティの数を超えていない
- [ ] Specification は再利用・組み合わせ・命名の価値があるときだけで、SQL を組み立てていない
- [ ] 集約の生成はまずルートの `classmethod` で、通常のコンストラクタを通っている
- [ ] 時刻・ID などの外部依存を引数で受け取っている
