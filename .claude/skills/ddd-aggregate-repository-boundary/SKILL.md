---
name: ddd-aggregate-repository-boundary
description: 集約(Aggregate)の境界の引き方と、リポジトリを介した永続化の設計指針。集約の切り方や整合性の境界に迷ったとき、ルールを即時に守るか後から整合させるか決めるとき、リポジトリを設計・レビューするとき、1 トランザクションで複数の集約を更新したくなったとき、集約が肥大化したとき、同時更新の競合を楽観ロックで防ぐときに使う。Django モデルとドメインを分けるか自体は data-source-patterns、集約をまたぐ後続処理の伝え方は ddd-domain-events、編集画面の競合は edit-conflict-control を使う。
---

# DDD: 集約とリポジトリの境界 (Aggregate & Repository Boundary)

集約をどこで切るかと、それをどう永続化するか。境界は、守るべき不変条件を「いつまでに」
守るかを決めた結果として現れる。

前提は Python 標準ライブラリの `dataclasses`。ドメイン層は stdlib だけに依存し、Django にも
外部ライブラリにも依存しない。

関連: トランザクションを張る側は [ddd-application-layer](../ddd-application-layer/SKILL.md)、
どのコンテキストの集約かは [ddd-bounded-context](../ddd-bounded-context/SKILL.md)、
Django 固有の落とし穴は [ddd-django-pitfalls](../ddd-django-pitfalls/SKILL.md)。

## 1. 不変条件の遅延可否を先に決める

不変条件を書き出したら、次に「いつまでに真であればよいか」を決める。これで書く場所と
守り方が同時に絞られる。

| | 真の不変条件 | 遅延可能な不変条件 |
| --- | --- | --- |
| 判定 | 一瞬でも満たせないと、補償しても業務上取り返しがつかない | 途中の不整合を許し、後続処理で真に戻せる |
| 例 | 二重引き落とし禁止、手術室の二重予約禁止 | 注文後の在庫確保、座席の調整 |
| 整合性 | 即時整合性 | 結果整合性 |
| 記述先 | 集約(境界の内側) | プロセス(イベント・補償・再試行) |

分類を決めるのは業務なので、「このルールはどれくらいの間、偽でいられるか」をドメイン
エキスパートに問う。同じ `在庫数 >= 0` でも、不足時に待てるか即座に止めるかで答えが変わる。
問いの立て方は [ddd-modeling-discovery](../ddd-modeling-discovery/SKILL.md)、サービスや DB を
またぐ場合は [distributed-transaction-strategy](../distributed-transaction-strategy/SKILL.md)。

**遅延できるかの判断を省くと、全部が即時整合へ寄る。** 「念のため即時」で同一トランザクション
に入れると、関係しそうな状態を全部読む集約ができあがり、肥大化する(第 3 節)。

### 記述先と維持の仕組みを一緒に決める

記述先は次の順で決める。遅延を許す前に、まず境界を疑う。

1. 単一集約に収まるなら、集約の内側で守る(第 2 節)。
2. 集約の切り方を変えれば収まらないかを見る。
3. 遅延を許容できるなら、プロセスで守る([ddd-long-running-process](../ddd-long-running-process/SKILL.md))。
4. どれも不可なら、例外として同一トランザクションでまたぐことを明示する(第 4 節)。

維持の仕組みは効くタイミングが違うので、記述先とセットで選ぶ。

| 仕組み | 効くタイミング | 守り方 | 失敗時 |
| --- | --- | --- | --- |
| クラス | 状態変更の入口 | 不正な状態を作らせない | 変更を受け付けない |
| トランザクション | 保存を確定するまで | 同一トランザクションで確定 | 途中状態を外へ出さない |
| プロセス | 失敗を検知した後 | 再試行・補償で整合へ進む | 整合した結果にする |

クラスで守る実装は [ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md)。

## 2. 集約の境界は整合性の境界

境界は「一緒に変更されるもの」ではなく「一緒でないと不正になるもの」で引く。

