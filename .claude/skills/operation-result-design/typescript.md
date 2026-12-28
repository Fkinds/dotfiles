# TypeScript での書き方

[SKILL.md](SKILL.md) 第 2・3 節の規則を TypeScript で書くときの対応。規則は同じで、書き方だけが
違う。TypeScript のリポジトリで、業務上の否定的な結果を返す関数を書くときに読む。

TypeScript 6.0 と typescript-eslint 8.77 で確かめた。

| 目的 | Python | TypeScript |
| --- | --- | --- |
| 方式 A(既定) | ドメインオブジェクトの状態 | 同じ |
| 方式 B | 名付けた dataclass を `\|` で並べ、`match` で分岐 | 判別用のフィールド(`kind`)を持つ型をユニオンで並べ、`switch` で分岐 |
| 分岐の網羅 | mypy / pyright の網羅の検査 | `switch-exhaustiveness-check`、戻り値の型、`default` の `assertNever`([typescript-type-design](../typescript-type-design/SKILL.md) 第 5 節) |
| 「該当なし」 | `None` | `undefined`。エラーと兼ねない |

```ts
type ReviewResult =
  | { readonly kind: "approved"; readonly application: Application }
  | { readonly kind: "rejected"; readonly application: Application; readonly reason: RejectionReason };

function describe(result: ReviewResult): string {
  switch (result.kind) {
    case "approved":
      return "承認";
    case "rejected":
      return `却下: ${result.reason}`;
  }
}
```

- `kind` の値は業務の言葉にする。`ok: true` / `ok: false` にすると、汎用の Result 型と同じく
  業務の意図が消える。
- 汎用の `Result<T, E>` は、自作もライブラリ(neverthrow など)も使わない(SKILL.md 第 3 節)。
