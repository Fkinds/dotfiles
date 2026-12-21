---
name: ddd-testing-strategy
description: DDD の層ごとのテスト方針(ドメインは入出力だけ、usecase は in-memory フェイク、リポジトリは実 DB、テストデータビルダー)。ドメイン層・usecase のテストを書く/レビューするとき、テストに DB やモックが必要になってきたとき、実装を変えるたびにテストが壊れるとき、何をどの層でテストするか決めるときに使う。テストケースの導き方は test-design-techniques、実行の仕組みは test-harness を使う。
---

# DDD: テスト戦略 (Testing Strategy)

ドメイン層が stdlib のみに依存していれば、そのテストは DB もフレームワークもモックも要らない。
テストに DB やモックが要るようになったら、層が壊れている兆候として扱う。

前提: pytest + Django。ドメイン層は stdlib のみ
([ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md))。

ユースケースの構造は
[ddd-application-layer](../ddd-application-layer/SKILL.md)、
リポジトリ抽象は
[ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md)、
イベントは
[ddd-domain-events](../ddd-domain-events/SKILL.md)。
1 つの振る舞いにどのケースを何件書くかは
[test-design-techniques](../test-design-techniques/SKILL.md)、
テストと型・構築時の検査・DB の制約がそれぞれ何を担保しているかは
[guarantee-map](../guarantee-map/SKILL.md)。

## 1. 層ごとに、テストの種類を変える

| 層 | テストの種類 | DB | テストダブル | 量 |
| --- | --- | --- | --- | --- |
| `domain/` | 単体テスト。純粋 | 不要 | 不要 | 最も多い |
| `usecases/` | 単体テスト | 不要 | in-memory フェイク | 中 |
| `infrastructure/`(リポジトリ実装) | 統合テスト | 実 DB | 不要 | 少(往復のみ) |
| `interfaces/`(view) | API テスト | 実 DB | 不要 | 少(疎通と HTTP 変換) |

**ドメイン層のテストに `@pytest.mark.django_db` が要るなら、マークを足さずに実装のほうを直す。**
ドメインが Django に依存している。

この表は何を検証するかの軸。何に依存するかでサイズ(small/medium/large)に分けて走らせる
仕組みは [test-harness](../test-harness/SKILL.md) で、上 2 行が small、下 2 行が medium に対応する。

private メソッドや呼び出し回数のような内部実装を検証すると、リファクタリングのたびにテストが
赤くなり、やがて信用されなくなる。公開された振る舞いだけを検証する。

## 2. ドメイン層 — 入力と戻り値だけを見る

ドメインオブジェクトは frozen なので、振る舞いは新しいインスタンスを返す。検証するのは戻り値の状態。

```python
import pytest


class TestOrderCancel:
    def test_未出荷の注文は取り消せる(self) -> None:
        order = an_order(status=OrderStatus.PENDING)

        cancelled = order.cancel(reason=CancellationReason(value="顧客都合"))

        assert cancelled.status is OrderStatus.CANCELLED
        assert order.status is OrderStatus.PENDING  # 元は変わらない(frozen)

    def test_出荷済みの注文は取り消せない(self) -> None:
        order = an_order(status=OrderStatus.SHIPPED)

        with pytest.raises(ValueError, match="出荷済み"):
            order.cancel(reason=CancellationReason(value="顧客都合"))
```

- 元のインスタンスが変わっていないことを 1 度は検証し、frozen の確認を兼ねる。
- `match=` でメッセージを縛る。どの `ValueError` か区別できないと、別の理由で失敗しても緑になる。
- private メソッドをテストしたくなったら、公開されるべき概念(値オブジェクトやドメイン
  サービス)が隠れている。

### 不変条件は「構築できないこと」でテストする

Always-Valid なドメインモデルでは、不正な値で構築が失敗することを確かめる。

```python
class TestEmail:
    @pytest.mark.parametrize("value", ["a@example.com", "user+tag@sub.example.jp"])
    def test_妥当な形式は構築できる(self, value: str) -> None:
        assert Email(value=value).value == value

    @pytest.mark.parametrize("value", ["", "no-at-mark", "@example.com"])
    def test_不正な形式は構築時に落ちる(self, value: str) -> None:
        with pytest.raises(ValueError):
            Email(value=value)
```

- 正常系と異常系の `parametrize` を分ける。期待結果を混ぜると、テスト名から何を検証して
  いるか読めない。
- `validate()` を呼ぶテストが書けるなら、construct-then-validate になっている
  ([ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md))。
- 集約はメンバーをまたぐ不変条件(「明細が空の注文は作れない」)を検証する。

## 3. テストデータビルダー — セットアップを 1 行にする

既定値を持つビルダーを用意し、テストが気にする値だけを渡す。`an_order(status=SHIPPED)` と
書けば、そのテストが status だけを気にしていると読める。

- 既定値は妥当なものにする。ビルダー経由で不正な集約が作れないようにする。
- ビルダーは `tests/` に置き、プロダクションコードに置かない。
- `factory_boy` は永続化モデル用。ドメインオブジェクトには素の関数で足りる。

書き方は [fakes-and-builders.md](fakes-and-builders.md)。

## 4. ユースケース — in-memory フェイクで DB を外す

