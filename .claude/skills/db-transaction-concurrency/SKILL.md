---
name: db-transaction-concurrency
description: 1 回の DB トランザクションの中で、同時に走る別のトランザクションと食い違わないようにする指針(PostgreSQL の分離レベル、読んでから書く・確認してから挿入する・複数の行にまたがる規則の守り方、行ロック、デッドロックとロックの待ち時間)。在庫がマイナスになった、二重に登録された、デッドロックが出たとき、get_or_create や select_for_update を書くとき、分離レベルを決めるときに使う。画面をまたぐ編集の競合は edit-conflict-control、集約のバージョンは ddd-aggregate-repository-boundary を使う。
---

# 1 回のトランザクションの中の同時実行 (DB Transaction Concurrency)

同じ行や同じ規則に、別のリクエストやワーカーのトランザクションが同時に触れても、規則が
破れないようにする。業務ロジックの形(トランザクションスクリプトかドメインモデルか)を問わず、
DB に書き込むすべてのコードに当てる。

前提は PostgreSQL。規則は SQL と PostgreSQL の言葉で書き、例は Django で示す。Drizzle での
書き方は [drizzle.md](drizzle.md) にあり、TypeScript のリポジトリで書くときに読む。
MySQL(InnoDB)は REPEATABLE READ の挙動が違うので、ここでは扱わない。

関連:

- 画面を開いてから保存するまでの競合(業務のトランザクション)は
  [edit-conflict-control](../edit-conflict-control/SKILL.md)。
- 集約をバージョンで守る楽観的ロックと、競合したときの分岐は
  [ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md) の
  [concurrency.md](../ddd-aggregate-repository-boundary/concurrency.md)。
- 同じ処理の中で同じ行を 2 度読み、片方の `save()` がもう片方の変更を消すのは、別の
  トランザクションとの競合ではない。[unit-of-work-identity-map](../unit-of-work-identity-map/SKILL.md) 第 5 節。
- コミットの後に送る通知やイベントは [ddd-domain-events](../ddd-domain-events/SKILL.md)。
  サービスや DB をまたぐ一貫性は [distributed-transaction-strategy](../distributed-transaction-strategy/SKILL.md)。

## 1. 分離レベル

SQL 標準(ISO/IEC 9075-2:2023)は、分離レベルを防ぐ現象で定義する。PostgreSQL は標準より
強いところがある。

| レベル | ダーティリード | 反復不能読み取り | ファントム | 直列化の異常 |
| --- | --- | --- | --- | --- |
| READ COMMITTED(PostgreSQL の既定) | 起きない | 起きる | 起きる | 起きる |
| REPEATABLE READ | 起きない | 起きない | 標準は許すが、PostgreSQL では起きない | 起きる |
| SERIALIZABLE | 起きない | 起きない | 起きない | 起きない |

READ UNCOMMITTED は、PostgreSQL では READ COMMITTED として動く。

- 既定の READ COMMITTED を、接続全体では変えない。異常は、起きる箇所ごとに第 2 節の方法で
  守る。全体を上げると、すべての書き込みのトランザクションを、失敗したらやり直せる形にしなければ
  ならなくなる。
- READ COMMITTED は文ごとにスナップショットを取る。同じトランザクションの中の 2 つの `SELECT` が、
  その間にコミットされた他の変更を見る。
- READ COMMITTED でも、`UPDATE` と `DELETE` は、対象の行を他のトランザクションが更新していたら、
  そのコミットを待ち、更新後の行で `WHERE` を評価し直す。条件付きの `UPDATE` が READ COMMITTED で
  安全なのはこのため。
- REPEATABLE READ と SERIALIZABLE で、同時に更新された行に書き込もうとすると、SQLSTATE 40001
  (`serialization_failure`)で失敗する。書き込むトランザクションに使うなら、やり直しが要る(第 4 節)。

## 2. 異常ごとの守り方

| 異常 | 例 | 守り方 |
| --- | --- | --- |
| 読んでから書く(更新の喪失) | 在庫を読み、1 引いて保存する | `WHERE` に条件を書いた 1 文の `UPDATE` |
| 確認してから挿入する | 同じメールアドレスの会員が 2 人できる | 一意制約。違反を `IntegrityError` で受ける |
| 複数の行にまたがる規則 | 同じ部屋の予約の時間帯が重なる。当番が 0 人になる | 制約で書けるなら制約。書けないなら規則の持ち主の行をロック。どちらも無理なら SERIALIZABLE |
| 集計の途中で値が変わる | 締めの処理で、明細の合計とヘッダの合計が合わない | 読み取り専用の REPEATABLE READ |

