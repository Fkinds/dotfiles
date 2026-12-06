---
name: ddd-supple-design
description: ドメインコードを変更に耐える書き味にする指針(しなやかな設計 / Supple Design。意図を明かすインターフェース、副作用のない関数、表明、閉じた操作)。ドメイン層をレビューするとき、変更のたびに広範囲が壊れるとき、名前や引数が読み解けないとき、正しく置いてあるのに書きにくい・読みにくいと感じたときに使う。
---

# DDD: しなやかな設計 (Supple Design)

他の DDD スキルは何をどこに置くかを扱い、ここはどう書けば変更に耐えるかを扱う。各パターンの
定義は書かない。ここにあるのは、このリポジトリでの当て方。

前提は
[ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md)
(frozen な値オブジェクト、構築時バリデーション)。モデルの発見は
[ddd-modeling-discovery](../ddd-modeling-discovery/SKILL.md)。コンストラクタ・`None`・
プライベートメソッドの純粋性は [class-purity](../class-purity/SKILL.md)。

**当てるのは、「変更したら広範囲が壊れた」「引数の意味が読めない」といった摩擦が出た箇所と、
コアドメインだけにする**(第 8 節)。形だけ真似ても効かず、コストだけが残る。

## 1. 意図を明かす (Intention-Revealing Interfaces)

- 名前は「どうやるか」ではなく「何のためか」を、業務の人が使う言葉で言う
  (`process(data, flag)` ではなく `cancel(reason=...)`)。会話に出ない語がコードにあるなら、
  技術的都合が混ざっている([ddd-bounded-context](../ddd-bounded-context/SKILL.md) の
  ユビキタス言語)。
- 引数はキーワード専用にする(`*` を置く)。呼び出し側で意味が読める。
- プリミティブを並べず、値オブジェクトを渡す。`calc(a, b, c)` が `calc(rate, usage, days)` に
  なり、順序の取り違えを型が防ぐ。

## 2. 副作用のない関数 (Side-Effect-Free Functions)

問い合わせ(戻り値がある)と変更(新しいインスタンスを返す)を 1 つのメソッドに混ぜない。
キャッシュの更新を兼ねる `total()` が典型。両方やっているものは割る。

- 計算は値オブジェクトへ寄せる。不変なので、そこに置いた計算は自動的に副作用がない。
  エンティティは、どの計算を使うかを決めるだけになる。
- `frozen=True` が破れるのは、`object.__setattr__` を使ったときと、`list` / `dict` を
  フィールドに持ったとき。フィールドは `tuple` / `frozenset` にする。

## 3. 表明 (Assertions)

| 種類 | どこに書くか |
| --- | --- |
| 不変条件(常に真) | `__post_init__` |
| 事前条件(呼ぶ前に真であるべき) | メソッド冒頭のガード節 |
| 事後条件(返す前に真) | 戻り値の型そのもの、または生成時の検証 |

```python
def ship(self, *, shipped_at: datetime) -> "Order":
    # 事前条件: 支払済みでなければ出荷できない
    if self.status is not OrderStatus.PAID:
        raise ValueError(f"支払済みでない注文は出荷できない: {self.status}")
    # 事後条件は Order の __post_init__ が保証する
    return replace(self, status=OrderStatus.SHIPPED, shipped_at=shipped_at)
```

- 業務ルールの表明には `raise` を使う。`assert` 文は `python -O` で消える。
- 事後条件は、返す型自身が不変条件を持つ形で表すのが最良。
- 表明が多すぎると感じたら、その概念が値オブジェクトになっていない。

## 4. 概念の輪郭 (Conceptual Contours)

クラスはサイズではなく、業務の中で独立して変わる単位で分ける。一緒に変更されるものは一緒に、
別々に変更されるものは別々に置く。

| 症状 | 輪郭がずれている | 直し方 |
| --- | --- | --- |
| 1 つの業務変更で複数クラスを同時に直す | 割りすぎ。輪郭を跨いでいる | 統合する |
| 無関係な業務変更で同じクラスを直す | 詰め込みすぎ | 変更理由で割る |
| 引数で振る舞いを切り替えるフラグがある(`calculate(is_business_day=...)`) | 2 つの概念が同居 | 別のメソッドか型(`TariffPlan`)へ |
| 条件分岐が同じ形で何度も出る | 隠れた概念がある | その分岐を型にする |

