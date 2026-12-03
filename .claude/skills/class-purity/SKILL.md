---
name: class-purity
description: クラスを純粋に保つ指針。純粋とは、オブジェクトの中身と振る舞いがフィールドと引数だけで決まること。Python のクラスを書く・レビューするとき、コンストラクタに検証以外の分岐を書こうとしているとき、後で埋める None や二段階初期化があるとき、プライベートメソッドや classmethod の使い方に迷うとき、コードスメルを「将来困る」以外の言葉で説明したいときに使う。不変条件そのものの置き場所は ddd-domain-object-completeness を使う。
---

# クラスの純粋性 (Class Purity)

**純粋なクラスとは、そのオブジェクトのことがフィールドと引数を見れば分かるクラス。**

- **構築**: コンストラクタは受け取った値を検証して保持するだけ。構築し終えた時点で、どのフィールドも意味を持つ。
- **振る舞い**: メソッドの結果はフィールドと引数だけで決まる。中で I/O・現在時刻・乱数・設定を読まず、`self` を書き換えない。

対象は自分で定義するクラス全般(ドメインオブジェクト、usecase、アダプタ、ヘルパー)。
Django の Model / Form / Serializer は構築をフレームワークが握るので対象外
(モデルにロジックを持たせるかは [data-source-patterns](../data-source-patterns/SKILL.md))。

DDD の外で生まれた考え方だが、DDD のドメイン層でいちばん効く。ドメイン層では
[ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md)
(frozen な値オブジェクト、構築時の検証)と併せて使う。純粋にしていくと、その先がモデリングになる(§8)。

前提は Python の `dataclasses`。

関連スキル:

- 集約の factory、独立した factory クラスにする判断 → [ddd-domain-service-specification](../ddd-domain-service-specification/SKILL.md)
- 問い合わせと変更の分離、依存の少ないクラス → [ddd-supple-design](../ddd-supple-design/SKILL.md)
- 状態ごとに型を分ける → [ddd-state-transition](../ddd-state-transition/SKILL.md)
- 設定などの依存を誰が渡すか → [ddd-application-layer](../ddd-application-layer/SKILL.md)
- 外部の形式との変換 → [adapter-design](../adapter-design/SKILL.md)

---

## 1. 今のコストで説明する

スメルを「将来困る」で説明しない。相手に将来が見えなければ伝わらず、「そのとき直せばいい」で終わる。
**今、誰が何を払っているか**を、数を添えて見せる。

| 軸 | 問い | 指摘の例 |
| --- | --- | --- |
| **読むコスト** | 中身を知るのに、何本の分岐・何個のメソッドを追うか | 「`status` が決まるまでに `__post_init__` の分岐を 2 本読む」 |
| **テストのコスト** | インスタンスを 1 つ作るのに何を準備するか | 「`Coupon` の判定を試すのに、日付の固定と設定の差し替えが要る」 |
| **使うコスト** | 型が保証しないので、使う側が毎回確かめていること | 「`tracking_number` を使う 4 か所すべてに `None` チェックがある」 |

純粋なクラスでは 3 つともほぼゼロになる。フィールドと引数を見れば分かり、引数を渡せば作れ、型の言うことが本当だから。

「好みの問題では」と返されたら、根拠を示す。コンストラクタの規則の多くは、Miško Hevery の
*Writing Testable Code*(Google)が「コンストラクタが実仕事をする」欠陥として挙げたものと同じで、
DDD とは別に、テストのしやすさの問題として知られている。

### 指摘の書式

レビューでは 1 件ごとに次の 4 つを書く。3 の今のコストがあるので、指摘をそのままチームへの説明に使える。

1. **箇所**: `file:line`
2. **依存**: フィールドと引数以外の何に依存しているか(`date.today()`、`settings.X`、後で埋まる `self._y`)
3. **今のコスト**: 3 軸のうち当てはまるものを、数を添えて
4. **行き先**: §2 の表のどこへ移すか

---

## 2. 振り分け: コンストラクタから出したものの行き先

