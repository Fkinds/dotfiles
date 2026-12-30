---
name: dto-domain-mapping
description: 境界を越えるデータ(リクエスト・Command・Output・レスポンス)の DTO と、値オブジェクトとの変換の場所と向きを決める指針。DTO と値オブジェクトの役割で迷うとき、`from_domain` の置き場所を決めるとき、DTO に検証やメソッドが増えてきたとき、入口の型・Command・値オブジェクトの分担を整理するとき、DRF の serializer と pydantic の使いどころを決めるときに使う。usecase の組み立ては ddd-application-layer、値オブジェクトの作り方は ddd-domain-object-completeness を使う。
---

# DTO とドメインの変換

DTO は「境界を越えて運ぶ形」、値オブジェクト(VO)は「ドメインの意味と規則を守る型」。
目的が違うので、同じクラスに兼ねさせない。

関連: usecase の入出力の位置づけは [ddd-application-layer](../ddd-application-layer/SKILL.md) 第 4 節、
入口の責務は [adapter-design](../adapter-design/SKILL.md) 第 1 節、
VO の作り方は [ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md)、
DB との変換は [data-source-patterns](../data-source-patterns/SKILL.md)。

## 1. 境界ごとに形を分ける

| 形 | 置き場所 | 中身 | 検証 |
| --- | --- | --- | --- |
| リクエスト | interfaces | JSON の項目(pydantic のモデル) | 形式(型・必須・長さ)だけ |
| Command | usecases | プリミティブ。usecase の入力 | なし |
| Output | usecases | プリミティブ。usecase の出力 | なし |
| レスポンス | interfaces | Output を JSON にした dict | なし |
| 値オブジェクト | domain | ドメインの値 | 不変条件(生成時) |
| 永続化モデル | infrastructure | テーブルの行 | 制約 |

形が似ていても、境界が違えば別の型にする。1 つの型を複数の境界で使い回すと、片方の都合で
変えたときにもう片方が壊れる(API の項目名を変えたら DB のカラムも動く、など)。

## 2. 変換は 1 方向・1 か所

```text
リクエスト ─→ Command ─→ [usecase 内] VO ─→ ドメイン ─→ Output ─→ レスポンス
 pydantic     入口が詰める    生成で検証        振る舞い    from_domain    view が dict 化
```

- 入口(view): `request.data` をリクエストの型でパースし、その値を Command に詰め替えるだけ。
- usecase: Command のプリミティブを VO に変換する。ここで不変条件が効く。
  Command にドメインの型を持たせない。入口がドメインの生成を知ることになり、境界が薄くなる。
- 出力: `Output.from_domain(...)` を Output 側に置く。依存は外から内へ向くので、
  ドメインに `to_dto()` を生やさない(ドメインが DTO を知ってしまう)。
- Command に `to_domain()` を置かない。VO への変換は、失敗の扱いや、リポジトリでの参照解決を
  伴う。これは usecase の仕事なので、Command は純粋なデータのまま保つ。

VO の生成で出る `ValueError` は、ドメイン例外のまま上げ、入口で HTTP に変換する
([ddd-application-layer](../ddd-application-layer/SKILL.md) 第 6 節)。

## 3. 検証の分担

| 検証 | 置き場所 | 例 |
| --- | --- | --- |
| 形式 | 入口のリクエストの型 | `amount` が整数か、必須か |
| 業務ルール | VO・エンティティの生成 | `Money` は負にならない、通貨が 3 文字 |

同じルールを入口の型と VO の両方に書かない。二重になると、片方だけ直して食い違う
([ddd-django-pitfalls](../ddd-django-pitfalls/SKILL.md) 第 5 節)。形式で弾けないものは
VO の生成に任せ、入口の型は通す。

## 4. DTO の書き方

```python
@dataclass(frozen=True, kw_only=True)
class OrderLineOutput:
    sku: str
    quantity: int


@dataclass(frozen=True, kw_only=True)
class PlaceOrderOutput:
    order_id: str
    status: str
    lines: tuple[OrderLineOutput, ...]
    placed_at: datetime

    @classmethod
    def from_domain(cls, order: Order) -> "PlaceOrderOutput":
        ...
```

- `frozen` の dataclass。転送中に書き換わらないようにする。
- フィールドはプリミティブ、または別の DTO。VO を入れると呼び出し側が VO のメソッドに
  依存し、ドメインの型が境界を越える。enum は値の `str` にする。
- 日時は `datetime` のまま持ち、文字列にするのは view。形式はレスポンスの関心。
- 持ってよいメソッドは `from_domain` のような詰め替えだけ。計算や判定が増えたら、それは
  DTO ではなくドメインの振る舞い。
