---
name: typescript-type-design
description: TypeScript で、規則を型検査と lint で止める書き方。型を設計するとき、外から来る値(fetch・JSON.parse・環境変数・フォーム)に型を付けるとき、any や as が増えてきたとき、状態やフラグの組み合わせで不具合が出るとき、enum を使うか迷うとき、switch の分岐漏れを型で止めたいときに使う。状態と遷移の設計そのものは ddd-state-transition、値オブジェクト・エンティティ・例外・結果型の TS での形は各スキルの typescript.md を使う。
---

# TypeScript の型の書き方

規則を、何が止めるかで書く。tsconfig と lint が止めるものは設定に任せ、ここにはそれが止めない
ものと、止めさせるための書き方を置く。止める段階の呼び方は
[guarantee-map](../guarantee-map/SKILL.md) 第 2 節に合わせる。

TypeScript 6.0 と typescript-eslint 8.77 で確かめた。例は、型を消すだけで JS になる構文で書く(第 7 節)。

ほかの TS での形は、観点別のスキルの補助ファイルにある。

| 書くもの | 読むもの |
| --- | --- |
| 値オブジェクト・エンティティ・集約 | [ddd-domain-object-completeness/typescript.md](../ddd-domain-object-completeness/typescript.md) |
| 例外 | [exception-design/typescript.md](../exception-design/typescript.md) |
| 結果型 | [operation-result-design/typescript.md](../operation-result-design/typescript.md) |
| クラスのコンストラクタ・static の生成関数 | [class-purity/typescript.md](../class-purity/typescript.md) |

## 1. 型検査と lint の設定

次の設定が、CI でマージの前に走り、失敗が残ることを前提にする。前提が崩れると、下の「止めるもの」は
レビュー・規約の段階に落ちる(guarantee-map 第 2 節)。

| 設定 | 止めるもの |
| --- | --- |
| tsconfig の `strict` | 暗黙の `any`、`null` / `undefined` の取り違え、`catch` で受けた値を `unknown` 以外で扱うこと。TS 6.0 からは書かなくても有効なので、`false` と書かない |
| tsconfig の `noUncheckedIndexedAccess` | 配列・`Record` の添字アクセスが `undefined` を返しうることの無視 |
| tsconfig の `erasableSyntaxOnly` | `enum`、parameter properties、実行時のコードを持つ `namespace`(第 7 節) |
| typescript-eslint の `strictTypeChecked` | `any`、非 null 断定(`user!.name` の後置の感嘆符)、`@ts-ignore`、Error 以外の `throw`、数値の `enum` への `number` の代入、class の型に、その class で作っていない値を渡すことの一部(`no-unsafe-class-instance-assignment`。下の注) |
| `@typescript-eslint/switch-exhaustiveness-check` | ユニオンの switch の分岐漏れ。`default` があっても漏れを指摘する |
| `@typescript-eslint/no-unsafe-type-assertion` | 型を狭める `as`。ブランド型の偽造(第 3 節) |

- 最後の 2 つは `strictTypeChecked` に入っていない(`all` にだけある)。個別に有効にする。
- `no-unsafe-class-instance-assignment` は、`Readonly<Order>` のような mapped type を通した値と、
  スプレッドで渡した値を素通しする(8.77 で確かめた)。偽造させたくない class は、`declare private` の
  フィールドで tsc に止めさせる([ddd-domain-object-completeness/typescript.md](../ddd-domain-object-completeness/typescript.md))。
- `exactOptionalPropertyTypes` は勧めるが、必須にしない。「キーが無い」と「`undefined` が入っている」を
  分けられるが、既存のコードでは直す箇所が多くなりやすい。
- lint を無効にするときは、disable コメントに理由を書く。無効にした箇所は点検の対象になる。
- zod などのスキーマ検証ライブラリは、無いリポジトリに入れることを勧めない。第 2 節の書き方で足りる。

## 2. 外から来る値は `unknown` で受けて検証する

