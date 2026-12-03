---
name: component-design
description: モジュール・パッケージ間の依存関係を設計する指針(凝集性、循環依存の解消、安定した方向への依存)。循環 import が出たとき、モジュール分割やディレクトリ構成を決めるとき、どの Django app にコードを置くか迷うとき、変更のたびに無関係なモジュールが壊れるときに使う。クラス単位の責務分割は solid-principles、フロントエンドの FSD のレイヤーは fsd-layers を使う。
---

# コンポーネント設計 (Component Design)

モジュール(パッケージ・Django app)の間の依存グラフの形を扱う。凝集・循環・安定度の原則の
定義は書かず、このリポジトリでの当て方を書く。個々のクラスは
[solid-principles](../solid-principles/SKILL.md)、層(domain / usecases / infrastructure)の
分け方は [ddd-application-layer](../ddd-application-layer/SKILL.md)、業務上の境界(コンテキスト)は
[ddd-bounded-context](../ddd-bounded-context/SKILL.md)。

## 1. 何を同じモジュールに入れるか(凝集性)

アプリケーション開発では「一緒に変わるものを一緒に」を優先する。「変更のたびに複数モジュールを
触る」状態が最も痛いから。「一緒に使われるものを一緒に」は利用者が外部にいるとき、「再利用の
単位で切る」はライブラリを作るときに優先する。

判定は「この変更で触るファイルは何個か」。1 つの業務変更で 5 モジュール触るなら、凝集性が
壊れている。

**トップレベルを技術種別(`models/` `serializers/` `views/`)で切らない。** 「注文に項目を
1 つ足す」で 3 ディレクトリを触ることになる。上位は関心で切り、その中を層で分ける
(`sales/domain/order.py`、`sales/usecases/place_order.py`、`sales/interfaces/views.py`)。

## 2. 循環依存を作らない

A → B → A の循環は、動いていても、どちらも独立してテスト・変更できなくする。

### 検出

```bash
# 直接的な相互 import を探す
grep -rn "^from sales\|^import sales" src/billing/ | head
grep -rn "^from billing\|^import billing" src/sales/ | head
# 両方に出たら循環

# ツールを使うなら(いずれか)
pydeps src --show-cycles
python -m pylint --disable=all --enable=cyclic-import src/
```

`TYPE_CHECKING` の中の import は、型注釈のためだけなら許容する。関数内 import や
`TYPE_CHECKING` で実行時の依存を隠しているなら、循環は消えていないので設計を直す。

### 解消の 4 通り

| 方法 | やること | 使いどころ |
| --- | --- | --- |
| 依存性逆転 | 片方が抽象(Protocol)を持ち、もう片方が実装する | 既定 |
| 共通部分を第 3 のモジュールへ | 両方が使うものを下位モジュールに抽出 | 共有される概念が実在するとき |
| イベントで切る | 直接呼び出しをドメインイベントに置き換える | 業務上「〜したら〜する」の関係 |
| 統合する | そもそも分けるべきでなかった | 常に一緒に変更されるとき |

コンテキストをまたぐ循環は、ほぼ常にイベントで切る
([ddd-domain-events](../ddd-domain-events/SKILL.md))。

## 3. 依存は「安定した方向」へ向ける

`interfaces → usecases → domain` の向きにし、domain が infrastructure を知らないようにする。

このリポジトリで問題になる「安定 + 具体」(皆が依存しているのに変えにくい)の典型は Django
モデル。全モジュールが import しているのにテーブル定義そのものなので、変更が重い。ドメイン
オブジェクトを挟んで依存を受け止める
([ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md))。
誰も使わない抽象(不安定 + 抽象)は削る。

## 4. Django app 間の依存

1 コンテキスト = 1 app を既定にする([ddd-bounded-context](../ddd-bounded-context/SKILL.md))。その上で:

- app 間で他の app の `domain/` を直接 import しない。公開する窓口(usecase / イベント /
  query service)だけを外に見せる。
- **他 app のモデルに `ForeignKey` を張らず、id だけを持つ。** Django では普通に張るが、張った
  時点で DB レベルの結合ができ、app を分離できなくなる。
- 共通コードは `common` / `shared` app へ置くが、業務ルールは入れない。「どこにも属さないから
  共通へ」を続けると、`common` が第 2 の巨大モジュールになる。
- `settings.INSTALLED_APPS` の順序に依存しない。

### 依存方向の検証

```bash
# ドメイン層が外側を import していないか(レイヤ違反)
grep -rn "^from \(infrastructure\|interfaces\|usecases\)" --include="*.py" src/*/domain/ \
  && echo "レイヤ違反" || echo "OK"

# app 間で domain を直接触っていないか
grep -rn "^from sales\.domain" --include="*.py" src/billing/ \
  && echo "app 境界違反" || echo "OK"
```

CI に入れておくと、レビューで指摘し続ける必要がなくなる。

## 5. 分けるかどうかの判断

分けるのは、変更理由が違う(別々の人・タイミングで変わる)、依存の向きを固定したい(層、
コンテキスト)、片方だけをテスト・再利用した実績がある、のどれかに当たるとき。常に一緒に
変更されるもの、「大きくなったから」だけのもの、「将来分けるかもしれない」ものは分けない。

モノリス内で境界を作ることから始める。ディレクトリと import ルールで十分。物理分離(別リポジトリ・
別サービス)は境界が安定してから判断する。最初からマイクロサービスに割ると、境界を間違えたときの
修正コストが跳ね上がる。

## チェックリスト

- [ ] 一緒に変わるものが同じモジュールにある。1 つの業務変更で触るモジュールが 1〜2 個に収まる
- [ ] 循環依存がない(grep か pydeps / pylint で確認した)。`TYPE_CHECKING` や関数内 import で隠していない
- [ ] domain が infrastructure を知らない。Django モデルへの直接依存をドメインオブジェクトで受け止めている
- [ ] app 間で他の `domain/` を直接 import せず、他 app のモデルに `ForeignKey` を張っていない
- [ ] `common` / `utils` に業務ルールが溜まっていない
- [ ] レイヤ違反・app 境界違反が CI で検査されている
- [ ] 分割の理由が「変更理由の違い」か「依存の向きの固定」で、物理分離は境界が安定してから
