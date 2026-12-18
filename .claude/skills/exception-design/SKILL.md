---
name: exception-design
description: 例外を使うと決めた後の設計指針。例外クラスをどう作るか決めるとき、ValueError だけで足りなくなったとき、リポジトリや外部 API クライアントが失敗をどの型で伝えるか決めるとき、エラー型をどこに置くか迷うとき、エラーコードを API で返したいとき、エラーコードやログレベルを例外に持たせるか迷うとき、エラーコードの付け忘れを型で止めたいとき、例外メッセージをそのまま画面に出していいか迷うとき、同じエラーが何度もログに出るときに使う。例外にするか値で返すかは operation-result-design、API のエラー形式は http-error-response を使う。
---

# 例外設計 (Exception Design)

例外を使うと決めた後に、どう作るか。そもそも例外にすべきか(業務上ありふれた否定的結果は
例外にしない)は [operation-result-design](../operation-result-design/SKILL.md)。

HTTP への変換方針は [ddd-application-layer](../ddd-application-layer/SKILL.md) 第 6 節、変換後の
レスポンス本体の形式は [http-error-response](../http-error-response/SKILL.md)、API へ出すときに
従う標準と規格の現行版の確かめ方は [standards-compliance](../standards-compliance/SKILL.md)。

> 他の DDD スキルのコード例は、簡潔さのため `raise ValueError(...)` と書いている。実プロジェクト
> では、以下の階層に置き換える。意味は同じ(不変条件の違反)で、型が具体的になる。

## 1. 標準例外だけでは足りなくなる点

`ValueError` を投げるだけでは、次ができない。

- 呼び出し側が種類で分岐する(「残高不足」と「口座凍結」が同じ型になる)。
- エラーコードを返す(クライアントが文言に依存して分岐することになる)。
- 一括変換する(ライブラリが投げる無関係な `ValueError` と区別がつかない)。

このどれか 1 つが必要になったときに、独自例外へ切り替える。それまでは標準例外でよい。

## 2. 基底クラスと階層

```python
class DomainErrorCode(StrEnum):
    DOMAIN_ERROR = "domain_error"
    INVARIANT_VIOLATION = "invariant_violation"
    INSUFFICIENT_BALANCE = "insufficient_balance"


class DomainError(Exception):
    """すべてのドメイン例外の基底。ドメイン層は stdlib のみなので Exception を継承する。"""

    code: ClassVar[DomainErrorCode] = DomainErrorCode.DOMAIN_ERROR  # この型自身のコード

    def __init_subclass__(cls, *, code: DomainErrorCode, **kwargs: object) -> None:
        super().__init_subclass__(**kwargs)
        cls.code = code


class InvariantViolation(DomainError, code=DomainErrorCode.INVARIANT_VIOLATION):
    """不変条件の違反。構築時・遷移時に送出する。"""


class InsufficientBalance(InvariantViolation, code=DomainErrorCode.INSUFFICIENT_BALANCE):
    def __init__(self, *, required: Money, available: Money) -> None:
        super().__init__(f"残高不足: 必要 {required}, 残高 {available}")
        self.required = required
        self.available = available
```

- **基底は `ValueError` ではなく `Exception` を直接継承する。** `ValueError` を継承すると、
  ライブラリが投げる無関係な `ValueError` と区別できず、一括変換で巻き込む。
- 階層は `DomainError` → 分類 → 個別 の 2〜3 段まで。深くすると、どこで捕まえるべきか
  分からなくなる。
- 例外の種類は、呼び出し側が分岐する単位で作る。メッセージを変えたいだけなら、型を増やさず
  引数で渡す。
- ドメイン層は stdlib のみなので、基底も自前で定義する
  ([ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md))。
- **`code` はサブクラスに継承させず、すべての型に自分で渡させる。** 親のコードを黙って
  受け継ぐと、付け忘れた型が汎用のコードを外に出し、後で個別のコードを付けたときに公開済みの
  コードが変わる(第 4 節)。分類の基底も直接送出されるので、自分のコードを持つ。
- `code` の型は `StrEnum` にする。公開するコードの一覧が 1 か所に揃い、`str` として第 5 節の
  対応表を引ける(`StrEnum` は Python 3.11 以降)。列挙は例外と同じファイルに置く(第 3 節の表)。
  コンテキストが複数あるなら列挙もコンテキストごとに分け、共有する根の基底は `code` を
  `StrEnum` で受ける。全コンテキストのコードを 1 つの列挙に集めると、共有カーネルが育つ
  ([ddd-bounded-context](../ddd-bounded-context/SKILL.md) 第 4 節)。

### `code` の付け忘れは `__init_subclass__` で止める

上の形は、`code` を渡し忘れた型を、mypy と pyright はクラス定義の行で、実行時は import の
時点で止める。次の形は、どこかで付け忘れを素通しするので使わない。