守り方は、DB の制約 → 条件付きの `UPDATE` → 行ロック → SERIALIZABLE の順に選ぶ。制約は、
admin、`update()`、別のアプリからの書き込みにも効く。コードの側の守りは、そのコードを通る
書き込みにしか効かない([data-source-patterns](../data-source-patterns/SKILL.md) 第 6 節)。

### 読んでから書く

```python
updated = Stock.objects.filter(pk=item_id, quantity__gte=n).update(quantity=F("quantity") - n)
if updated == 0:
    raise OutOfStock(item_id)
```

- 読んだ値を Python で計算して `save()` すると、その間に入った他の更新を消す。計算は `F()` で DB に
  させ、条件は `WHERE` に書く。
- 集約をまるごと書くときは、ルートのバージョンで守る(concurrency.md)。

### 確認してから挿入する

```python
try:
    with transaction.atomic():
        Member.objects.create(email=email, name=name)
except IntegrityError as e:
    raise EmailAlreadyRegistered(email) from e
```

- `exists()` で確かめてから `create()` すると、2 つのリクエストが同時に「無い」を見て、両方が
  挿入する。判定は一意制約に任せる。
- `get_or_create()` と `update_or_create()` が安全なのは、引く条件の列に一意制約があるときだけ。
  無ければ、同時の呼び出しで同じ行が 2 つできる。
- `IntegrityError` は `atomic` の外で受ける。`atomic` の中で受けて続けると、トランザクションは
  失敗したままで、次のクエリが `TransactionManagementError` になる。外側のトランザクションを
  続けたいなら、上のように挿入だけを内側の `atomic`(セーブポイント)で包む。
- どの制約に違反したかで分けるなら、制約の名前で見分ける(`e.__cause__.diag.constraint_name`)。
  メッセージの文字列で見分けない。

### 複数の行にまたがる規則

2 つのトランザクションが別々の行を書き、どちらも相手の行を見ないまま規則を破る(書き込みの
偏り)。行ごとのバージョンや一意制約では防げない。

```python
class Reservation(models.Model):
    room = models.ForeignKey(Room, on_delete=models.PROTECT)
    period = DateTimeRangeField()

    class Meta:
        constraints = [
            ExclusionConstraint(
                name="reservation_no_overlap",
                expressions=[("room", RangeOperators.EQUAL), ("period", RangeOperators.OVERLAPS)],
            ),
        ]
```

- 重なりの禁止は、PostgreSQL の排他制約で書ける。`room` のような普通の列を `=` で比べるには
  `btree_gist` 拡張が要る(migration で `BtreeGistExtension()`)。
- 制約で書けない規則(当番は最低 1 人、1 人あたり 3 件まで)は、規則の持ち主の行(当番表、会員)を
  `select_for_update()` でロックしてから、数えて書く。同じ規則に触る処理は、すべて同じ行を
  ロックする。1 か所でもロックを忘れると、守りが抜ける。
- ドメインモデルの機能では、規則の持ち主が集約のルートになっているはずなので、集約の境界を
  見直す([ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md) 第 2 節)。
- ロックする行が無いときだけ、SERIALIZABLE にする(第 4 節)。

### 集計の読み取り

```python
with transaction.atomic():
    with connection.cursor() as cursor:
        cursor.execute("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ READ ONLY")
    ...  # 以降の SELECT は、すべて同じスナップショットを見る
```

- 読み取り専用の REPEATABLE READ は、直列化の失敗を起こさない。やり直しは要らない。
- `SET TRANSACTION` は、トランザクションの最初のクエリより前に実行する。一番外側の `atomic` の
  最初の文にする。

## 3. 行ロック

`select_for_update()` は、読んだ行への他の書き込みとロックを、このトランザクションが終わるまで
待たせる。

- `atomic` の中で評価する。外で評価すると `TransactionManagementError`。
- 複数の行をロックするときは、取る順序をコード全体で揃える(`order_by("pk")` など)。順序が
  ばらばらだと、デッドロックする。