1. 守るべき不変条件を書き出す。
2. その不変条件の検査に必ず読む必要があるオブジェクトを列挙する。
3. それが 1 つの集約。それ以外は境界の外。

```python
# 不変条件: 「注文明細の合計は与信枠を超えない」
#   → 検査に Order と OrderLine が要る    → 同じ集約
#   → Customer の与信枠の「値」は要るが、Customer 自体の変更は不要
#     → Customer は別集約。値をコピーして持つか、id で参照する
```

「一緒に表示される」は境界の理由にしない。画面のための結合はクエリ側(read model)で行う。

## 3. 集約は小さく保つ

大きい集約はロック範囲が広がり、同時更新が衝突し、読み書きが重くなる。迷ったら小さいほうを選ぶ。

| 症状 | 意味 | 直し方 |
| --- | --- | --- |
| コレクションが際限なく伸びる(`orders: tuple[Order, ...]` が数千件) | 境界が広すぎる | 子を別集約にし、id で参照する |
| 更新の大半が集約の一部しか触らない | 不変条件を共有していない | その部分を切り出す |
| 同じ集約を別々のユースケースが同時更新して衝突する | 独立に変わるものが同居している | 変更頻度の違う軸で割る |
| 集約を読むだけで大量の JOIN が要る | 表示都合で結合している | read model へ逃がす |

外部から参照されるのは集約ルートだけにする。内部メンバーを外に出すなら、値オブジェクトの
コピーとして出す。

## 4. 1 トランザクション = 1 集約

**1 つのトランザクションで変更してよい集約は 1 つだけ。** 守れないなら、境界が間違っている
ことを疑う。他の集約へは id で到達し、オブジェクトグラフを埋め込まない。

複数の集約を同時に整合させたくなったら、次の順で考える。

1. 本当に同時でなければ不正なら、境界が間違っている。同じ集約にする。
2. 結果整合でよいなら、ドメインイベントで整合させる。多くはこちら
   ([ddd-domain-events](../ddd-domain-events/SKILL.md))。
3. 口座間の振替のように、またぐ操作そのものに業務の名前があるなら、それを集約にする
   (`Transfer`)。両側への反映は 2 のイベントで整合させる。

ドメインサービスで 2 つの集約を同じトランザクションで確定させない。ドメインサービスは作らない
([ddd-domain-service-specification](../ddd-domain-service-specification/SKILL.md))。

## 5. リポジトリは集約ルート単位でしか作らない

リポジトリ 1 つが集約 1 つに対応する。`OrderLineRepository` があるなら、`OrderLine` は集約の
内部ではない(別集約にすべきか、リポジトリが要らない)。

リポジトリが提供するのは、集約まるごとの取得と保存だけ。

```python
class OrderRepository(ABC):
    """ドメイン層に置く。実装は知らない。"""

    @abstractmethod
    def find_by_id(self, order_id: OrderId) -> Order | None: ...

    @abstractmethod
    def save(self, order: Order) -> None: ...
```

- `update_status(order_id, status)` のような部分更新は、ドメインの振る舞いをリポジトリに
  漏らしている。`order.cancel()` してから `save(order)` する。
- 画面のための検索(絞り込み、集計、一覧)は read model / query service に置く
  ([ddd-read-model-cqrs](../ddd-read-model-cqrs/SKILL.md))。
  `find_by_status_and_date_range_with_customer` のようなメソッドが増え始めたら、それは
  集約の再構成ではなく読み取り。

## 6. インターフェースはドメイン層、実装はインフラ層

リポジトリの抽象は `domain/`(`abc` だけに依存)、Django を知る実装は `infrastructure/` に置く。
usecase は抽象をコンストラクタで受け取り、具象の選択は composition root の 1 か所に閉じる
([ddd-application-layer](../ddd-application-layer/SKILL.md) 第 5 節)。

## 7. 永続化モデルとドメインオブジェクトを分ける

Django モデルはテーブルの形で、不変条件の守り手ではない。同一視すると、frozen も
`__post_init__` も効かなくなる。ドメインオブジェクトは `domain/` で stdlib だけに依存し、
永続化モデルは `infrastructure/` の Django app に置く。

