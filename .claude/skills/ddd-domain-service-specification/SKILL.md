---
name: ddd-domain-service-specification
description: ドメインサービスを作らず、どのオブジェクトにも属さないように見えるドメインロジックを、値オブジェクト・エンティティ・仕様パターン・ファクトリに置く設計指針。ロジックの置き場所が見つからないとき、複数の集約をまたぐ判定を書くとき、`XxxService` や `domain/services/` を作ろうとしているとき、生成手順が複雑になってきたときに使う。ユースケースの組み立て(アプリケーションサービス)は ddd-application-layer を使う。
---

# DDD: ドメインサービスを作らない / 仕様 / ファクトリ

エンティティにも値オブジェクトにも属さないように見えるロジックの置き場所。各パターンの定義は
書かない。ここにあるのは、このリポジトリでの置き方。すべてドメイン層なので stdlib だけに依存する。

ここで禁じることは、業務ロジックの形にドメインモデルを選んだ機能に当てる
([domain-logic-patterns](../domain-logic-patterns/SKILL.md) 第 6 節)。トランザクション
スクリプトを選んだ機能には、そもそもドメイン層が無い。

関連: usecase との線引きは [ddd-application-layer](../ddd-application-layer/SKILL.md)、
すでにある `XxxService` を解体する手順は [ddd-legacy-refactoring](../ddd-legacy-refactoring/SKILL.md)、
仕様を組み合わせて宣言的に書く設計は [ddd-supple-design](../ddd-supple-design/SKILL.md)。

## 1. ドメインサービスは作らない

ドメイン層に、状態を持たない操作だけのオブジェクトや関数(`XxxService`、`domain/services/`)を
作らない。例外は無い。usecase(アプリケーションサービス)はこの禁止に入らない。

ドメインサービスは、どのオブジェクトにも属さない判断の逃げ場所になる。逃げ場所があると、判断を
値オブジェクトやエンティティに置く設計を詰めなくなり、ドメインオブジェクトがデータの入れ物に
なる([ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md))。

置き場所は次の順で探す。

1. その値オブジェクト / エンティティのメソッドにできないか。引数のオブジェクトが 1 つなら、
   たいていどちらかのメソッドになる(`MoneyService.add` ではなく `Money.add`)。
2. 新しい値オブジェクトを作れば収まらないか。「2 つの値から 3 つ目を計算する」は、多くの場合
   その 3 つ目が値オブジェクト。為替レートや祝日のような外部の知識も、値オブジェクトにして
   引数で受け取れば収まる。
3. 関係するものが同じ集約内なら、集約ルートのメソッドにする。
4. 条件の判定なら、仕様(第 3 節)にする。
5. 生成なら、ファクトリ(第 4 節)にする。
6. ここまでで置けず、2 つの集約を同時に変えたくなったら、集約の境界を疑う
   ([ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md) 第 4 節)。

**取得は usecase、判断はドメイン。** ドメインオブジェクトはリポジトリを受け取らない。判断に
要る事実(他の集約、レート、カレンダー)は usecase が取得して引数で渡す。

## 2. ドメインサービスにしがちなものの置き場所

| ドメインサービスにしがちなもの | 置き場所 |
| --- | --- |
| 通貨換算 | 為替レートの値オブジェクト `ExchangeRate.convert(money)`。レートは usecase が取得して渡す |
| 営業日計算 | 祝日を持つ値オブジェクト `BusinessCalendar.add_business_days(day, n)`。カレンダーは usecase が取得して渡す |
| 料金プランの適用可否 | 仕様 `PlanEligibility(plan).is_satisfied_by(customer)`(第 3 節) |
| メールアドレスの一意性 | DB の一意制約で守る。リポジトリの実装が違反を受けてリポジトリの例外に変え、usecase はそれをドメインのエラーとして返す。事前に数えても同時の登録は防げないので、守れるのは DB だけ |
| 口座間の即時振替 | 振替そのものを集約 `Transfer` にし、両口座への反映はドメインイベントで整合させる([ddd-domain-events](../ddd-domain-events/SKILL.md))。本当に同時でなければ不正なら、同じ集約にまとめる |

```python
@dataclass(frozen=True, kw_only=True)
class ExchangeRate(ValueObject):
    base: Currency
    quote: Currency
    rate: Decimal

    def convert(self, money: Money) -> Money:
        if money.currency is not self.base:
            raise ValueError("金額の通貨がレートの通貨と違う")
        return Money(amount=money.amount * self.rate, currency=self.quote)  # 丸めは Money に従う
```

## 3. 仕様パターン (Specification)

「条件を満たすか」という判定に名前を付けたいときに使う。

使う:

- 判定が 2 つ以上の集約の状態に依存する。どちらかのメソッドにすると、もう一方の中身を覗く
  ことになる。
- 同じ判定が複数箇所(集約・usecase・バリデーション)で必要。
- 条件を実行時に組み合わせる(ユーザーが絞り込み条件を選ぶ)。
- 条件そのものが業務の関心で、名前を付ける価値がある(「優良顧客」「出荷可能な注文」)。

使わない:

- 1 か所でしか使わない単純な条件。集約のメソッド 1 つ(`order.can_ship()`)で足りる。
- 条件が 2 個しかないのに、`And` / `Or` / `Not` の枠組みを先に作る。
- **仕様を DB クエリに変換する(`to_query()` を生やす)。** 仕様はメモリ上のオブジェクトへの
  判定で、取得ではない。ドメイン層に永続化の関心が入るので、絞り込み検索は
  [ddd-read-model-cqrs](../ddd-read-model-cqrs/SKILL.md) の query service に置く。

仕様は判定に要るものを構築時か引数で受け取り、自分では取得しない。

## 4. ファクトリ (Factory)

生成が複雑なときだけ、生成の責務を切り出す。集約全体をまとめて組み立てる、複数の入力から
派生値を計算する、入力によって別のサブタイプを返す、のどれかのとき。

集約ルートの `classmethod` に置く。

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

- 生成に他の集約や外部の値が要るときも、usecase が取得して `classmethod` に渡す。独立した
  ファクトリクラスは、ドメインサービスと同じ逃げ場所になるので作らない。`classmethod` に
  置いてよいのは純粋な生成だけ([class-purity](../class-purity/SKILL.md))。
- ファクトリも最後は通常のコンストラクタを通り、`__post_init__` の検証を迂回しない。
- リポジトリからの復元はファクトリの仕事ではない。復元も通常のコンストラクタを通す
  ([ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md))。
- ID 採番や現在時刻は引数で受け取る。ファクトリの中で `datetime.now()` を呼ぶとテストできない。

## チェックリスト

- [ ] `XxxService`・`domain/services/` のような、状態を持たない操作だけのオブジェクトや関数がドメイン層に無い
- [ ] 置き場所に迷ったロジックを、値オブジェクト → エンティティ → 集約ルート → 仕様 → ファクトリの順で探した
- [ ] ドメインオブジェクトと仕様がリポジトリを受け取らず、判断に要る事実を引数で受け取っている
- [ ] Specification は複数の集約に依存する判定・再利用・組み合わせ・命名の価値があるときだけで、SQL を組み立てていない
- [ ] 集約の生成はルートの `classmethod` で、通常のコンストラクタを通っている
- [ ] 時刻・ID などの外部依存を引数で受け取っている
