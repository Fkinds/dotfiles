---
name: ddd-modeling-primitives
description: 実務で必ず踏む題材(金額・時間・識別子・数量と単位)のモデリング指針。金額や日時をドメインに持たせるとき、丸め・端数・通貨の扱いを決めるとき、タイムゾーンや期間の重なり・境界で悩むとき、ID をいつ誰が採番するか(UUID か連番か)決めるとき、単位の取り違えを防ぎたいときに使う。日時や通貨の表記形式そのものは standards-compliance を使う。
---

# DDD: 実務のモデリング題材 (Money / Time / Identity / Quantity)

金額・時間・識別子・数量を、このリポジトリでどう値オブジェクトにするか。前提は
[ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md)(frozen な
値オブジェクト、構築時バリデーション)で、Python 標準ライブラリ(`Decimal` / `datetime` /
`uuid` / `enum`)だけを使う。

通貨コード(ISO 4217)・日時(RFC 3339 / IANA tz)・UUID(RFC 9562)など、外とやり取りする
形式が従う標準は [standards-compliance](../standards-compliance/SKILL.md)。

## 1. 金額 (Money)

金額は `Decimal` と通貨の組で持ち、通貨ごとの小数桁(ISO 4217 の minor unit)を通貨に持たせる。

```python
from dataclasses import dataclass
from decimal import Decimal, ROUND_HALF_UP
from enum import Enum


class Currency(Enum):
    JPY = ("JPY", 0)   # 円は小数部なし
    USD = ("USD", 2)

    def __init__(self, code: str, exponent: int) -> None:
        self.code = code
        self.exponent = exponent


@dataclass(frozen=True, kw_only=True)
class Money(ValueObject):
    amount: Decimal
    currency: Currency

    def __post_init__(self) -> None:
        if self.amount != self.amount.quantize(Decimal(1).scaleb(-self.currency.exponent)):
            raise ValueError(f"{self.currency.code} に対して精度が細かすぎる: {self.amount}")

    def add(self, other: "Money") -> "Money":
        self._assert_same_currency(other)
        return Money(amount=self.amount + other.amount, currency=self.currency)

    def _assert_same_currency(self, other: "Money") -> None:
        if self.currency is not other.currency:
            raise ValueError("通貨が異なる金額は演算できない")
```

- 裸の `Decimal` を金額として回さない。異なる通貨が黙って足される。
- 異なる通貨の演算は例外にする。換算は為替レートの値オブジェクト(`ExchangeRate.convert`)に置き、
  レートは usecase が取得して渡す([ddd-domain-service-specification](../ddd-domain-service-specification/SKILL.md) 第 2 節)。

### 丸めと配分

- **丸めモードと、途中で丸めるか最後に丸めるかは、業務に確認して決める。** Python の既定は
  `ROUND_HALF_EVEN`(銀行家丸め)で、日本の業務でよくある四捨五入は `ROUND_HALF_UP`。
  税計算と按分は特に、丸める時点で結果が変わる。決めたらモデルに書く。
- 按分は端数の行き先まで決める。余りを誰が持つかは業務ルール。下の実装は端数を先頭から
  配るので、1000 円を 3 人で割ると 334/333/333 になる。

```python
def allocate(self, ratios: tuple[int, ...]) -> tuple["Money", ...]:
    """端数を先頭から1単位ずつ配る。合計は必ず元の金額と一致する。"""
    total_ratio = sum(ratios)
    unit = Decimal(1).scaleb(-self.currency.exponent)
    shares = [
        (self.amount * r / total_ratio).quantize(unit, rounding=ROUND_DOWN)
        for r in ratios
    ]
    remainder = self.amount - sum(shares)
    for i in range(int(remainder / unit)):
        shares[i] += unit
    return tuple(Money(amount=s, currency=self.currency) for s in shares)
```

合計が元に戻ることをテストする。按分のバグはそこにしか出ない。

## 2. 時間 (Time)

- 時点は aware な `datetime` で持ち、naive なものは構築時に弾く。保存と計算は UTC、
  ローカル時刻への変換は表示するインターフェース層で行う。
- 外へ出す日時の文字列は RFC 3339、タイムゾーンは IANA tz database の名前(`Asia/Tokyo`)で持つ
  ([standards-compliance](../standards-compliance/SKILL.md))。
- 現在時刻はドメインの中で取得せず、引数で受け取る(第 5 節)。
- 業務が日で語るもの(契約開始日、締め日)は `date` で持つ。`datetime` で持つと、
  タイムゾーン次第で前日になる。

