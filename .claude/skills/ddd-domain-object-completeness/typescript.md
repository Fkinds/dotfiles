# TypeScript での書き方

[SKILL.md](SKILL.md) の規則を TypeScript で書くときの対応。規則は同じで、書き方だけが違う。
TypeScript のリポジトリで、値オブジェクト・エンティティ・集約を書くときに読む。型の書き方
(ブランド型、深い `readonly`、ユニオン)は [typescript-type-design](../typescript-type-design/SKILL.md)。

TypeScript 6.0 と typescript-eslint 8.77 で確かめた。

| 目的 | Python | TypeScript |
| --- | --- | --- |
| 1 つの値の値オブジェクト | `@dataclass(frozen=True)` と `__post_init__` | ブランド型と、検証して `throw` する生成関数 |
| 複数の値の値オブジェクト | 同上 | `readonly` なオブジェクト型にブランドを付け、生成関数で作る。振る舞いはモジュール関数 |
| 値の等価性 | `dataclass` の `__eq__` | 1 つの値はブランド型のまま `===`。複数の値は比較関数を書く。`===` は参照を比べる |
| エンティティ・集約 | `Entity` を継承し、`eq=False` | class。偽造を止める `declare private` のフィールドを 1 つ持ち、コンストラクタで検証して保持し、名前を付けた `static` で生成する |
| エンティティの等価性 | `id` による `__eq__` | `equals(other)` で `id` を比べる。`===` は参照を比べる |
| 不変 | `frozen=True` | フィールドを深く `readonly` にする([typescript-type-design](../typescript-type-design/SKILL.md) 第 6 節) |
| 「変化」 | `dataclasses.replace` | 新しいインスタンスを返すメソッド |
| 復元 | コンストラクタを直接呼ぶ | 同じ。公開したコンストラクタを通す |

```ts
export class Order {
  declare private readonly brand: "Order"; // 同じ形のオブジェクトを Order として渡させない
  readonly id: OrderId;
  readonly status: OrderStatus;
  readonly lines: readonly [OrderLine, ...OrderLine[]];

  // 検証と保持だけ。リポジトリからの復元もここを通る
  constructor(props: { id: OrderId; status: OrderStatus; lines: readonly [OrderLine, ...OrderLine[]] }) {
    if (props.status === "shipped" && props.lines.some((line) => line.backordered)) {
      throw new InvariantViolation("取り寄せ中の明細がある注文は出荷済みにできない");
    }
    this.id = props.id;
    this.status = props.status;
    this.lines = props.lines;
  }

  static place(props: { id: OrderId; lines: readonly [OrderLine, ...OrderLine[]] }): Order {
    return new Order({ ...props, status: "placed" });
  }

  cancel(): Order {
    if (this.status === "shipped") throw new OrderAlreadyShipped(this.id);
    return new Order({ id: this.id, status: "cancelled", lines: this.lines });
  }

  equals(other: Order): boolean {
    return this.id === other.id;
  }
}
```

- コンストラクタを `private` にしない。クラスの外のリポジトリが復元に使えなくなり、検証を迂回する
  復元専用の生成経路が要るようになる(SKILL.md 第 1 節、
  [ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md) 第 8 節)。
- TS は型を構造で比べるので、そのままでは同じ形のただのオブジェクトを `Order` として渡せてしまう。
  `private` のメンバーを持つ class は、その class の宣言から来た型としか互換にならないので、
  ただのオブジェクト・`Readonly<Order>` のような mapped type・スプレッドのどれで渡しても tsc が止める。
  `declare` なので JS には何も出ず、読まなくても `noUnusedLocals` は指摘しない。typescript-eslint の
  `no-unused-private-class-members`(`all` にだけある)を有効にしているなら、この行に理由を書いた
  disable コメントを付ける。`#` のフィールドで同じことをすると、`noUnusedLocals` と ESLint の
  `no-unused-private-class-members`(`eslint:recommended` にある)の両方が指摘する。typescript-eslint の
  `no-unsafe-class-instance-assignment` は、mapped type とスプレッドを素通しする(8.77 で確かめた)。
- 状態は `readonly` の公開フィールドに持つ。`#` のフィールドに持つと、vitest の `toEqual` が比べず、
  中身の違うインスタンスを等しいと判定する(vitest 5.1 で確かめた)。
- フィールドに `readonly` を付けると、メソッドが `this` を書き換えることも型エラーになる。
- 値オブジェクトとエンティティの型を、zod の `z.infer` や `.brand()` のようなライブラリの型で作らない。
  ドメイン層を外部のライブラリに依存させない(SKILL.md 冒頭、
  [dto-domain-mapping](../dto-domain-mapping/SKILL.md) 第 7 節)。
- 値オブジェクトをブランド型にするのは、外から来た値を検証してそのまま渡せ、構造の比較でも
  取り違えないから。振る舞いを持つエンティティと集約だけを class にする(SKILL.md 第 4 節)。

```ts
export type Money = { readonly amount: bigint; readonly currency: CurrencyCode } & { readonly __brand: "Money" };

export function money(amount: bigint, currency: CurrencyCode): Money {
  if (amount < 0n) throw new InvariantViolation("金額は 0 以上");
  // eslint-disable-next-line @typescript-eslint/no-unsafe-type-assertion -- ブランドを付けるのは生成関数だけ
  return { amount, currency } as Money;
}

export function equalsMoney(a: Money, b: Money): boolean {
  return a.amount === b.amount && a.currency === b.currency;
}
```

金額・日時・ID の TS での表し方は、まだここに書いていない。規則は
[ddd-modeling-primitives](../ddd-modeling-primitives/SKILL.md) にある。