- 同じ形でも usecase ごとに DTO を持つ。共通にしてよいのは、小さく安定した部品(`MoneyOutput` など)だけ。

## 5. 混同のサイン

| 兆候 | 起きていること | 直す先 |
| --- | --- | --- |
| DTO に検証や業務の `if` がある | DTO が VO / ドメインの役割を持っている | VO・エンティティへ移す |
| VO に `from_json` / `to_dict` がある | VO が転送形式を知っている | 変換を Output / view へ出す |
| 同じクラスをドメインと API の両方で使う | 境界が 1 つしかない | 境界ごとに型を分ける |
| usecase が `request.data` やリクエストのモデルを受ける | 入口の形が内側に入っている | Command にして渡す |
| Command にドメインの型(VO)が入っている | 入口がドメイン生成を知っている | プリミティブに戻す |

## 6. DTO を作らない場面

- 業務ロジックがほぼ無い CRUD。境界を引かず、DRF の `ModelSerializer` で足りる
  ([clean-architecture-boundaries](../clean-architecture-boundaries/SKILL.md)、
  [domain-logic-patterns](../domain-logic-patterns/SKILL.md))。この指針の対象外。
- 一覧・検索の読み取り。query service が表示用の DTO を直接返し、集約を経由しない
  ([ddd-read-model-cqrs](../ddd-read-model-cqrs/SKILL.md))。

## 7. Python での型の選び方

選ぶ基準は、その型が外から来た未検証のデータを受けるかどうか。

| 形 | 選ぶもの | 理由 |
| --- | --- | --- |
| リクエスト | pydantic のモデル(interfaces だけ) | 型変換と形式検証が本業。ORM に結びつかない |
| Command・Output | `frozen` の dataclass | 検証済みのデータを運ぶだけ。外部依存を持ち込まない |
| VO・エンティティ | `frozen` の dataclass。不変条件は `__post_init__` | ドメイン層は stdlib だけに依存する |
| レスポンス | view が Output を dict にして返す | 変換用の型を足さない |

- DRF の serializer は、ドメインモデルを選んだ機能では使わない(既定)。理由は 2 つ。
  入力の検証と出力の整形を 1 つのクラスが兼ねるので、リクエストと Output とレスポンスの境界が
  1 つに潰れる。そして OpenAPI を定義先行にする(次の項目)なら、リクエストの型は pydantic の方が
  定義から生成しやすい。`ModelSerializer` はさらに、`save()` が ORM へ直接書くので、
  ドメインの規則を迂回する経路にもなる(呼ばなければ起きない)。
  DRF は view・ルーティング・認証・権限・ページネーションに使い続ける。
- 代わりに失うのは、serializer から OpenAPI を生成する仕組み(drf-spectacular など)。そこで
  定義先行にする。OpenAPI の YAML を単一の情報源にして、実装を契約テストで検証する
  (schemathesis など。[api-lifecycle](../api-lifecycle/SKILL.md) 第 4 節)。
  リクエストの pydantic モデルは、定義から生成する(datamodel-code-generator など)か、
  テストで定義との一致を確かめる。レスポンスは Output と定義が別々に書かれるので、
  契約テストで一致を検証する。手で別々に書いて検証しないと、二重管理になる。
- pydantic のモデルは入口に閉じる。usecase に渡さず、入口で Command に詰め替える。
  validator に業務ルールを書かない。
- attrs はドメイン層では使わない。stdlib だけに依存する方針に反し、slots は
  dataclass の `slots=True` で足りる。validator / converter が大量で手書きが目立つ場合でも、
  `__post_init__` に不変条件を 1 か所へ集める読みやすさを優先する。
  すでに attrs を使うコードベースに合わせる場合だけ、入口と infrastructure で使う。
- TypeScript でも同じ分担にする。リクエストは入口で `unknown` として受け、スキーマ(zod など)か
  検証関数で検証する。ドメイン層の型をライブラリの型(zod の `z.infer`・`.brand()` など)で作らない。
  理由は上の VO・エンティティの行と attrs の項目と同じで、ドメイン層を外部のライブラリに依存させない
  ため。検証の書き方は
  [typescript-type-design](../typescript-type-design/SKILL.md) 第 2 節。

## チェックリスト

- [ ] リクエスト・Command・Output・レスポンス・VO を、境界ごとに別の型にしている
- [ ] Command はプリミティブで、VO への変換は usecase の中にある
- [ ] `from_domain` は Output 側にあり、ドメインは DTO を import していない
- [ ] DTO に検証・業務判断がなく、VO に転送形式の知識がない