| 形 | 素通しするところ |
| --- | --- |
| 基底にデフォルト値を置き、サブクラスで上書きする | 付け忘れた型が、基底のコードを黙って出す |
| 基底に `code: ClassVar[...]` と宣言だけ書く | 型検査器は止めない。境界で読んだ時点で `AttributeError` |
| `ABC` の抽象プロパティを、サブクラスはクラス属性で実装する | pyright が、正しく実装したサブクラスまでエラーにする(mypy は通す) |
| `ABC` の抽象プロパティを、サブクラスも `@property` で実装する | 型検査器が止めるのは型を直接生成する箇所だけで、`type[...]` 経由の生成は止めない |

`ABC` の 2 つの形は、実行時には止まらない。例外の生成は `BaseException.__new__` を通り、
抽象メンバーの検査を経ないため。

## 3. 層ごとに例外を分ける

どの層で起きたかで、扱いが変わる。

| 層 | 基底 | 意味 | 典型 |
| --- | --- | --- | --- |
| ドメイン | `DomainError` | 業務ルールの違反 | 不変条件違反、不正な遷移 |
| アプリケーション | `ApplicationError` | アプリの都合 | 見つからない、認可失敗、競合 |
| インフラ | 素の例外か `InfrastructureError` | 技術的失敗 | 接続断、タイムアウト |

```python
# usecases/exceptions.py
class ApplicationErrorCode(StrEnum):
    APPLICATION_ERROR = "application_error"
    ORDER_NOT_FOUND = "order_not_found"


class ApplicationError(Exception):
    code: ClassVar[ApplicationErrorCode] = ApplicationErrorCode.APPLICATION_ERROR
    # __init_subclass__ は DomainError と同じ


class OrderNotFound(ApplicationError, code=ApplicationErrorCode.ORDER_NOT_FOUND):
    pass
```

- 「見つからない」はドメイン例外にしない。集約が存在しないのは業務ルールの違反ではなく、
  アプリケーションの都合([ddd-application-layer](../ddd-application-layer/SKILL.md))。
- インフラの例外はドメインまで漏らさず、リポジトリ実装で捕まえて意味のある例外に翻訳する
  (第 6 節)。
- 層ごとに基底が分かれていると、exception handler で一括変換できる。

### ポート専用のエラーは、ポートと同じ位置に置く

インフラ起因の例外は、原則 `InfrastructureError` でラップする。アプリケーション層が分岐に
使うもの(ファイル未発見、楽観ロックの競合など)だけ、専用の型を設けて投げる。作る単位は
第 2 節と同じで、呼び出し側が分岐するかどうか。

専用型は、それを投げるポート(抽象)が定義されている位置に置く。抽象を読めば、呼び出し側が
捕まえるべき型が分かるようにするため。ポートの設計は [adapter-design](../adapter-design/SKILL.md)。

| ポートの位置 | 専用エラー型の位置 |
| --- | --- |
| `usecases/ports.py` | `usecases/exceptions.py` |
| `<module>/domain/ports.py` | `<module>/domain/exceptions.py` |

インフラ実装は、ポートより内側の汎用エラー型(`DomainError` など)を自分で構築して投げない。
業務ルールに違反したかを判断できるのはドメインだけで、インフラはそれを知らない。ただし、
「このポートは `XxxError` を送出する」と抽象の側に契約として書いてあるなら、実装はそれに
従って構築してよい。

## 4. 例外に情報を持たせる

| 持たせるもの | 用途 |
| --- | --- |
| `code`(機械可読の識別子) | クライアントの分岐、i18n のキー、ログの集計 |
| コンテキスト(必要値・現在値・対象 id) | 原因調査、ユーザーへの説明 |
| メッセージ | 開発者向けの説明(第 5 節) |

- 呼び出し側は `e.code` で分岐し、メッセージの文字列では分岐しない。文言を変えた瞬間に壊れる。
- `code` は、一度クライアントに出したら公開契約なので変えない
  ([ddd-domain-events](../ddd-domain-events/SKILL.md) のイベントと同じ扱い)。
- コンテキストは属性で持ち、`str(e)` をパースさせない。
- 例外はログにもレスポンスにも出るので、秘密情報を入れない。

### 境界が読む値は、何に合わせて変わるかで置き場所を分ける

例外ハンドラなどの境界が例外ごとに読む値は、例外に持たせるか境界で引くかを、その値を
変えさせる人で決める([solid-principles](../solid-principles/SKILL.md) の単一責任)。

| 値 | 置き場所 | 何に合わせて変わるか |
| --- | --- | --- |
| `code` | 例外(第 2 節) | 例外の意味。公開契約として例外と一緒に決まる |
| 再試行の可否 | 例外の分類の基底(型) | 失敗の性質。呼び出し側は `except` で分岐する([operation-result-design](../operation-result-design/SKILL.md) 第 5 節) |
| HTTP ステータス | 境界の対応表(第 7 節) | HTTP での届け方 |
| ログの重さ | 境界(第 8 節) | アラートの運用 |

