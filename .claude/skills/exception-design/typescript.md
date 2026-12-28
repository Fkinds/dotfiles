# TypeScript での書き方

[SKILL.md](SKILL.md) の規則を TypeScript で書くときの対応。規則は同じで、書き方だけが違う。
TypeScript のリポジトリで、例外クラスを作るときと、例外を変換・記録する境界を書くときに読む。

TypeScript 6.0(`target` は ES2022)と typescript-eslint 8.77 で確かめた。

| 目的 | Python | TypeScript |
| --- | --- | --- |
| 基底 | `class DomainError(Exception)` | `class DomainError extends Error`。`TypeError` や `RangeError` を継承しない(SKILL.md 第 2 節の `ValueError` と同じ理由) |
| 型の名前 | クラス名がそのまま出る | 基底のコンストラクタで `this.name = new.target.name` を設定する。設定しないと、どの型でも `Error` と出る |
| 原因を繋ぐ | `raise X(...) from e` | `throw new X(..., { cause: e })`。サブクラスのコンストラクタは `options` を `super` に渡す |
| 情報を持たせる | 属性 | `readonly` のプロパティ |
| `code` の型 | SKILL.md 第 2 節 | 文字列リテラルのユニオン([typescript-type-design](../typescript-type-design/SKILL.md) 第 5 節) |
| 捕まえる | `except X` | `catch (e)` の `e` は `unknown`(strict)。`instanceof` で絞る |
| 変換は 1 か所 | DRF の exception handler | Hono の `app.onError`、Express のエラー処理ミドルウェアなど、境界の 1 か所 |
| Error 以外の `throw` | — | typescript-eslint の `only-throw-error` が止める |

```ts
type DomainErrorCode = "invariant_violation" | "insufficient_balance";

export abstract class DomainError extends Error {
  abstract readonly code: DomainErrorCode;

  constructor(message: string, options?: ErrorOptions) {
    super(message, options);
    this.name = new.target.name;
  }
}

export class InsufficientBalance extends DomainError {
  readonly code = "insufficient_balance";
  readonly required: Money;
  readonly available: Money;

  constructor(props: { required: Money; available: Money }, options?: ErrorOptions) {
    super(`残高不足: 必要 ${format(props.required)}, 残高 ${format(props.available)}`, options);
    this.required = props.required;
    this.available = props.available;
  }
}
```

- 基底に `abstract readonly code` を宣言すると、`code` を持たない具象クラスは型エラーになる(TS2515)。
  ただし効くのは、最初の具象クラスまで。それをさらに継承したクラスは、親の `code` を黙って受け継ぐ。
  どの型に `code` を持たせるかは SKILL.md の規則に従い、この素通しを点検で見る。
- `target` が ES2015 より前だと、`Error` を継承したクラスで `instanceof` が効かない。
- `new.target.name` はクラス名なので、minify で名前を潰すビルドでは読めなくなる。そのときは
  各クラスで `name` を文字列で設定する。

境界で `code` から HTTP ステータスなどを引く対応表は、`satisfies Record` で網羅させる。
`code` を足して対応表を直し忘れると、型エラーになる。

```ts
const DOMAIN_ERROR_STATUS = {
  invariant_violation: 422,
  insufficient_balance: 422,
} satisfies Record<DomainErrorCode, number>;
```