usecase は抽象に依存している([ddd-application-layer](../ddd-application-layer/SKILL.md))ので、
テストではフェイク実装を差し込む。書き方は [fakes-and-builders.md](fakes-and-builders.md)。

**テストダブルの既定はフェイクにし、`Mock` / `patch` を使わない。** モックの
`assert_called_once_with(...)` は保存を呼んだことしか言えず、実装を変えると壊れる。フェイクから
`orders.find_by_id(...)` で読み戻せば、正しく保存されたことを言える。

- フェイクは抽象を実装する(`OrderRepository` を継承する)。抽象を変えればフェイクも壊れるので、
  乖離しない。
- フェイクは `tests/fakes.py` にまとめ、全 usecase テストで共有する。アプリを fake モードで
  起動するための実装とは別物で、そちらは設定で選ばれるプロダクションコードなので
  `infrastructure/` に置く([ddd-application-layer](../ddd-application-layer/SKILL.md) 第 5 節)。
- ドメイン層は純粋なので `patch` で差し替えない。patch したくなったら、依存が注入されていない。

### モックを使ってよい場面

自分たちが制御できない外部依存(外部 API、メール送信、決済ゲートウェイ)とのやり取りそのものが
仕様である場合だけ。DB は自分たちの管理下なので、実 DB(第 5 節)かフェイクを使う。外部 API
アダプタ自体のテストは [adapter-design](../adapter-design/SKILL.md)。

## 5. リポジトリ実装 — 実 DB で往復させる

マッピングのバグは実 DB でしか出ない。in-memory フェイクは `_to_domain` / `_to_model` を通らない。

```python
@pytest.mark.django_db
class TestDjangoOrderRepository:
    def test_保存して読み戻すと同じ集約になる(self) -> None:
        repo = DjangoOrderRepository()
        order = an_order(lines=(an_order_line(quantity=3),))

        repo.save(order)
        restored = repo.find_by_id(order.id)

        assert restored == order                       # Entity は id 等価
        assert restored.lines == order.lines           # 値オブジェクトは値等価
        assert restored.status is order.status

    def test_存在しない id は None を返す(self) -> None:
        assert DjangoOrderRepository().find_by_id(OrderId(value=uuid.uuid4())) is None
```

- 「保存 → 読み戻し → 一致」の往復で、両方向のマッピングを同時に検証する。
- `Entity.__eq__` は id の比較なので、`restored == order` だけでは中身の一致にならない。
  フィールドも明示的に検証する。
- 壊れた行を直接 INSERT して `ValueError` が出るテストを 1 本置く。復元で不変条件が再検査される
  こと([ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md))を
  押さえておくと、検証を迂回する経路が後から生えたときに気付ける。
- リポジトリのテストはリポジトリの数だけ置き、usecase ごとには書かない。
- **SQLite ではなく、本番と同じ DB エンジンで回す。** 制約とトランザクションの挙動が違う。

## 6. ドメインイベントの検証

イベントは集約の振る舞いの結果なので、まずドメイン層で検証する。

```python
def test_取り消すと OrderCancelled が積まれる() -> None:
    order = an_order(status=OrderStatus.PENDING)

    cancelled = order.cancel(reason=CancellationReason(value="顧客都合"))

    _, events = cancelled.pull_events()
    assert [type(e) for e in events] == [OrderCancelled]
    assert events[0].order_id == order.id


def test_取り消せない状態ではイベントが積まれない() -> None:
    order = an_order(status=OrderStatus.SHIPPED)

    with pytest.raises(ValueError):
        order.cancel(reason=CancellationReason(value="顧客都合"))
    assert order.pull_events()[1] == ()   # 失敗時に副作用がない
```

- 失敗時にイベントが出ないことを 1 本書く。不変条件を満たす前にイベントを積むバグは、これで
  しか捕まらない。
- ハンドラの冪等性は、同じイベントを 2 回渡して、結果が 1 回のときと同じであることで検証する。
- 確定後にディスパッチされることは usecase のテストで見る(`RecordingEventBus` に、保存済みの
  状態が反映されている)。

## 7. 何をテストしないか

- getter / `@property` 単体。振る舞いのテストが通れば通る。
- `dataclass` が生成するもの(`__eq__`、`__init__` の代入)。
- private メソッド。公開された振る舞い経由で覆う。
- フェイク自身。
- カバレッジのためだけのテスト。カバレッジはテストされていない箇所を見つける道具で、目標値
  ではない。ドメイン層が高く、インフラ層が低いのは正常な形。

## チェックリスト

- [ ] ドメイン層のテストが DB なし・モックなしで動き、戻り値の状態を検証している
- [ ] 不変条件を構築の失敗でテストし(`pytest.raises` + `match=`)、正常系と異常系の `parametrize` を分けた
- [ ] テストデータビルダーがあり、テストが気にする値だけを渡している
- [ ] usecase のテストは、抽象を実装した in-memory フェイクを使っている。モックは管理外の外部依存にだけ
- [ ] リポジトリ実装に往復テストがあり、フィールドも検証し、本番と同じ DB エンジンで回っている
- [ ] イベントの検証がドメイン層にあり、失敗時に積まれないテストと、ハンドラの冪等性のテストがある
