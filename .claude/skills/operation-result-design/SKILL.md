---
name: operation-result-design
description: 処理結果とステータスの構造を設計する指針(受理の成否と業務結果を別の軸に分ける、結果型、部分成功)。API のレスポンスやステータスを設計するとき、却下や不許可をエラーとして返すか迷うとき、例外を投げるか値を返すか決めるとき、受理の成否と業務結果が同じステータスに混ざっているときに使う。エラーの JSON 形式は http-error-response、例外クラスの設計は exception-design を使う。
---

# 処理結果とステータスの設計 (Operation Result)

「成功/失敗」を 1 つの軸で表さない。混ぜると、業務上まったく正常な「却下」を呼び出し側が
リトライしたり、障害を業務結果として握り潰したりする。

エンティティの状態と遷移は [ddd-state-transition](../ddd-state-transition/SKILL.md)、usecase での
例外の分類は [ddd-application-layer](../ddd-application-layer/SKILL.md)、プロセス全体の失敗と補償は
[ddd-long-running-process](../ddd-long-running-process/SKILL.md)。

## 1. 2 つの軸を分ける

| 軸 | 問い | 呼び出し側の関心 |
| --- | --- | --- |
| 受理 | 処理する責任を果たせたか | リトライすべきか、作り直すべきか |
| 業務結果 | 処理した結果どうなったか | 業務としてどう扱うか |

```text
「申込を受け付け、審査の結果 却下した」     → 受理: 成功 / 業務結果: 却下
「DB に接続できず、申込を記録できなかった」 → 受理: 失敗 / 業務結果: なし
```

**却下は失敗ではない。** 処理は正しく行われ、結果が否定的だっただけ。失敗として返すと、
呼び出し側は何度やっても却下される要求をリトライする。

判定は「もう一度同じことをして、結果が変わりうるか」で行う。

- 変わりうる(接続断、タイムアウト、競合) → 受理の失敗。リトライできる。
- 変わらない(却下、残高不足、期限切れ、権限なし) → 受理は成功で、業務結果が否定的。

## 2. 業務上妥当な否定的結果を例外にしない

業務の人が「それはよくあることだ」と言う結果は戻り値で返し、「それは起きてはいけない」と
言うものだけを例外にする。ありふれた結果を例外にすると、正常系が例外制御になる。

| 種類 | 表現 | 例 |
| --- | --- | --- |
| 業務として起こりうる結果 | 戻り値 | 却下、残高不足、在庫切れ、対象なし |
| 不変条件の違反(呼び出し側のバグ) | 例外 | 出荷済みを再出荷しようとした |
| 技術的な失敗 | 例外 | DB 接続断、外部 API タイムアウト |

```python
def review(self, application: Application) -> Application:
    if not self._meets_criteria(application):
        return application.reject(reason=RejectionReason.INSUFFICIENT_CREDIT)
    return application.approve()
```

例外にすると決めた場合の型階層・エラーコード・メッセージ・ログは
[exception-design](../exception-design/SKILL.md)。

## 3. 例外か、結果型か

戻り値で返すと決めたあとの形。

```python
# 方式 A(既定): ドメインオブジェクト自身が結果を表す。status を見れば分かる
approved_or_rejected = application.review(...)

# 方式 B: 業務の言葉で名付けた結果型を並べ、match の網羅性で分岐漏れに気付く
@dataclass(frozen=True, kw_only=True)
class Approved:
    application: Application

@dataclass(frozen=True, kw_only=True)
class Rejected:
    application: Application
    reason: RejectionReason

ReviewResult = Approved | Rejected
```

- 既定は方式 A。状態遷移として表せるなら、それで足りる
  ([ddd-state-transition](../ddd-state-transition/SKILL.md))。
- 方式 B は、結果ごとに持つデータが違うとき(却下理由、部分成功の件数)だけ使う。
- **`Result[T, E]` のような汎用型を自作しない。** Python では型チェッカとの相性が悪く、`match`
  も冗長になり、業務の意図も消える。業務の言葉で名付けた型を並べる。
- `None` を「該当なし」と「エラー」の両方に使わない。呼び出し側で区別できない。

## 4. ステータスは軸ごとに別フィールドで持つ

