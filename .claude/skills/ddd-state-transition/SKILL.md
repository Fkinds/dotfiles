---
name: ddd-state-transition
description: ドメインオブジェクトの状態と遷移の設計指針(bool フラグを状態に畳む、許可された遷移だけを定義する)。ステータスやフラグが増えてきたとき、あり得ない状態の組み合わせが作れてしまうとき、状態によって使わないフィールドが増えたとき、ライフサイクルの長いモデルを設計するときに使う。複数のトランザクションにまたがる業務プロセスの進行は ddd-long-running-process を使う。
---

# DDD: 状態と遷移 (State & Transition)

ありうる状態と、どこからどこへ行けるかを、型とコードで固定する。
[ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md) 第 5 節の
「妥当な範囲だけを型で表す」を、ライフサイクルに広げたもの。TypeScript では `Enum` を文字列リテラルの
ユニオンにし、遷移表と網羅の検査を [typescript-type-design](../typescript-type-design/SKILL.md)
第 5 節の形で書く。

複数の集約・複数日にまたがるプロセスの調整は
[ddd-long-running-process](../ddd-long-running-process/SKILL.md)、
状態が変わった事実を外へ伝えるのは
[ddd-domain-events](../ddd-domain-events/SKILL.md)。
処理の受理と業務結果を別の軸として持つ設計は
[operation-result-design](../operation-result-design/SKILL.md)。

## 1. bool フラグを畳む

フラグが 2 つ以上あったら、`Enum` で表すべき状態が隠れていないかを疑う。

| 種類 | 例 | 扱い |
| --- | --- | --- |
| 互いに排他(同時に真にならない) | draft / submitted / approved | `Enum` に畳む |
| 独立して立つ | `is_locked`(どの状態でも起きうる) | フラグのまま、または別の軸の `Enum` |
| 導出できる | `is_editable` = `status is DRAFT` | 保存せず `@property` で計算する |

導出できるフラグを保存すると、状態と食い違ったときにどちらが正か分からなくなる。

## 2. 許可された遷移だけを定義する

遷移表をドメイン層に置き、終端状態は空集合で明示する。usecase や serializer に遷移の判定を散らさない。

```python
_ALLOWED: dict[ApplicationStatus, frozenset[ApplicationStatus]] = {
    ApplicationStatus.DRAFT:     frozenset({ApplicationStatus.SUBMITTED,
                                            ApplicationStatus.CANCELLED}),
    ApplicationStatus.SUBMITTED: frozenset({ApplicationStatus.APPROVED,
                                            ApplicationStatus.REJECTED,
                                            ApplicationStatus.CANCELLED}),
    ApplicationStatus.APPROVED:  frozenset(),   # 終端
    ApplicationStatus.REJECTED:  frozenset(),   # 終端
    ApplicationStatus.CANCELLED: frozenset(),   # 終端
}


def can_transition_to(self, to: ApplicationStatus) -> bool:
    return to in _ALLOWED[self.status]
```

表が読みにくいほど大きくなったら、状態が多すぎるか、2 つの軸が混ざっている(第 4 節)。

## 3. 遷移は「意図を表すメソッド」で起こす

`status` を外から代入させず、業務の言葉のメソッド(`approve` / `reject` / `withdraw`)で
遷移させる。代入できると遷移表が迂回される。`set_status` / `change_state` は業務の言葉ではない。

```python
def approve(self, *, approved_by: UserId, at: datetime) -> "Application":
    self._assert_can_transition_to(ApplicationStatus.APPROVED)
    # 遷移固有の事前条件(遷移表だけでは表せないもの)
    if self.reviewer_id == approved_by:
        raise ValueError("申請者は自分で承認できない")
    return replace(
        self,
        status=ApplicationStatus.APPROVED,
        approved_at=at,
        events=(*self.events, ApplicationApproved(application_id=self.id)),
    )
```

- 遷移表で経路を、メソッドで遷移固有の条件を守る。2 段で守る。
- frozen なので新しいインスタンスを返す。
- 遷移した事実をイベントとして積む([ddd-domain-events](../ddd-domain-events/SKILL.md))。

## 4. 状態ごとにデータが違うとき

「承認済みのときだけ `approved_at` がある」ようなデータを全部 `| None` で持つと、どの状態で
何が入っているかが型から消える。

| 状況 | 対処 |
| --- | --- |
| `None` フィールドが 1〜2 個 | そのままでよい。状態との対応は `__post_init__` で検証する([class-purity](../class-purity/SKILL.md)) |
| 状態ごとの付随データが 3 個以上 | 状態を値オブジェクトにして、データを一緒に持たせる |
| 状態ごとに振る舞いが違う | 状態ごとに別の型(State パターン) |