輪郭は最初から見えないので、リファクタリングを繰り返して、変更が 1 箇所に収まる形に近づける。
集約の境界も同じ考え方([ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md))。

### 「いない・無い」に業務上の振る舞いがあるなら型にする (Special Case)

同じ `if x is None` が複数の呼び出し側に出て、どこも同じ既定の扱いをしているなら、
「無い」を表す型を作り、同じインターフェースで返す。

```python
class DiscountPolicy(Protocol):
    def apply(self, subtotal: Money) -> Money: ...

@dataclass(frozen=True)
class NoDiscount:
    def apply(self, subtotal: Money) -> Money:
        return subtotal   # 割引なしとは「そのまま返す」こと。呼び出し側に分岐が要らない
```

- 作る条件は、「無い」ときの振る舞いが業務の言葉で言えること(割引なし・ゲスト・未契約)。
  言えないなら `None` のまま([class-purity](../class-purity/SKILL.md) 第 5 節)。
- 「見つからない」は Special Case にしない。存在しない集約を何もしない顔で返すと、
  失敗が黙って通る。404 に当たるものは例外にする
  ([operation-result-design](../operation-result-design/SKILL.md) 第 2 節)。
- 特殊ケースの型はドメイン層に置き、リポジトリや DB の都合(行が無い)で生み出さない。
- 呼び出し側が `isinstance(x, NoDiscount)` で見分け始めたら、分岐が戻っている。
  見分ける必要があるなら、それは別の概念か、`None` のほうが正しい。

## 5. 独立したクラス (Standalone Classes)

値オブジェクトは、他のドメイン概念を知らずに読み切れる形にする。

- ドメインの値オブジェクトが他のドメインクラスを 5 個も import していたら、概念が絡まっている。
- 依存は引数で受け取り、内部で他の集約を引きに行かない。
- `Money` / `Period` / `Quantity` のような低レベルの概念は、何にも依存しない
  ([ddd-modeling-primitives](../ddd-modeling-primitives/SKILL.md))。

## 6. 閉じた操作 (Closure of Operations)

自然に閉じる操作(`Money.add(Money) -> Money`、`Period.merge(Period) -> Period`)は同じ型を
返し、`a.add(b).add(c)` や `sum(..., start=Money.zero())` で組み立てられるようにする。
閉じない操作(`Order` → `Money`)を無理に閉じさせると、返す型が実態と合わなくなるので、
普通の操作のままにする。

## 7. 宣言的に組み立てられるようにする

`if` の塊が増える判定は、仕様を組み合わせる形
(`PremiumCustomer(threshold=...) & InGoodStanding()`)にできる。仕様パターンは
[ddd-domain-service-specification](../ddd-domain-service-specification/SKILL.md)。

組み合わせる部品が 3 つ以上あり、実行時に組み替える必要があるときだけにする。独自の DSL や
ビルダーを作り込むと、それ自体が学習コストになる。

## 8. どこに当てるか

| 対象 | 適用 |
| --- | --- |
| コアドメイン | しっかり当てる。ここが事業の差 |
| 支援・汎用サブドメイン | 素直な実装で十分 |
| 変更が頻繁な箇所 | 当てる。回収できる |
| 数年触っていない箇所 | 触らない |

分類は [ddd-bounded-context](../ddd-bounded-context/SKILL.md)。

## チェックリスト

- [ ] メソッド名が業務の意図を言い、引数がキーワード専用で、プリミティブの羅列になっていない
- [ ] 問い合わせが状態を変えない。フィールドが `tuple` / `frozenset` で、`list` / `dict` を持っていない
- [ ] 事前条件がガード節にあり、`assert` ではなく `raise` を使っている。不変条件は `__post_init__`
- [ ] クラスの分割が変更理由で決まり、引数のフラグで振る舞いを切り替えていない
- [ ] 同じ `None` 分岐が繰り返され、「無い」の振る舞いが言えるなら Special Case の型にした。「見つからない」は例外のまま
- [ ] 値オブジェクトが単体で読める(他のドメインクラスへの依存が少ない)
- [ ] 適用対象をコアドメインと変更が頻繁な箇所に絞っている
