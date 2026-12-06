# 同時実行制御 (Concurrency Control)

[ddd-aggregate-repository-boundary](SKILL.md) 第 9 節の詳細。楽観的ロックの実装、
集約全体を 1 つのバージョンで守る方法、競合時の分岐、悲観的ロックへの切り替え判断、テストの書き方。

## 楽観的ロックの実装

条件付き UPDATE の更新件数で判定する。

```python
class DjangoOrderRepository(OrderRepository):
    def save(self, order: Order) -> None:
        updated = OrderModel.objects.filter(
            pk=order.id, version=order.version,      # 読んだときのバージョン
        ).update(
            status=order.status.value,
            version=order.version + 1,               # 同じ文で進める
        )
        if updated == 0:
            raise ConcurrentModification(order.id)   # 誰かが先に更新した
```

- 読んでから `if` で比較せず、1 文の `UPDATE ... WHERE version = ?` にする。比較と更新の間に
  割り込まれるため。
- バージョンは集約ルート単位で進める。子テーブルだけを更新しても、ルートのバージョンを進める。
- バージョンをドメインオブジェクトに持たせるかリポジトリ側で持つかは選んでよいが、ドメインの
  振る舞いはバージョンを読み書きしない。
- 更新件数 0 は「存在しない」と「競合」の両方を意味する。区別が要るなら存在確認を別に行う。

## 集約全体を 1 つのバージョンで守る(Coarse-Grained Lock)

子ごとにバージョンを持たず、ルートの 1 つだけで集約全体を守る。子を足した・消した・
書き換えた更新はすべてルートのバージョンを進めるので、別々の子を同時に直した 2 人の
うち片方が競合になる。集約は 1 つの不変条件を守る単位なので、これでよい。

```python
def save(self, order: Order) -> None:
    updated = OrderModel.objects.filter(pk=order.id, version=order.version).update(
        status=order.status.value, version=order.version + 1,
    )
    if updated == 0:
        raise ConcurrentModification(order.id)
    self._save_lines(order.id, order.lines)   # ルートの更新に成功した後でだけ子を書く
```

- **ルートの `UPDATE` を先に行い、成功してから子を書く。** 子を先に書くと、競合を検出する前に
  子の変更を書いてしまう。
- 子の変更だけでもルートの `UPDATE` は必ず通す。「ルートに差分がないから省く」最適化は
  ロックを外すのと同じ。
- ロックの取得はリポジトリの `save` に閉じる(Implicit Lock)。usecase が個別に
  バージョンを触る設計だと、1 か所の書き忘れで守りが抜ける。
- 複数の集約を 1 つのバージョンで守りたくなったら、集約を分けすぎているか、
  1 トランザクションで複数を変えている([SKILL.md](SKILL.md) 第 3 節)。共有ロックを
  足す前に境界を見直す。

## 競合したらどうするか

リトライは usecase より外側で行う。usecase の中で再試行すると、トランザクション境界と絡んで
読みにくくなる。

| 種類 | 対応 |
| --- | --- |
| ユーザー操作(画面からの更新) | リトライせず、競合を返して最新の内容を見せる。画面を開いていた間の競合の検出と応答の形(412 / 409)は [edit-conflict-control](../edit-conflict-control/SKILL.md) |
| 冪等な自動処理(バッチ、イベントハンドラ) | 集約を読み直してから、少回数やり直す |
| どちらでもない | 本当に同じ集約を同時更新するのかを疑う。境界が広すぎる可能性 |

- **リトライは「読み直し → 再実行」にする。** 古いオブジェクトのバージョンだけを上げ直すと、
  相手の更新を黙って消す(更新の喪失)。
- リトライ回数に上限を設け、超えたら失敗させる。
- 競合が頻発するなら、集約が大きすぎる([SKILL.md](SKILL.md) 第 3 節)。

## 悲観的ロックに切り替える判断

既定は楽観的ロック。次のときだけ `select_for_update` を使う。

- 競合が高頻度で、リトライのコストが無視できない。
- やり直しが不可能(外部への送信など、途中で副作用が確定する)。
- 在庫の引当のように、読んだ値を根拠に書く処理で、正確さが最優先。

```python
def find_by_id_for_update(self, order_id: OrderId) -> Order | None:
    row = OrderModel.objects.select_for_update().filter(pk=order_id.value).first()
    ...
```

- `select_for_update()` は `atomic` の中で呼ぶ。外で呼ぶと `TransactionManagementError`。
- ロックの有無はメソッド名で表し(`find_by_id_for_update`)、実装の詳細はリポジトリに閉じる。
  usecase からロックの仕組みが見えないようにする。
- ロックを取る順序をコード全体で統一する(常に id の昇順など)。順序がばらばらだとデッドロック
  する。
- ロック中に外部 API を呼ばない。相手の遅延がそのままロック時間になる。
- 待たずに諦める場合(ジョブキューの取り合いなど)は `nowait=True` / `skip_locked=True`。

## テスト

- 楽観ロックの競合は再現できる。同じ集約を 2 回読み、片方を保存してからもう片方を保存し、
  `ConcurrentModification` が出ることを検証する。
- 悲観ロックの検証には実際の並行実行が要るので、通常のテストでは `atomic` の中で呼ばれて
  いるかまでを見る。
- 詳細は [ddd-testing-strategy](../ddd-testing-strategy/SKILL.md)。