- 境界に置いた値をコードごとに変えるときは、境界でコードを `match` で列挙し、最後の
  `case _:` に `assert_never(code)` を置く。コードを足して境界を直し忘れると、mypy も
  pyright も止める。例外に持たせなくても、付け忘れは静的に止められる。
- コンテキストが複数あり、1 つのハンドラで受けるときは、網羅をコンテキストごとの関数で取る。
  ハンドラがどのコンテキストの関数へ振り分けるかは、型検査では網羅されない(根の基底の `code`
  は `StrEnum` で、各コンテキストの列挙の和に閉じられない)。振り分けに漏れたコードは層の既定
  (第 8 節)に落とし、警告を出して気付けるようにする。
- ログの重さには標準ライブラリ `logging` のレベル(`logging.WARNING` など)を使う。
  `logger.log()` にそのまま渡せ、値の集合を新しく決めずに済む。

## 5. メッセージの向き先を分ける

例外のメッセージは開発者向けで、そのままユーザーに出さない。内部構造が漏れ、日本語としても
読めない(`Money(amount=Decimal('1000'), ...)` のような表記になる)。ユーザー向けの文言は、
インターフェース層で `code` から引く。

```python
# interfaces/error_messages.py
USER_MESSAGES = {
    "insufficient_balance": "残高が不足しています。入金してからお試しください。",
    "order_not_found": "指定された注文が見つかりません。",
}
```

- i18n はインターフェース層で行い、ドメイン層では行わない。
- `code` が未登録なら汎用の文言にフォールバックし、ログに警告を出す。未登録に気付ける
  ようにする。

## 6. 原因を失わない (`raise from`)

- 例外を翻訳するときは `raise OrderNotFound(order_id) from e` のように元の例外を繋ぐ。
  付けないと、スタックトレースで因果が読めない。
- 原因を意図的に隠すときだけ `from None` を書く。
- `except Exception: pass` で握り潰さない。不変条件の違反をなかったことにする。

## 7. 変換は 1 か所

usecase ごとに try/except を書かず、exception handler の 1 か所で変換する。

```python
# interfaces/exception_handler.py  (DRF の custom exception handler)
_STATUS = {
    DomainError: 422,
    ApplicationError: 404,      # サブクラスごとに上書き
    PermissionDenied: 403,
    ConflictError: 409,
}
```

- 層の基底クラスで拾い、必要なものだけ個別に上書きする。
- 未知の例外は 500 にして落とす。握り潰して 200 を返さない。
- リトライの可否も返すと、呼び出し側が判断できる。分類は
  [operation-result-design](../operation-result-design/SKILL.md) 第 5 節。

## 8. ログは境界で 1 回だけ

**例外ログは、境界(例外ハンドラ)で 1 回だけ出す。** 各層で `logger.exception()` を呼ぶと、
1 つの失敗が何度もログに出て、どれが根本原因か分からなくなる。

| どこ | ログ | 理由 |
| --- | --- | --- |
| ドメイン層 | 出さない | ログは技術的関心。stdlib のみの原則にも反する |
| usecase | 原則出さない | 例外を投げて外へ伝える |
| 例外ハンドラ(境界) | ここで 1 回 | 全体像が揃う唯一の場所 |
| 再送・リトライの断念時 | 出す | ここで失敗が確定する |

- 捕まえて再送出するときはログを出さない。上流で出る。
- 握り潰すときだけは、理由つきでログを出す。
- ドメイン例外(業務ルールの違反)は `warning`、技術的失敗は `error` を目安にする。業務的に
  正常な失敗を `error` で出すと、アラートが鳴り続けて本当の障害が埋もれる。コードごとに
  変えるときは、第 4 節のとおり境界でコードを列挙して引く。

## チェックリスト

- [ ] そもそも例外にすべきかを確かめ、独自例外にする理由(分岐 / エラーコード / 一括変換)がある
- [ ] 基底が `Exception` を直接継承し、階層が 2〜3 段で、種類が呼び出し側の分岐の単位
- [ ] 層ごとに基底が分かれ、「見つからない」がドメイン例外になっていない
- [ ] インフラ起因の例外を原則ラップし、専用型はポートと同じ位置にある
- [ ] インフラ実装が、ポート契約にない内側のエラー型を自分で構築していない
- [ ] すべての型が自分の `code` を `__init_subclass__` で渡し、継承やデフォルト値で埋めていない
- [ ] `code` とコンテキストの属性を持ち、メッセージ文字列で分岐していない。秘密情報がない
- [ ] 境界が読む値(再試行の可否・HTTP ステータス・ログの重さ)の置き場所を、何に合わせて変わるかで分けた
- [ ] ユーザー向けの文言を `code` から引いている
- [ ] 翻訳時に `raise ... from e` で原因を保持している
- [ ] 変換が exception handler の 1 か所に集約され、未知の例外は 500 で落としている
- [ ] ログが境界で 1 回で、業務ルール違反は `warning` で出している
