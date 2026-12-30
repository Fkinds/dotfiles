# TypeScript での書き方

[SKILL.md](SKILL.md) の規則を TypeScript で書くときの対応。規則は同じで、書き方だけが違う。
TypeScript のリポジトリで、class を書く・レビューするときに読む。

TypeScript 6.0 と typescript-eslint 8.77 で確かめた。

| 目的 | Python | TypeScript |
| --- | --- | --- |
| 検証と保持 | `__post_init__` | `constructor`。フィールドはコンストラクタの外で宣言する。parameter properties は使わない([typescript-type-design](../typescript-type-design/SKILL.md) 第 7 節) |
| 分岐・変換・派生値の計算 | 業務上の名前を付けた `classmethod` | 業務上の名前を付けた `static` の関数(`Order.place`)。満たす条件は SKILL.md 第 2 節と同じ |
| 外部を読まない | `date.today()`、`settings` | `new Date()`、`Date.now()`、`Math.random()`、`process.env` をコンストラクタとメソッドで読まない。引数で受け取る |
| ID の採番 | `default_factory` | フィールドの初期化子に閉じてよい(`crypto.randomUUID()`)。理由は SKILL.md 第 2 節と同じ |
| `self` を書き換えない | `frozen=True` | フィールドに `readonly` を付ける。メソッドでの書き換えが型エラーになる |
| 配列・辞書のフィールド | `tuple`、`frozenset` | `readonly T[]`、`ReadonlyMap`、`ReadonlySet` |
| 「無い」を表す値 | `None` | `undefined` / `null`。意味は「無い」だけ(SKILL.md 第 5 節) |
| プライベートメソッド | `_method` | `#method` か `private`。2 段階の見方は SKILL.md 第 6 節と同じ |

- フィールドの `!:`(`name!: string`)は二段階初期化の印。初期化を後回しにすると tsc に伝えて
  いるので、準備前のオブジェクトを型検査が素通しする。構築に要る値はコンストラクタで受け取る。
  lint はこれを止めない。
- コンストラクタの `if` が `throw` で終わるなら検証、代入で終わるなら値を決めている。見分け方は
  SKILL.md 第 3 節と同じ。
