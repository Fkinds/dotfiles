---
name: ddd-django-pitfalls
description: Django で DDD をやるときに層を壊す固有の落とし穴(signals、save() のオーバーライド、Manager へのロジック、遅延読み込み、migration とのずれ)。Django プロジェクトで DDD を実践するとき、モデルやシグナルにロジックが漏れているとき、トランザクションやバリデーションの挙動で悩むときに使う。signals の代わりに集約の外へ伝える経路は ddd-domain-events を使う。
---

# DDD: Django 固有の落とし穴 (Django Pitfalls)

Django はアクティブレコードとフレームワーク結合を前提にしている。ドメインを何にも依存させない
DDD とは逆向きなので、Django の慣習どおりに書くと層が溶ける。ここでは、Django のどの機能が
層を壊すかと、その回避を扱う。

層の設計は [ddd-application-layer](../ddd-application-layer/SKILL.md)、永続化との分離は
[ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md)、読み取りは
[ddd-read-model-cqrs](../ddd-read-model-cqrs/SKILL.md)。

## 1. signals ではなくドメインイベントで伝える

**`post_save` / `pre_delete` などのシグナルを、ドメインの処理に使わない。** Django では
よく使われるが、ここでは次の理由で避ける。

- usecase を読んでも何が起きるか分からない。保存した瞬間に別のファイルの処理が走る。
- `post_save` は commit 前に走るので、確定していない変更を前提に通知やメールを送ってしまう。
- 複数のレシーバの実行順は登録順に依存する。フィクスチャを作るたびに副作用も走る。

代わりに、集約が「何が起きたか」を記録し、usecase がコミット後にディスパッチする
([ddd-domain-events](../ddd-domain-events/SKILL.md))。

```python
# NG: 保存に反応する暗黙の副作用
@receiver(post_save, sender=OrderModel)
def notify(sender, instance, **kwargs):
    send_mail(...)          # ← まだコミットされていない

# OK: ドメインが事実を記録し、usecase が確定後に配る
cancelled = order.cancel()
drained, events = cancelled.pull_events()
self._orders.save(drained)
for e in events:
    transaction.on_commit(lambda e=e: self._bus.publish(e))
```

例外として、検索インデックスの更新やキャッシュ破棄のような、ドメインと無関係なインフラ処理
なら signals でよい。その場合も `transaction.on_commit` の中で行う。

## 2. `save()` をオーバーライドしない

**モデルの `save()` は素のままにし、ロジックはドメインオブジェクトに置く。**
`bulk_create` / `QuerySet.update()` は `save()` を呼ばないので、ここに置いたルールは経路に
よって黙って飛ばされ、再現しないバグになる。永続化モデルはテーブルの形で、不変条件の
守り手ではない。

## 3. Manager / QuerySet にビジネスロジックを置かない

`OrderQuerySet.cancellable()` に `exclude(status="shipped")` を書くと、「取り消せる注文とは
何か」というドメインの知識がドメイン層とクエリ層に二重化し、いずれずれる。

- 書き込み側の条件判定は、集約のメソッド(`order.can_cancel()`)に置く。
- 読み取り側の一覧の絞り込みは query service に置く([ddd-read-model-cqrs](../ddd-read-model-cqrs/SKILL.md))。
  QuerySet のカスタムメソッドは、query service 実装の内側に閉じるならよい。

## 4. トランザクションの落とし穴

- 内側の `atomic` は独立したトランザクションではなく SAVEPOINT。内側で例外を握り潰すと、
  外側はコミットされる。usecase が複数の `atomic` に囲まれていないかを見る。境界は usecase の
  1 か所だけ([ddd-application-layer](../ddd-application-layer/SKILL.md))。
- **`ATOMIC_REQUESTS` は False(既定)のままにし、usecase で明示的に張る。** True にすると
  リクエスト全体が 1 トランザクションになり、usecase が境界を持てず、1 トランザクション
  1 集約が成り立たない。
- `on_commit` のコールバックは、`TestCase`(トランザクションをロールバックする)では実行
  されない。検証を `TestCase` でやると、コールバックが実行されないまま通ったように見える。
  `TestCase.captureOnCommitCallbacks` を使うか、usecase のテストではフェイクの EventBus で
  検証する([ddd-testing-strategy](../ddd-testing-strategy/SKILL.md))。

