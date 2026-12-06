# Drizzle での書き方

[SKILL.md](SKILL.md) の規則を、Drizzle(PostgreSQL)で書くときの対応。規則は同じで、
書き方だけが違う。TypeScript のリポジトリで、トランザクション・行ロック・一意制約に任せた
挿入を書くときに読む。

drizzle-orm 0.45 で確認した。

| 目的 | Django | Drizzle |
| --- | --- | --- |
| トランザクション | `transaction.atomic()` | `db.transaction(async (tx) => { ... })` |
| 分離レベル | 最初の文で `SET TRANSACTION ISOLATION LEVEL ...` | `db.transaction(fn, { isolationLevel: "serializable" })` |
| 一意制約に任せた挿入 | `IntegrityError` を受ける | `.onConflictDoNothing({ target })` か、SQLSTATE 23505 を受ける |
| 行ロック | `select_for_update(nowait=True)` | `.for("update", { noWait: true })`、`{ skipLocked: true }` |
| SQLSTATE | `e.__cause__.sqlstate` | `DrizzleQueryError` の `cause.code`(postgres.js) |
| コミットの後の送信 | `transaction.on_commit` | `db.transaction` の `await` が返ってから送る |

```ts
const rows = await tx
  .update(stock)
  .set({ quantity: sql`${stock.quantity} - ${n}` })
  .where(and(eq(stock.id, itemId), gte(stock.quantity, n)))
  .returning({ id: stock.id })
if (rows.length === 0) throw new OutOfStock(itemId)
```

- Drizzle はクエリのエラーを `DrizzleQueryError` に包み、ドライバのエラーを `cause` に入れる。
  `code` を直に見ても取れない。
- `onConflictDoNothing` は、衝突すると黙って挿入をやめる。挿入できたかは `.returning()` の
  件数で見る。
