---
name: guarantee-map
description: 守りたい性質ごとに、型・実行時の検査・例外・動的テスト・DB 制約・レビューのどれが担保し、いつ止まり、何を素通しするかを表にして、穴と見かけだけの担保を見つける。「何が何を担保しているか」「このテストは何を担保しているか」「型で守れるか」と聞かれたとき、テストや検査を足すか迷うときに使う。テストケースの導き方は test-design-techniques、層ごとのテストは ddd-testing-strategy、不変条件の置き場所は ddd-domain-object-completeness、Django の検証との二重化は ddd-django-pitfalls を使う。
---

# guarantee-map

守りたい性質ごとに、何がそれを止め、いつ止まり、何を素通しするかを表にする。「テストがある」
「型が付いている」だけでは、担保の説明にならない。どの性質を、どの段階で、どの経路について
止めるかまで言えて、はじめて担保と呼べる。

1 つの振る舞いにテストケースを何件どう導くかは
[test-design-techniques](../test-design-techniques/SKILL.md)、層ごとに何をテストするかは
[ddd-testing-strategy](../ddd-testing-strategy/SKILL.md)、Django でルールをどこに書くかは
[ddd-django-pitfalls](../ddd-django-pitfalls/SKILL.md) 第 5 節。

## 手順

1. 守りたい性質を、1 行に 1 つ挙げる。「このテストは何を担保しているか」と聞かれても、仕組みから
   始めず、そのテストが守ろうとしている性質から書く。
2. 性質ごとに、それを止めうる仕組みをすべて挙げ、第 1 節の表を埋める。
3. 穴と見かけだけの担保に印を付ける(第 3 節)。
4. 二重の担保を整理する(第 4 節)。
5. 穴を埋める候補を、推奨と一緒に見せる(第 5 節)。どれを採るかはエンジニアが決める。

## 1. 表の形

例は「注文の数量は 1 以上」。

| 性質 | 何が止めるか | いつ止まるか(第 2 節) | 素通しする経路・入力 |
| --- | --- | --- | --- |
| 数量は 1 以上 | `Quantity` の `__post_init__` | 構築時 | `Quantity` を通らない書き込み(admin、`QuerySet.update()`、別のアプリ) |
| 〃 | DB の CHECK 制約 | 書き込み時 | なし |
| 〃 | `Quantity(value=0)` が落ちるテスト | 動的テスト | 試していない入力(負の数)。止めるのは、`__post_init__` の検査を消す変更 |
| 〃 | 引数の型 `int` | 静的解析 | 0 と負の数。何も止めていない |

- すべての書き込みを覆うのは CHECK 制約だけ。コードの側の検査は、そのコードを通る経路にしか
  効かない([db-transaction-concurrency](../db-transaction-concurrency/SKILL.md) 第 2 節)。
- 引数の型を `int` から `Quantity` にすると、構築を通っていない値を型検査で止められる
  ([ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md) 第 5 節)。

**動的テストは、性質を直接は担保しない。** 止めるのは、性質を止める仕組みを壊す変更で、確かめるのは
試した入力だけ。止める仕組みが無く動的テストだけがある性質は、試していない入力と経路を素通しする。
動的テストの行には、何の仕組みが働くことを確かめているかを書く。

## 2. いつ止まるか

静的解析・動的テスト・レビューの名前は ISO/IEC/IEEE 29119-1 と JSTQB の用語に合わせる。テストは
静的テストと動的テストの両方を指す。動的テストはテスト対象を実行して評価するテスト(29119-1 の
3.29)で、レビューと静的解析は実行しない静的テストに当たる。

| 段階 | 止まる時点 | 覆う範囲 | 素通しの典型 |
| --- | --- | --- | --- |
| 静的解析(型検査・lint) | 編集中と CI | 型やルールで表したことについて、すべての経路 | `Any`、`cast`、`# type: ignore`、検査の対象外のファイル |
| 動的テスト | 開発中と CI | 試した入力 | 試していない入力と経路 |
| レビュー・規約 | マージの前 | 人が気付いた範囲 | 見落とし |
| import・起動時 | モジュールを読み込んだとき(テストの収集を含む) | そのモジュールを読み込むすべての実行 | 実行時に組み立てるもの |
| 構築時・呼び出し時の検査 | 実行時 | 検査を通る経路 | 検査を迂回する生成と書き込み |
| 書き込み時(DB 制約) | 書き込んだとき | その DB へのすべての書き込み | 制約で書けない規則 |
| 気付くだけ(例外の通知、監視、マージ後の定期実行) | 起きたあと | 止めない | — |
| 何もない | — | — | すべて |