2 方向の変換はリポジトリ実装の内側に閉じる。この変換がリポジトリ実装の本体。

```python
class DjangoOrderRepository(OrderRepository):
    def find_by_id(self, order_id: OrderId) -> Order | None:
        row = OrderModel.objects.prefetch_related("lines").filter(pk=order_id.value).first()
        return None if row is None else self._to_domain(row)

    def save(self, order: Order) -> None:
        # 集約まるごと。子も含めて 1 トランザクションで確定する
        ...

    def _to_domain(self, row: OrderModel) -> Order:
        # ここで Order(...) を構築する = 不変条件が再検査される
        ...
```

- 集約は境界の全体を一度に読む(`select_related` / `prefetch_related`)。ドメイン層が ORM の
  遅延読み込みを引き起こしたら、層が壊れている。
- リポジトリ実装がトランザクションを張る範囲は、集約 1 つ分。
- 値オブジェクト・子の集まり・状態ごとの型のテーブルへの対応づけと、admin などがこの変換を
  素通りする問題は [data-source-patterns](../data-source-patterns/SKILL.md)。

## 8. 復元(reconstitute)でも不変条件を通す

DB から読み戻した集約は、migration、手作業の UPDATE、旧バージョンの書き込みで壊れうる。

- **復元も通常のコンストラクタを通す。** 検証を迂回する専用の生成経路を作ると、壊れたデータが
  ドメインの中で観測できてしまう。
- 復元で出た `ValueError` は握り潰さずに落とす。黙って受け入れるより、その場で気付くほうが安い。
- 復元時だけ検証を緩めたくなったら、その不変条件の置き場所を疑う。
- マッピングの誤りは往復テスト(保存 → 読み戻し → 一致)でしか出ない
  ([ddd-testing-strategy](../ddd-testing-strategy/SKILL.md))。

## 9. 同時実行制御

集約は整合性の境界なので、競合も集約単位で検出する。

- 楽観的ロックを既定にする。集約ルートにバージョンを持たせ、条件付き `UPDATE` の更新件数で
  判定する。`select` してから `if` で比較すると、その間に割り込まれる。
- バージョンは永続化の関心なので、ドメインの振る舞いはバージョンを読み書きしない。
- リトライは usecase より外側で行う。ユーザー操作はリトライせず競合を返し、冪等な自動処理だけを
  読み直してから少回数やり直す。編集画面を開いてから保存するまでの競合は
  [edit-conflict-control](../edit-conflict-control/SKILL.md)。
- 悲観的ロック(`select_for_update`)は、競合が高頻度、やり直しが不可能、読んだ値を根拠に書く、
  のどれかのときだけ使う。
- 競合が頻発するなら、集約が大きすぎる(第 3 節)。

実装コード、競合時の対応、悲観的ロックの注意点、テストの書き方は [concurrency.md](concurrency.md)。
集約に限らない同時実行(分離レベル、一意制約に任せた挿入、複数の行にまたがる規則、デッドロック)は
[db-transaction-concurrency](../db-transaction-concurrency/SKILL.md)。

## チェックリスト

- [ ] 不変条件ごとに遅延可否を業務に確認し、記述先を「集約 → 境界の見直し → プロセス → 例外」の順に決めた
- [ ] 境界を不変条件から引いた。伸び続けるコレクションを内部に抱えていない
- [ ] 他の集約は id で参照している
- [ ] 1 トランザクションで変える集約は 1 つ。例外は第 4 節の 3 だけで、理由をコードに残した
- [ ] リポジトリは集約ルート単位で、集約まるごとの取得と保存だけを持つ
- [ ] ドメインオブジェクトと永続化モデルが分かれ、変換がリポジトリ実装に閉じている
- [ ] 集約は境界の全体を一度に読み、復元でも通常のコンストラクタを通る
- [ ] 競合は条件付き `UPDATE` の更新件数で検出し、悲観的ロックは第 9 節の条件のときだけ