## 5. Django の validation とドメインの不変条件を二重化しない

同じルールを `full_clean()` / validators / serializer と `__post_init__` の両方に書くと、
いずれずれる。置き場所を分ける。

| 種類 | どこで | 何を守るか |
| --- | --- | --- |
| ドメインの不変条件 | `__post_init__`(ドメイン層) | 業務ルール。唯一の正 |
| DB 制約(`unique`、`NOT NULL`、FK) | migration | 最後の砦。データ破損を防ぐ |
| 入力バリデーション | 入口のリクエストの型(pydantic / serializer / form) | 形式(型・必須・長さ)だけ |

- **業務ルール(「出荷済みなら取り消せない」)は入口の型に書かない。** DRF の `validate_*` や
  pydantic の validator に書きがちだが、入口の型は形式だけを見て、値オブジェクトへの変換で
  業務ルールが効くようにする。
- `full_clean()` は永続化モデルの検証なので、ドメインの検証の代わりにしない。

## 6. 遅延読み込みが層を貫通する

`if order.customer.is_premium:` のように、ドメイン層のつもりのコードが SQL を発行する。

- 集約は境界の全体を一度に読む。`select_related` / `prefetch_related` はリポジトリ実装の中で
  使い切る。
- ドメインオブジェクトに Django のモデルインスタンスを持たせない。持たせると属性アクセスが
  クエリになる。
- 他の集約は id で参照する([ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md))。

検出: `assertNumQueries` を使うか、ドメイン層のテストを `django_db` なしで走らせる。DB マークが
要るなら、そこで層が壊れている。

## 7. migration とドメインのずれ

- ドメインオブジェクトと Django モデルは別物なので、フィールドを増やしたら両方直す。この
  ずれはリポジトリの往復テストで検出する。
- データ移行(RunPython)からドメインのコードを呼ばず、移行時点のロジックを migration 内に
  べた書きする。migration は過去のスキーマに対して走るので、将来ドメインが変わると古い
  migration が動かなくなる。
- ドメインが必須と言うなら DB も `NOT NULL` にする。`null=True` / `blank=True` を惰性で
  付けると、復元時に不正な集約が生まれる。

## 8. ドメイン層から Django を締め出す

`domain/` は `django.*` と `rest_framework` を import しない。

- 現在時刻は `django.utils.timezone` ではなく、タイムゾーン付きの `datetime` を引数で受け取る
  ([ddd-modeling-primitives](../ddd-modeling-primitives/SKILL.md))。外へ出すときの日時と
  タイムゾーンの標準は [standards-compliance](../standards-compliance/SKILL.md)。
- 設定値はコンストラクタか引数で受け取り、`settings` を読まない。
- 例外は `ValueError` かドメイン固有の例外にし、`django.core.exceptions.ValidationError` を
  使わない。HTTP への変換はインターフェース層。

CI か手元で grep する。

```bash
grep -rn "^from django\|^import django\|^from rest_framework" --include="*.py" src/*/domain/ \
  && echo "ドメイン層に Django が漏れている" || echo "OK"
```

この grep は行頭の import しか見ない。相対 import や層をまたぐ依存まで検査するなら
[ddd-application-layer](../ddd-application-layer/SKILL.md) の `layer-enforcement.md`。

## チェックリスト

- [ ] signals をドメインの処理に使っていない(ドメインイベントに置き換えた)
- [ ] モデルの `save()` をオーバーライドしていない
- [ ] QuerySet / Manager に業務ルールがない(判定は集約、絞り込みは query service)
- [ ] `ATOMIC_REQUESTS` が False で、`atomic` のネストで例外を握り潰していない
- [ ] `on_commit` の検証に `captureOnCommitCallbacks` かフェイクを使っている
- [ ] 業務ルールが入口の型(serializer / pydantic)や `full_clean()` に二重化していない
- [ ] ドメインオブジェクトが Django モデルを保持せず、ドメイン層のテストに `django_db` が要らない
- [ ] migration からドメインのコードを呼んでいない
- [ ] ドメイン層に `django` / `rest_framework` の import がなく、現在時刻と設定値を引数で受け取っている