`fetch` / `JSON.parse` / `localStorage` / URL の検索パラメータ / 環境変数 / フォームの値は、
型を付けただけでは何も検査されない。`unknown` で受け、検証してから型の付いた値にする。
DB から読んだ値も、カラムの型より狭い型を付けるなら同じ。ブランド型は、第 3 節の生成関数を通して
付ける。ユニオンは、ORM がスキーマから付けた型を実行時に確かめないので(Drizzle の `text` / `varchar` /
`char` の `enum` や `$type<T>()` など)、読んだときに検証する。DB の CHECK 制約や enum 型があっても
省かない。制約が止めるのは書き込みで、既存の行(PostgreSQL の `NOT VALID` で足した制約)、表現の違い
(`char(n)` の空白埋め)、コードのユニオンと DB の値の集合のずれは、読む側でしか止まらない。

- スキーマ検証ライブラリがあれば、スキーマから型を導く(zod なら `Schema.parse` と
  `z.infer<typeof Schema>`)。検証と型が 1 か所にあるので、二重に書いてずれることが無い。
  スキーマをどの層に置くか、ドメイン層の型をどう作るかは、境界ごとの型の分け方として
  [dto-domain-mapping](../dto-domain-mapping/SKILL.md) 第 7 節が決める。
- 無ければ、`unknown` を受けて型の付いた値を返す検証関数を手で書き、その関数を動的テストで
  確かめる。
- 型述語(`v is X`)とアサーション関数(`asserts v is X`)を、外から来る値の検証に使わない。
  本体の正しさは検査されず、`v.length > 0` で `v is Status` と言い切れてしまう(tsc 6.0 で確かめた)。
  見かけだけの担保になる(guarantee-map 第 3 節)。型述語は、判別用のフィールドを見るだけのように、
  判定が型だけで決まる絞り込みに限る。
- API の型を、コード生成と手書きの両方で持たない。片方を変えたとき、もう片方は黙ってずれる。

## 3. 意味の違う値はブランド型で分ける

`userId: string` と `orderId: string` は代入できてしまう。生成関数だけが作れるブランド型にする。

```ts
type UserId = string & { readonly __brand: "UserId" };

export function parseUserId(value: string): UserId {
  if (!/^usr_[0-9a-z]{20}$/.test(value)) throw new InvalidUserId(value);
  // eslint-disable-next-line @typescript-eslint/no-unsafe-type-assertion -- ブランドを付けるのは生成関数だけ
  return value as UserId;
}
```

- zod があれば `z.string().regex(...).brand<"UserId">()` にすると、`as` が要らない。ドメイン層で
  使ってよいかは dto-domain-mapping 第 7 節。
- 生成関数の外で `as UserId` と書くと、`no-unsafe-type-assertion` が止める。正当な `as` は、
  理由を書いた disable コメントの 1 か所に集まる。
- ブランドは型の上にしか無い。実行時の値はただの `string` なので、外から来た値は第 2 節で検証する。
- テンプレートリテラル型(`` `usr_${string}` ``)は前置きしか見ない。後ろは何でも通るので、
  ブランド型の代わりにしない。

値オブジェクトの生成と振る舞いの置き方は
[ddd-domain-object-completeness/typescript.md](../ddd-domain-object-completeness/typescript.md)。

## 4. あり得ない状態を型で作れなくする

| 症状 | 書き方 |
| --- | --- |
| `boolean` が 2 つ以上あり、矛盾する組み合わせを作れる(`isLoading` と `isError`) | 判別用のフィールドを持つユニオン |
| `?` が多く、どの組み合わせが正しいのか読めない | 〃 |
| 状態でしか意味の無いデータが、平らに並んでいる | 〃 |
| 「1 件以上」の規則がある | 空でない配列 `readonly [T, ...T[]]` |
| 「どちらか一方だけ」の規則がある | `{ email: string; phone?: never } \| { phone: string; email?: never }` |
| 状態ごとに呼べる操作が違う | 型引数で状態を表す(下) |

```ts
type Loaded<T> =
  | { readonly status: "loading" }
  | { readonly status: "failed"; readonly error: LoadError }
  | { readonly status: "loaded"; readonly data: T };

type Order<S extends "draft" | "confirmed"> = { readonly id: OrderId; readonly state: S };
declare function confirm(order: Order<"draft">): Order<"confirmed">;
```

型引数は、メンバーで使う。使わないと構造の比較で無視され、`Order<"draft">` を
`Order<"confirmed">` にそのまま代入できる(tsc 6.0 で確かめた)。使っていない型引数は
`strictTypeChecked` の `no-unused-vars` が止める。