| 置くもの | 行き先 |
| --- | --- |
| 検証と保持 | コンストラクタ(`__post_init__`) |
| 分岐・変換・派生値の計算 | 業務上の名前を付けた `classmethod` |
| 現在時刻・乱数・設定・環境変数 | 呼び出し側が引数で渡す(usecase なら組み立てる側が渡す) |
| ID の採番 | 引数で受け取るか、`default_factory` に閉じる([ddd-modeling-primitives](../ddd-modeling-primitives/SKILL.md)) |
| 外部の形式(CSV / JSON / Django モデル / リクエスト)からの変換 | アダプタ。永続化からの復元はリポジトリ |
| DB・外部 API などの I/O | リポジトリ、アダプタ |
| インスタンスを返さない処理、クラス変数の読み書き | モジュール関数。状態はクラスの外へ |

ID だけ `default_factory` を許すのは、ID の値が振る舞いを変えないから。現在時刻は判定の結果を変えるので、
`default_factory` にも入れない。

### classmethod は純粋な生成だけ

`classmethod` にしてよいのは、次の 3 つを満たすものだけ。

- そのクラスのインスタンスを返す。
- 結果が引数だけで決まる(I/O・現在時刻・クラス変数を読まない)。
- 入力の形式ではなく、業務上の意味で名前が付いている(`Order.place`、`Money.zero`。`from_csv` ではない)。

インスタンスを持たない `classmethod` は、I/O や変換を持ち込みやすい置き場になる。
`Order.load(order_id)` や `Order.from_request(request)` を見たら、取得をリポジトリへ、変換をアダプタへ出す。

---

## 3. コンストラクタに検証以外の分岐を書かない

**見分け方: `__post_init__` の `if` が `raise` で終わるなら検証。代入で終わるなら、値を決めている。**

```python
# NG: コンストラクタが status と shipping_fee を決めている
@dataclass(kw_only=True)
class Order:
    lines: list[OrderLine]
    status: str = ""
    shipping_fee: int = 0

    def __post_init__(self) -> None:
        if not self.lines:
            raise ValueError("明細が空")          # 検証。ここに置いてよい
        if any(line.is_preorder for line in self.lines):
            self.status = "preorder"              # ここから下は値を決めている
        else:
            self.status = "placed"
        subtotal = sum(line.subtotal for line in self.lines)
        self.shipping_fee = 0 if subtotal >= 5000 else 500
```

- **読む**: 渡した値とできあがった値が違う。`status` と `shipping_fee` を知るには分岐を 2 本読む。
- **テスト**: 「送料 500 円の注文」を作るには、小計が 5,000 円未満になる明細を組み立てるしかない。
- **使う**: シグネチャに `shipping_fee` があるのに、渡した値は上書きされる。シグネチャが嘘をついている。
  リポジトリから復元するときも上書きされ、保存した送料と読み戻した送料がずれる。

```python
# OK: コンストラクタは検証と保持だけ。決める処理は名前の付いた生成へ
@dataclass(frozen=True, kw_only=True)
class Order:
    lines: tuple[OrderLine, ...]
    status: OrderStatus
    shipping_fee: Money

    def __post_init__(self) -> None:
        if not self.lines:
            raise ValueError("明細が空")

    @classmethod
    def place(cls, *, lines: tuple[OrderLine, ...]) -> "Order":
        """注文する。状態と送料はここで決まる。"""
        preorder = any(line.is_preorder for line in lines)
        return cls(
            lines=lines,
            status=OrderStatus.PREORDER if preorder else OrderStatus.PLACED,
            shipping_fee=ShippingFee.for_subtotal(Money.sum(line.subtotal for line in lines)),
        )
```

- 復元はコンストラクタを直接呼ぶ。保存した値がそのまま戻る。
- `__post_init__` で `object.__setattr__` を使っているなら、ほぼこのスメル。
- 正規化(前後の空白を落とす、小文字に揃える)も値を変える処理。生成側で済ませ、
  コンストラクタでは正規化済みかを検証する。

---

## 4. 外部を読まない

現在時刻・乱数・設定・環境変数・I/O は、シグネチャに出ない入力。**引数で受け取る。**

```python
# NG: Coupon の判定結果が、今日の日付と設定で変わる
def is_usable(self) -> bool:
    return date.today() <= self.expires_on and self.code not in settings.SUSPENDED_COUPONS

# OK: 入力をすべて引数に出す
def is_usable(self, *, today: date, suspended: frozenset[CouponCode]) -> bool:
    return today <= self.expires_on and self.code not in suspended
```