### 期間 (Period) は境界を明示する

**期間は半開区間 `[start, end)` を既定にし、無期限は `None` で表す。** 隣接する期間が
重ならず、「3 月 31 日まで」は `end = 4 月 1 日` になる。閉区間と混ぜると 1 日ズレのバグが
出るので、どちらの流儀かをコードに書く。`9999-12-31` のような番兵は比較と集計で事故る。

```python
@dataclass(frozen=True, kw_only=True)
class Period(ValueObject):
    """開始を含み、終了を含まない [start, end)。"""

    start: date
    end: date | None          # None = 無期限

    def __post_init__(self) -> None:
        if self.end is not None and self.end <= self.start:
            raise ValueError("終了は開始より後でなければならない")

    def contains(self, d: date) -> bool:
        return self.start <= d and (self.end is None or d < self.end)

    def overlaps(self, other: "Period") -> bool:
        return (self.end is None or other.start < self.end) and \
               (other.end is None or self.start < other.end)
```

重なり判定は呼び出し側で書かず、`overlaps` を使う。

### 営業日・締め

- 営業日計算は、祝日を持つ値オブジェクト(`BusinessCalendar`)のメソッドに置く。祝日カレンダーと
  いう外部の知識は、usecase が取得して渡す([ddd-domain-service-specification](../ddd-domain-service-specification/SKILL.md) 第 2 節)。
- 業務日(business date)と暦日を分ける。締め時刻が朝 5 時のように、日付が変わる時刻が
  0:00 とは限らない。

## 3. 識別子 (Identity)

id は `OrderId(value: uuid.UUID)` のように型で包む。裸の `UUID` や `int` だと、`OrderId` を
期待する箇所に `CustomerId` を渡しても型チェッカが捕まえない。

### 誰がいつ採番するか

**採番はドメイン側(生成時)で行う。DB の連番(AUTO INCREMENT)には頼らない。** 保存するまで
id がないと、`OrderPlaced(order_id=...)` を集約の中で作れない
([ddd-domain-events](../ddd-domain-events/SKILL.md))。これが決め手で、テストも楽になる。

- 索引効率が問題なら UUID v7(時刻順)を使う。版の定義は RFC 9562
  ([standards-compliance](../standards-compliance/SKILL.md))。
- 採番はファクトリの引数で受け取るか、`default_factory` に閉じる。

### 業務上の番号は別物

「注文番号 `ORD-2026-00123`」のような業務が使う番号は、内部 id とは別の概念として持つ。
内部 id は不変で非公開、業務番号は表示され、規則があり、改番されうる。

- 業務番号を主キーにしない。改番があると参照が全部壊れる。
- 業務番号にも値オブジェクトを与え、書式を型で守る。

## 4. 数量と単位

- 数量には単位を持たせる(`kWh` と `MWh`、`個` と `箱`)。異なる単位の演算は例外にするか、
  明示的な変換を経由させる。
- 負を許すかを型で分ける。在庫数は非負、増減は符号ありで、同じ `int` でも別の型にする。

## 5. 4 つに共通する原則

- 現在時刻・採番・乱数は、ドメインの中で取得せず引数で受け取る。取得するとテストできない。
- DB には `Decimal` / `UUID` / `datetime` をそのまま入れ、ドメインでは値オブジェクトで扱う。
  変換はリポジトリ実装の内側
  ([ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md))。
- DB のカラム型を合わせる。金額は `DecimalField`(`FloatField` にしない)、時刻は
  `DateTimeField` + `USE_TZ = True`。ドメインだけ正しくても保存で失われる。

## チェックリスト

- [ ] 金額は `Decimal` + 通貨の値オブジェクト。異なる通貨の演算は例外で、換算は `ExchangeRate` の値オブジェクト
- [ ] 丸めモードと丸めるタイミングを業務に確認した。按分の端数の行き先を決め、合計が一致するテストがある
- [ ] `datetime` はすべて aware。保存と計算は UTC。業務の「日」は `date`
- [ ] 期間は半開区間 `[start, end)` で、無期限は `None`
- [ ] 現在時刻・採番を引数で受け取っている
- [ ] id を型で包み、ドメイン側で採番している。業務番号と内部 id を分けている
- [ ] 数量に単位があり、非負かどうかが型で決まっている
- [ ] DB のカラム型が対応している(`DecimalField`、`USE_TZ = True`)