どれも、外から来た値と `as` は素通しする。ドメインオブジェクトの状態と遷移の設計そのもの
(フラグを畳む、遷移表)は [ddd-state-transition](../ddd-state-transition/SKILL.md)。そこで `Enum` と
書かれたものは、TS では第 5 節のユニオンにする。

## 5. 列挙は文字列リテラルのユニオンにし、網羅を型で検査する

```ts
export const STATUSES = ["active", "suspended", "closed"] as const;
export type Status = (typeof STATUSES)[number];

export function assertNever(value: never): never {
  throw new Error(`想定していない値: ${String(value)}`);
}
```

- zod があれば、同じ配列から `z.enum(STATUSES)` を作る。
- switch の網羅は、`switch-exhaustiveness-check` と、値を返す関数の戻り値の型(分岐が漏れると
  TS2366)で止める。`default` では `assertNever(value)` を呼ぶ。
- 対応表は `satisfies Record<Status, string>` で書く。値を足すと、キーの不足が型エラーになる。
  余分なキーも型エラーになる。`Partial<Record<...>>` にすると不足を素通しする。
- 遷移表([ddd-state-transition](../ddd-state-transition/SKILL.md) 第 2 節)は
  `Readonly<Record<Status, readonly Status[]>>` で書く。状態を足して表を直し忘れると型エラーになる。
- TS の `enum` は使わない。型を消すだけで動く構文ではないから(第 7 節)。

| 守りたいこと | 止めるもの | 段階 | 素通しするもの |
| --- | --- | --- | --- |
| ユニオンに値を足したとき、分岐と対応表が漏れない | lint、TS2366、`satisfies Record` | 静的解析 | lint を走らせない CI |
| 型を素通りした値(検証していない外部データ、`as`)が来ても、黙って進まない | `assertNever` の `throw` | 実行時 | `default` で別の値を返して握り潰す書き方 |

## 6. 不変は深い `readonly` で書く

- `readonly items: Item[]` は浅い。`items.push(...)` が通る(tsc 6.0 で確かめた)。
  `readonly items: readonly Item[]`、`ReadonlyMap`、`ReadonlySet` まで書く。
- `Readonly<T>` も 1 段しか効かない。入れ子のオブジェクトは、その型でも `readonly` にする。
- どれも静的解析の段階だけで、実行時の書き換えは止めない。`Object.freeze` も浅い。
- 「変化」は、新しい値を返して表す。

## 7. 型を消すだけで JS になる構文で書く

`enum`、parameter properties(`constructor(readonly value: string)`)、実行時のコードを持つ
`namespace`、`import x = require(...)` を使わない。Node は型を消すだけで TS を動かせるので、
この書き方ならそのまま動く。tsconfig の `erasableSyntaxOnly` で止める。class のフィールドは、
コンストラクタの外で宣言する。

## 8. 型で意味を伝える

- 意味の違う値が同じプリミティブ型になっていないか(第 3 節)。
- `T | null` / `T | undefined` の `null` が何を意味するか、呼び出し側から読めるか。意味は
  「無い」だけにする([class-purity](../class-purity/SKILL.md) 第 5 節)。取れなかったことは
  結果型か例外で表す。
- ジェネリクスに `extends` の制約があるか。無いと呼び出し側で何でも通る。
- 汎用の `Result<T, E>` を使っていないか([operation-result-design](../operation-result-design/SKILL.md) 第 3 節)。

## チェックリスト

- [ ] 第 1 節の設定が有効で、CI がマージの前に走らせている
- [ ] 外から来る値を `unknown` で受け、検証してから型を付けている。型述語で済ませていない
- [ ] 意味の違う値をブランド型で分け、ブランドを付ける `as` は生成関数の 1 か所だけ
- [ ] あり得ない組み合わせを作れる型が無い。状態を表す型引数をメンバーで使っている
- [ ] 列挙は文字列リテラルのユニオンで、switch と対応表が網羅されている
- [ ] `readonly` が配列と入れ子まで届いている
- [ ] `enum`・parameter properties・実行時のコードを持つ `namespace` を使っていない