- **テスト**: NG では日付の固定と設定の差し替えが要る。OK では引数を渡すだけ。
- **読む**: NG では、呼ぶ側から見て何が結果を変えるのか分からない。

ドメインの外でも同じ。usecase がコンストラクタで設定を読むと、組み立てる側から依存が見えない。

```python
# NG
class IssueInvoice:
    def __init__(self, invoices: InvoiceRepository) -> None:
        self._invoices = invoices
        self._tax_rate = TaxRate(settings.TAX_RATE)     # 隠れた入力

# OK: 組み立てる側が渡す
class IssueInvoice:
    def __init__(self, invoices: InvoiceRepository, tax_rate: TaxRate) -> None:
        self._invoices = invoices
        self._tax_rate = tax_rate
```

---

## 5. 「まだ」の None と二段階初期化を作らない

`None` には 3 つの意味が混ざる。**使ってよいのは「無い」だけ。**

| 意味 | 例 | 扱い |
| --- | --- | --- |
| **無い**(業務上の意味がある) | 無期限の `end`、任意項目の `note` | 使ってよい |
| **まだ**(後で埋める) | 発送したら入る `tracking_number` | 使わない。値が揃ってから構築するか、状態ごとに型を分ける |
| **分からない**(取れなかった、計算前) | 外部 API から取れなかった値 | 使わない。取れなかったことを境界で扱う([operation-result-design](../operation-result-design/SKILL.md)) |

```python
# NG: 発送前と発送後が 1 つの型に同居している。状態のフィールドも、対応の検証も無い
@dataclass(kw_only=True)
class Shipment:
    order_id: OrderId
    tracking_number: str | None = None   # 発送したら埋める
    carrier: str | None = None           # 発送したら埋める

# OK: 発送済みだけを表す。追跡番号は必ずある。発送前は Order の状態で表す
@dataclass(frozen=True, kw_only=True)
class Shipment:
    order_id: OrderId
    tracking_number: TrackingNumber
    carrier: Carrier
```

- **使う**: NG では `tracking_number` を使う箇所すべてに `None` チェックが要る。その数を数えて示す。
- **読む**: `None` が「まだ」なのか「無い」なのか、型からは分からない。代入している箇所を探して読む。
- **テスト**: 片方だけ埋まった `Shipment` を作れてしまう。あり得ない組み合わせまでテストの対象になる。

**二段階初期化も同じスメル。** `X()` のあとに `setup()` / `load()` / `init()` を呼ばないと使えないなら、
準備前のオブジェクトが観測できる。構築に要る値は、コンストラクタで受け取る。

**状態で意味が決まる `None` は「無い」に入る。** 状態を表すフィールドがあり、`__post_init__` で状態と
`None` の対応を検証しているなら、その `None` は「まだ」ではなく「その状態では無い」。

```python
@dataclass(frozen=True, kw_only=True)
class Application:
    status: ApplicationStatus
    approved_at: datetime | None   # 承認済みのときだけある

    def __post_init__(self) -> None:
        if (self.status is ApplicationStatus.APPROVED) != (self.approved_at is not None):
            raise ValueError("approved_at は承認済みのときだけある")
```

こうした `None` が 1〜2 個ならこのままでよい。状態ごとの付随データが 3 個以上になったら、型を分ける
([ddd-state-transition](../ddd-state-transition/SKILL.md))。

---

## 6. プライベートメソッドは 2 段階で見る

**1. `self` を暗黙に読み書きしているなら、入力と出力を引数と戻り値に出す。**

```python
# NG: 前のメソッドが self に書いた値を、次のメソッドが読む
def build(self) -> Invoice:
    self._apply_discount()
    self._calc_tax()
    return Invoice(total=self._total, tax=self._tax)

def _calc_tax(self) -> None:
    self._tax = self._total * self._rate   # _apply_discount を先に呼んだかで結果が変わる

# OK: 何から何を作るかが、シグネチャに出ている
def build(self) -> Invoice:
    total = self.subtotal - self.discount
    return Invoice(total=total, tax=self.tax_rate.tax_on(total))
```