- ロックを持ったまま外部 API を呼ばない。相手の遅延が、そのままロックの時間になる。外部への
  送信はコミットの後に回す(`transaction.on_commit`)。
- 待たずに諦めるなら `nowait=True`、ロックされていない行だけを取るなら `skip_locked=True`
  (ジョブの取り合い)。
- `select_related` と組み合わせると、結合した表の行もロックされる。ロックする表は
  `of=("self",)` で絞る。
- 主キーを変えない更新なら `no_key=True`(`FOR NO KEY UPDATE`)にする。その行を外部キーで
  参照する子の挿入を待たせない。
- ドメインモデルの機能では、ロックの有無はリポジトリのメソッド名(`find_by_id_for_update`)で
  表し、usecase からロックの仕組みを隠す(concurrency.md)。

## 4. SERIALIZABLE を使うとき

ロックする行が無い規則に限り、そのトランザクションだけを SERIALIZABLE にし、失敗したら
やり直す。

```python
RETRYABLE = {"40001", "40P01"}   # serialization_failure、deadlock_detected

def run_serializable(fn: Callable[[], T], *, attempts: int = 3) -> T:
    for attempt in range(attempts):
        try:
            with transaction.atomic():
                with connection.cursor() as cursor:
                    cursor.execute("SET TRANSACTION ISOLATION LEVEL SERIALIZABLE")
                return fn()
        except OperationalError as e:
            if getattr(e.__cause__, "sqlstate", None) not in RETRYABLE or attempt == attempts - 1:
                raise
    raise AssertionError("unreachable")
```

- やり直しは一番外側の `atomic` の外で行う。中で捕まえても、トランザクションはもう失敗している。
- `fn` の中で外部への送信をしない。やり直すたびに送られる。送信は `on_commit` に置き、コミットが
  成功したときだけ走らせる。
- 回数に上限を設け、超えたら失敗させる。
- 同じ規則に触るトランザクションを、すべて SERIALIZABLE にする。PostgreSQL が保証するのは、
  SERIALIZABLE のトランザクションどうしの組み合わせだけ。
- SERIALIZABLE で読んだ値は、コミットが成功するまで正しいと扱わない。

## 5. デッドロックと待ち時間

- デッドロックは PostgreSQL が検出し、どちらか一方を 40P01(`deadlock_detected`)で失敗させる。
  どちらが失敗するかは決まらない。ロックを取る順序を揃えて防ぎ(第 3 節)、揃えられない処理は
  第 4 節と同じくやり直す。
- `lock_timeout` を設定する。既定は 0(無制限)で、ロックを待つ処理が溜まると接続が尽きる。
  超えると 55P03(`lock_not_available`)で失敗する。上限は、ロックを 1 回取るごとに効く。
- `idle_in_transaction_session_timeout` を設定する。トランザクションを開いたまま止まった接続が、
  ロックを持ち続けるのを切る。既定は 0(無制限)。
- 接続の既定は短く(画面のリクエストなら数秒)し、長く待ってよい処理だけ `SET LOCAL` で延ばす。

  ```python
  DATABASES["default"]["OPTIONS"]["options"] = (
      "-c lock_timeout=5s -c idle_in_transaction_session_timeout=60s"
  )
  ```

- トランザクションを短く保つ。中で外部 API、ファイルの読み書き、重い計算をしない。トランザクションの
  長さが、そのまま他の処理の待ち時間になる。

## チェックリスト

- [ ] 分離レベルを接続全体で変えていない。上げるのは、そのトランザクションだけ
- [ ] 読んでから書く更新が、`WHERE` に条件を書いた 1 文の `UPDATE` か、集約のバージョンで守られている
- [ ] 「無ければ作る」を一意制約に任せている。`get_or_create` の条件の列に一意制約がある
- [ ] `IntegrityError` を `atomic` の外か、挿入だけを包んだ内側の `atomic` で受けている
- [ ] 複数の行にまたがる規則を、制約、持ち主の行のロック、SERIALIZABLE のどれかで守っている
- [ ] 複数の行をロックする順序が揃っている。ロック中に外部 API を呼んでいない
- [ ] SERIALIZABLE のトランザクションに上限つきのやり直しがあり、外部への送信が `on_commit` にある
- [ ] `lock_timeout` と `idle_in_transaction_session_timeout` を設定している