```python
# 状態に付随データを持たせる
@dataclass(frozen=True, kw_only=True)
class Approved(ValueObject):
    approved_at: datetime
    approved_by: UserId


@dataclass(frozen=True, kw_only=True)
class Rejected(ValueObject):
    rejected_at: datetime
    reason: RejectionReason


ApplicationState = Draft | Submitted | Approved | Rejected | Cancelled
```

`match` で網羅的に分岐でき、状態を足したときに分岐の漏れが見つかる。

**既定は `Enum` にする。** 型を分けるのは、付随データか振る舞いが実際に違うときだけ。
状態が 5 個あるだけで型を 5 個作っても、読む量が増えるだけで何も守れない。

### 2 つの軸が混ざっていないか

`SUBMITTED_AND_LOCKED` のような複合状態が出てきたら、独立した 2 つの軸が 1 つの `Enum` に
押し込まれている。状態数が掛け算で増える前に、別のフィールドに分ける。

```python
status: ApplicationStatus     # 申請の進行
lock: LockState               # 編集ロック(進行とは独立)
```

## 5. 現在状態と履歴

- 現在状態はフィールドとして持つ。履歴から毎回計算するのはイベントソーシングで、採用して
  いないなら過剰。
- 「いつ誰が承認したか」が業務の関心なら、履歴を別に記録する(状態遷移ログ / ドメイン
  イベントの永続化)。集約に溜めると、伸び続けるコレクションで集約が肥大する
  ([ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md))。
  別テーブル + 読み取りモデルで出す。
- 直前の状態が遷移の判断に要るなら、`previous_status` のようにフィールドで持つ。履歴を引きに行かない。

## 6. 永続化と後方互換

- DB には `Enum` の `value`(文字列)を保存する。`name` や連番に依存すると、並び順の変更で
  データが壊れる。
- 復元時に未知の値で `ApplicationStatus(value)` が `ValueError` を出すのは正しい挙動
  ([ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md))。
- 状態を削除・改名するときは、データ移行の migration とセットにする。`Enum` から消すだけでは
  既存行が読めなくなる。
- `Enum` を単一の正とし、Django の `choices` はそこから生成する。

```python
class ApplicationModel(models.Model):
    status = models.CharField(
        max_length=20,
        choices=[(s.value, s.name) for s in ApplicationStatus],  # Enum から生成
    )
```

## 7. 遷移のテスト

遷移表から、有効な遷移と無効な遷移をすべて生成してテストする。

```python
@pytest.mark.parametrize(
    ("frm", "to"),
    [(f, t) for f, tos in _ALLOWED.items() for t in tos],
)
def test_許可された遷移は成功する(frm, to) -> None:
    an_application(status=frm)._assert_can_transition_to(to)   # 例外が出ない


@pytest.mark.parametrize(
    ("frm", "to"),
    [(f, t) for f in ApplicationStatus for t in ApplicationStatus
     if t not in _ALLOWED[f]],
)
def test_許可されない遷移は失敗する(frm, to) -> None:
    with pytest.raises(ValueError):
        an_application(status=frm)._assert_can_transition_to(to)
```

- これは状態遷移テストの全遷移カバレッジに当たる。カバレッジ基準の段階と、遷移の並びを
  生成して試す方法は [test-design-techniques](../test-design-techniques/SKILL.md) 第 5 節。
- **禁止されている遷移を必ずテストする。** 許可された遷移は実装の中で自然に通るが、禁止の
  漏れはテストしないと見つからない。
- 表から生成しているので、状態を足すとテストも自動で増える。
- 遷移固有の条件(「申請者は自分で承認できない」)は個別にテストする。
- 詳細は [ddd-testing-strategy](../ddd-testing-strategy/SKILL.md)。

## チェックリスト

- [ ] 排他的なフラグを `Enum` に畳み、導出できるフラグを保存していない
- [ ] 遷移表をドメイン層に持ち、終端状態を明示した
- [ ] 遷移は業務の言葉のメソッドで起こし、`status` を外から代入できない
- [ ] 遷移表(経路)と遷移固有の事前条件の 2 段で守っている
- [ ] 状態ごとのデータか振る舞いが違う場合だけ型を分けた(既定は `Enum`)
- [ ] 独立した軸を別フィールドに分けた
- [ ] 現在状態をフィールドで持ち、履歴が要るなら集約の外に記録している
- [ ] DB には `Enum` の値(文字列)を保存し、`choices` を `Enum` から生成している
- [ ] 禁止されている遷移を、遷移表から生成したテストで検証している