- **読む**: NG では、呼ぶ順序がどこにも書かれていない。`_calc_tax` を読むには、どのメソッドが `self._total` に書くかを探す。
- **テスト**: NG で `_calc_tax` だけを試すには、`self._total` が埋まった状態を作るしかない。

**2. テストしたくなるもの、他のクラスからも欲しくなるものは、別の概念として切り出す。**
「private だからテストできない」は、テストの問題ではない。名前の付いていない概念がクラスの中に隠れているサイン。
切り出し先は、値オブジェクトのメソッド(上の `TaxRate.tax_on`)かモジュール関数。

引数だけで決まり、そのクラスの中でしか意味を持たない小さなプライベートメソッドは、そのままでよい。

---

## 7. その他の崩れ方

ここでは見分け方だけを書く。直し方は [ddd-supple-design](../ddd-supple-design/SKILL.md)。

- `self` を書き換えるメソッドや setter → `frozen=True` にして、新しいインスタンスを返す(ddd-supple-design の「副作用のない関数」)。
- `list` / `dict` のフィールド → `tuple` / `frozenset`。frozen でも中身は書き換えられる(同じ節)。
- フラグ引数で振る舞いが変わる → 2 つの概念が同居している(ddd-supple-design の「概念の輪郭」)。

---

## 8. 純粋にすると、モデルが見えてくる

不純な部分を外に出すと、出したものに名前が要る。名前が付いたものが、値オブジェクトや業務の概念になる。

| 出したもの | 付いた名前 |
| --- | --- |
| コンストラクタの送料の分岐 | `ShippingFee.for_subtotal` |
| `self._total` を経由した税の計算 | `TaxRate.tax_on` |
| 「発送したら埋める」`None` | `Shipment` という型 |

モデリングを先に教えるより、「フィールドと引数を見れば分かるか」を問い続けるほうが同じところに着く。
出したものに業務の言葉で名前を付けるところからは [ddd-modeling-discovery](../ddd-modeling-discovery/SKILL.md)。

---

## アンチパターン

| アンチパターン | 今のコスト |
| --- | --- |
| `__post_init__` の `if` が代入で終わる | 渡した値が捨てられる。復元で値がずれる |
| `__post_init__` で `object.__setattr__` を使う | 同上 |
| メソッドの中で `date.today()` / `settings` を読む | テストに日付の固定や設定の差し替えが要る |
| `default_factory` で現在時刻を入れる | 同上。結果が構築した時刻で変わる |
| 「後で埋める」`None` フィールド | 使う側すべてに `None` チェックが要る |
| 構築後に `setup()` / `load()` を呼ぶ | 準備前のオブジェクトが観測できる |
| プライベートメソッドが `self` に書き、別のメソッドが読む | 呼ぶ順序が隠れる |
| 「private だからテストできない」 | 概念がクラスの中に隠れている |
| `classmethod` で I/O をする(`Order.load`) | テストに DB が要る |
| `classmethod` で外部の形式から変換する(`from_request`) | 外の形式が変わるたびに、このクラスを直す |
| 「将来困る」で説明する | 相手に将来が見えなければ伝わらない |

---

## ルール(チェックリスト)

- [ ] `__post_init__` の `if` は `raise` で終わる。代入で終わる分岐が無い
- [ ] コンストラクタに渡した値が、そのままフィールドの値になる
- [ ] コンストラクタもメソッドも、現在時刻・乱数・設定・環境変数・I/O を読まない。要るなら引数で受け取る
- [ ] `None` は「無い」が業務上の意味を持つときだけ。「まだ」「分からない」に使っていない。状態で決まる `None` は、状態との対応を `__post_init__` で検証している
- [ ] 構築後に呼ばないと使えないメソッド(`setup` / `load` / `init`)が無い
- [ ] プライベートメソッドが `self` に書き、別のメソッドがそれを読む形になっていない
- [ ] テストしたいプライベートメソッドは、値オブジェクトかモジュール関数に出した
- [ ] `classmethod` はインスタンスを返し、引数だけで決まり、業務上の名前を持つ
- [ ] 指摘に、箇所・依存・今のコスト(数つき)・行き先を書いた
