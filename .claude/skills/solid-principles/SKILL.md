---
name: solid-principles
description: SOLID 原則(単一責任・開放閉鎖・リスコフの置換・インターフェース分離・依存性逆転)をコードの判断に落とし込む指針。クラスや関数が肥大化して責務が混ざってきたとき(God クラス)、種類ごとの if 分岐が増えるとき、継承するか合成するか迷うとき、抽象やモックが多すぎてテストが読めないとき、SOLID の観点でレビューするときに使う。モジュール間の依存は component-design、境界を引くかどうかは clean-architecture-boundaries を使う。
---

# SOLID 原則

各原則の定義は書かない。ここにあるのは、このリポジトリでの当て方と、Python 3.10+ /
Django での落とし穴。

**原則は、変更が実際に起きて摩擦が出た場所にだけ当てる。** まだ起きていない変更に備えた
抽象は、間接化のコストだけを残す。

依存性逆転の実装(リポジトリ抽象、composition root)は
[ddd-application-layer](../ddd-application-layer/SKILL.md) /
[ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md)、
モジュール間の依存関係は [component-design](../component-design/SKILL.md)。

## 単一責任 (SRP)

「このクラスを変更させる人は誰か」を挙げ、2 人以上いたら割る。行数や機能の数では測らない。
短くても変更理由が複数なら割り、長くても 1 つなら割らない。

Django で責務が混ざりやすい場所:

| 症状 | 混ざっている責務 | 直し方 |
| --- | --- | --- |
| fat view(100 行超) | HTTP + 業務ルール + 永続化 | usecase へ抽出 |
| fat model | テーブル定義 + 業務ルール + 通知 | ドメインへ([ddd-legacy-refactoring](../ddd-legacy-refactoring/SKILL.md)) |
| serializer に業務判定 | 形式検証 + 業務ルール | 業務ルールはドメインへ |
| `utils.py` が数百行 | 無関係な関数の寄せ集め | 関心ごとにモジュール分割 |

## 開放閉鎖 (OCP)

**種類による分岐(`if` / `match`)が同じ形で 2 箇所目に出たときに、拡張点を作る。**
1 箇所にしかない分岐は、抽象化のコストが上回るのでそのままにする。「増える見込み」では作らない。

拡張点は `ABC` でも `Protocol` でもよい。実装側に継承を強いたくないときは `Protocol` にする。

## リスコフの置換 (LSP)

次のどれかが出たら、継承をやめて合成にする。

- サブクラスがメソッドを無効化する(`NotImplementedError` / `pass`)
- サブクラスが事前条件を強める(親より厳しい引数チェック)
- 呼び出し側に `isinstance` 分岐が要る

Django のモデル継承は、抽象基底(`abstract = True`)を既定にする。

| 種類 | 挙動 | 使いどころ |
| --- | --- | --- |
| 抽象基底 | テーブルは子だけ | 共通フィールドが欲しいとき |
| マルチテーブル継承 | 親子でテーブルが分かれ、暗黙の JOIN | 使わない。遅く、置換性も壊れやすい |
| プロキシモデル | テーブルは同じで、振る舞いだけ変える | 振る舞いを変えすぎると LSP 違反 |

種類ごとに振る舞いが違うなら、モデルを継承せず、ドメイン側で型を分ける。

## インターフェース分離 (ISP)

抽象は使う側が定義する。usecase が必要とする操作だけを持つ `Protocol` を、usecase の近くに
置く。実装に合わせて作った抽象は、使わないメソッドまで実装とフェイクに強いる。

```python
class OrderReader(Protocol):
    def find_by_id(self, order_id: OrderId) -> Order | None: ...


class OrderWriter(Protocol):
    def save(self, order: Order) -> None: ...
```

テストのフェイクで「使わないメソッドを実装した」なら、その抽象は太い。読み取りだけの関心は、
リポジトリではなく query service に置く([ddd-read-model-cqrs](../ddd-read-model-cqrs/SKILL.md))。

## 依存性逆転 (DIP)

- リポジトリの抽象はドメイン層、実装はインフラ層に置く。
- 具象の選択は composition root の 1 か所に閉じる。Django なら `apps.py` の `ready()`。
  usecase が具象を自分で生成すると、差し替えられず、テストに DB が要る。
- import の向きで検査し、CI に入れる。

```bash
grep -rn "^from infrastructure\|^import infrastructure" src/*/domain/ src/*/usecases/ \
  && echo "DIP 違反: 上位が下位を import している" || echo "OK"
```

詳細は [ddd-application-layer](../ddd-application-layer/SKILL.md) 第 5 節。

## やりすぎを戻す

**抽象は、実際に差し替えたか、テストで差し替えているときだけ残す。** どちらでもなければ
消してよい。新しく抽象を足すときも、この基準に当てる。

| 症状 | 何が起きているか |
| --- | --- |
| 実装が 1 つしかない抽象が大量にある | 起きていない変更に備えている |
| 1 つの機能追加で 5 ファイル触る | 割りすぎ。概念の輪郭をまたいでいる([ddd-supple-design](../ddd-supple-design/SKILL.md)) |
| テストがモックだらけで、何を検証しているか読めない | 抽象が多すぎる。フェイクで足りないか疑う |
| 実装を追うのに 4 ファイル開く | 間接化が深い |
| 抽象の名前が `IXxx` / `XxxImpl` だけ | 概念ではなく機械的に分けている |

## チェックリスト

- [ ] SRP: 変更理由で測った。fat view / fat model / 巨大な `utils.py` がない
- [ ] OCP: 同じ形の分岐が 2 箇所目に出たときだけ拡張点を作った
- [ ] LSP: メソッドの無効化も `isinstance` 分岐もない。マルチテーブル継承を使っていない
- [ ] ISP: 抽象を使う側が定義し、使わないメソッドが混ざっていない
- [ ] DIP: usecase とドメインが具象を生成していない。選択は composition root、import の向きは CI で検査
- [ ] どの抽象にも、差し替えた実績かテストでの差し替えがある