異なる軸を 1 つの `Enum` に詰め込むと、`RECEIVED_APPROVED_NOT_SHIPPED` のように状態が
掛け算で増え、あり得ない組み合わせも作れてしまう。軸ごとにフィールドを分ける。

```python
@dataclass(frozen=True, kw_only=True, eq=False)
class Order(Entity):
    review: ReviewStatus             # 業務判断の軸
    fulfillment: FulfillmentStatus   # 履行の軸
```

- 「一方が変わっても、もう一方は変わらない」なら、独立した軸。
- 軸の間に依存があるなら(「却下された注文は出荷されない」)、フィールドを分けたうえで、
  集約が不変条件として整合を守る。詳細は [ddd-state-transition](../ddd-state-transition/SKILL.md)。

## 5. リトライ可否を呼び出し側に伝える

「失敗しました」だけでは、呼び出し側はリトライすべきか作り直すべきか判断できない。
失敗を 3 つに分けて返す。

| 分類 | 意味 | 呼び出し側の行動 |
| --- | --- | --- |
| 一時的失敗 (retryable) | 再試行で成功しうる | バックオフして再試行 |
| 恒久的失敗 (permanent) | 同じ入力では常に失敗 | 入力を直す。再試行しない |
| 不明 | 結果が確定していない(タイムアウト) | 冪等キーを付けて再試行 |

**タイムアウトを恒久的失敗として扱わない。** 実は処理が成功していることがあり、作り直すと
二重処理になる。外部呼び出しには冪等キーを渡す
([ddd-long-running-process](../ddd-long-running-process/SKILL.md))。受け取る側として冪等キーを
実装するときは [api-reliability](../api-reliability/SKILL.md)。

技術的な失敗を業務結果に丸めない。障害が業務データとして記録され、気付けなくなる。

## 6. HTTP への対応

受理の軸を HTTP ステータスで、業務結果をボディで表す。

```text
受理成功 + 業務結果「承認」  → 200/201 + {"review": "approved"}
受理成功 + 業務結果「却下」  → 200/201 + {"review": "rejected", "reason": "..."}
受理失敗(入力が不正)         → 422
受理失敗(競合)               → 409
受理失敗(権限なし)           → 403
受理失敗(障害)               → 5xx
```

- 却下を 4xx にしない。4xx は「リクエストを直せ」の意味で、却下はリクエストを直しても
  却下される。
- 「作成したが審査は保留」は 201。リソースは作られている。
- 業務ルール上そもそも受け付けられない要求(残高不足の送金など)は 422 でよい。「受け付けたが
  結果が否定的」と「そもそも受け付けない」を区別する。
- 変換は 1 か所(exception handler)に集約する([ddd-application-layer](../ddd-application-layer/SKILL.md))。
- エラー時のボディの形式とステータスの選び分けは [http-error-response](../http-error-response/SKILL.md)、
  RFC 9110 と規格の現行版の確かめ方は [standards-compliance](../standards-compliance/SKILL.md)。

## 7. 部分成功

一括処理は、全部成功か全部失敗とは限らない。どれが失敗したかを返す。

```python
@dataclass(frozen=True, kw_only=True)
class BulkImportResult:
    succeeded: tuple[RowId, ...]
    failed: tuple[tuple[RowId, FailureReason], ...]
```

- 件数だけを返すと、再実行の対象を決められない。
- 全体を成功/失敗の 1 値に丸めるなら、「1 件でも失敗したら失敗」か「全滅なら失敗」かを
  決めて明記する。
- HTTP では 207 か、200 とボディで内訳を返す。

## チェックリスト

- [ ] 受理の成否と業務結果を別の軸に分け、「もう一度やって結果が変わるか」で判定した
- [ ] 業務上ありふれた否定的結果を例外にせず、例外は不変条件の違反と技術的失敗にだけ使っている
- [ ] 結果型は、結果ごとに付随データが違うときだけ使い、汎用 `Result[T, E]` を自作していない
- [ ] ステータスを軸ごとに別フィールドで持ち、軸をまたぐ整合を集約が守っている
- [ ] 失敗を一時的 / 恒久的 / 不明に分け、不明には冪等キーで対応している
- [ ] HTTP では受理がステータス、業務結果がボディで、却下を 4xx にしていない
- [ ] 部分成功で、どれが失敗したかを返している