PR を止めない静的解析と動的テストは、その 2 つの行に数えない。手元で走らせるだけのものは、人が
走らせたときにしか効かないので「レビュー・規約」の行に、マージ後に定期で走らせるものは「気付くだけ」
の行に数える。

## 3. 穴と見かけだけの担保

- 穴: 「何もない」「気付くだけ」「レビュー・規約」の行しか無い性質。
- 見かけだけの担保: 担保しているように見えて、その性質をほとんど止めないもの。表では、
  「素通しする経路・入力」にその性質の大半が入る行になる。

他のスキルに無いものを挙げる。

| 仕組み | 止めるもの | 素通しするもの |
| --- | --- | --- |
| `@runtime_checkable` の `isinstance` | メソッドの名前が無いこと | 引数と戻り値の違い |
| `NewType` | 型検査で、元の型の値をそのまま渡すこと | 実行時の値。何も検査しない |
| frozen dataclass の `__post_init__` | `__init__` を通る構築と `dataclasses.replace` | `__init__` を通らない生成(`pickle` からの復元、`copy.copy`、`object.__new__`) |
| 例外クラスの ABC の抽象メソッド | 型検査で、その型を直接生成すること | 実行時の生成(`BaseException` は抽象を検査しない)と、`type[...]` を経た生成 |

他のスキルにあるもの:

- モックの呼び出しの検証、in-memory フェイク、`Entity` の `==`、SQLite で回すテストは
  [ddd-testing-strategy](../ddd-testing-strategy/SKILL.md) 第 4・5 節。
- カバレッジは [test-design-techniques](../test-design-techniques/SKILL.md) 第 10 節。
- 入口の検証(serializer、form)は [ddd-django-pitfalls](../ddd-django-pitfalls/SKILL.md) 第 5 節。
- 確かめてから挿入するのは [db-transaction-concurrency](../db-transaction-concurrency/SKILL.md) 第 2 節。
- `assert` 文と `python -O` は [ddd-supple-design](../ddd-supple-design/SKILL.md) 第 3 節。
- 検証を迂回する専用の生成経路を作らないことは
  [ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md) 第 8 節。

## 4. 二重の担保

覆う範囲を比べて決める。

| 場合 | 扱い | 例 |
| --- | --- | --- |
| 互いに、相手が素通しするものを止めている | 両方残す | `Quantity` は、DB に書かない計算の中でも 0 を観測させない。CHECK 制約は、`Quantity` を迂回した書き込みを止める |
| 片方の覆う範囲が、もう片方に含まれる | 狭いほうを消す | 挿入の前の `exists()`。一意制約が同じ書き込みをすべて止める([db-transaction-concurrency](../db-transaction-concurrency/SKILL.md) 第 2 節)。振る舞いのテストが通れば通る getter のテスト([ddd-testing-strategy](../ddd-testing-strategy/SKILL.md) 第 7 節) |

狭いほうを消す前に、それにしか無い役目が無いかを見る。あれば残し、その役目を表に書く。ただし、
`full_clean()`・validators・入口のリクエストの型(pydantic・serializer・form)と `__post_init__` には、
役目があっても同じルールを書かず、置き場所を分ける
([ddd-django-pitfalls](../ddd-django-pitfalls/SKILL.md) 第 5 節)。

## 5. 穴の埋め方

- 埋める候補ごとに、止まる段階、覆う範囲、コスト(書く量、読む量、実行時間)を添え、推奨を 1 つ
  出す。
- 推奨の既定は、すべての経路を覆う段階のうち、止まる時点が最も早いもの。型で表せるなら型
  ([ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md) 第 5 節)、
  表せないなら構築時の検査(同 第 1 節)、同時実行やコードを通らない書き込みが絡むなら DB の制約
  ([db-transaction-concurrency](../db-transaction-concurrency/SKILL.md) 第 2 節)。
- コストが見合わず、遅い段階を推奨するときは、その理由を添える。
- 埋めずに残すと決めた穴は、「何もない」の行として表に残す。

## チェックリスト

- [ ] 仕組みからではなく、守りたい性質から書き始めた
- [ ] 性質ごとに、止まる段階と、素通しする経路・入力を書いた
- [ ] PR を止めない静的解析と動的テストを、その 2 つの行に数えていない
- [ ] 動的テストの行に、どの仕組みが働くことを確かめているかを書いた
- [ ] 穴と見かけだけの担保に印を付けた
- [ ] 二重の担保は覆う範囲を比べ、相手に含まれて別の役目も無いほうを消した
- [ ] 穴を埋める候補に段階とコストを添え、推奨を出して判断を仰いだ
