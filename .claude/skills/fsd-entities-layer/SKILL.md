---
name: fsd-entities-layer
description: Feature-Sliced Design (FSD) の entities レイヤーの設計指針。entities にコードを置こうとしているとき、ドメインの型やスキーマの置き場所に迷うとき、entity 同士が参照し合って cross-import になったとき(@x 記法)、entity が肥大化してきたときに使う。
---

# FSD: entities レイヤー

業務ドメインの名詞を表すスライス。レイヤーの選び方と依存ルールは
[fsd-layers](../fsd-layers/SKILL.md)。操作(動詞)は
[fsd-features-layer](../fsd-features-layer/SKILL.md)、ドメイン非依存の基盤は
[fsd-shared-layer](../fsd-shared-layer/SKILL.md)。ドメインオブジェクトの中身の設計
(不変条件、値オブジェクト)は
[ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md)。

## 1. スライスの単位

業務の人が使う名詞 1 つにつき 1 スライス(`project` / `user` / `schedule`)。

```text
entities/project/
├── model/      # types.ts(Project, ProjectStatus)、schema.ts(実行時検証)、selectors.ts(派生値)
├── api/        # queries.ts(取得系)
├── ui/         # ProjectCard.tsx、ProjectStatusBadge.tsx
└── index.ts
```

作る条件は、2 つ以上の feature / page から参照される(または参照されることが確実)こと。
型だけなら `model/` だけのスライスにし、`ui/` を無理に作らない。

作らない判断:

- 1 つの feature の中でしか出てこない名詞は、その feature の `model/` に置く。entity に
  すると、使われないスライスの変更コストだけが残る。
- **API のレスポンス形をそのまま写しただけのものは entity にしない。** それはサーバーの
  都合で、ドメインの語彙ではない。使う側で必要な形に変換する。

## 2. `model` — 型・スキーマ・ドメインロジック

- ステータスや区分は文字列リテラルのユニオンにする。`string` のままだとタイプミスが型で
  止まらない。
- 他の entity はオブジェクトではなく id(`ownerId: UserId`)で持つ。オブジェクトを埋め込むと
  構造が癒着し、片方だけを変更できなくなる。
- 実行時の検証スキーマ(Zod など)は `model/schema.ts`。サーバーと共有しているスキーマが
  あれば、再定義せず import する。
- 表示名の対応表(`draft` → 「下書き」)は entity の `model` か `config` に置く。業務語彙
  なので `shared` には置かない。

| 置くロジック | 置かないロジック |
| --- | --- |
| そのデータだけで決まる判定(`isArchived`) | 保存・送信を伴う操作(feature へ) |
| 派生値の算出(期間の日数、表示用の整形) | 複数の entity をまたぐ手続き(上位レイヤーへ) |
| 同種データの並び替え・絞り込みの条件 | 画面遷移、通知、モーダルの開閉 |

## 3. `api` — 読み取り

**entity の `api` は取得(読み取り)までにする。** 作成・更新・削除は、それを起こす feature の
`api` に置く。entity 側に置くと、誰がいつ実行するのかが見えなくなる。

```typescript
// entities/project/api/queries.ts
export const projectKeys = {
  all: ["projects"] as const,
  detail: (id: ProjectId) => [...projectKeys.all, id] as const,
};

export const projectQuery = (id: ProjectId) => ({
  queryKey: projectKeys.detail(id),
  queryFn: () => httpClient.get(`/projects/${id}`).then(parseProject),
});
```

- キャッシュキーは entity 側で定義し、feature がミューテーション後の無効化で同じキーを参照する。
- 返すのは `model` の型。サーバーのレスポンス形からの変換は `api` セグメントの中で終える。
- `useQuery` を呼ぶフックにするか、クエリ定義(オブジェクト)を export するかは、プロジェクト内で
  どちらかに揃える。

## 4. `ui` — 表示に徹する

entity の ui はそのデータを見せる部品で、操作を持たない。

- ボタンの `onClick` に業務処理を書かない。押したら何が起きるかを知るのは feature。操作を
  差し込ませたいときは `actions?: ReactNode` や `children` の slot を開け、feature 側が
  そこにボタンを入れる。
- データは props で受け取り、自分で取得しない。取得込みの部品が要るなら、それは widget か
  feature。

## 5. entity 同士の参照は `@x`

Project が User を持つような参照は避けられないので、entities 同士に限り `@x` で解く。

```text
entities/
├── user/
│   ├── @x/
│   │   └── project.ts    # export type { UserPreview } — project にだけ公開
│   └── index.ts
└── project/
    └── model/types.ts    # import type { UserPreview } from "@/entities/user/@x/project"
```

- その前に、id だけを持ち、表示に要る相手のデータは上位レイヤーで結合できないかを考える。
  多くの場合、それで `@x` は要らなくなる。
- 公開するのは相手が必要とする最小の形(`UserPreview` のような部分型)にし、`User` 全体を
  渡さない。
- `@x` が 3 つ以上に増えたら、境界の引き方を疑う。同じ集約なら 1 スライスに統合する。

## チェックリスト

- [ ] 業務の人が使う名詞で、2 か所以上から参照される。API のレスポンス形を写しただけではない
- [ ] ステータス・区分がリテラルのユニオンで、他の entity を id で参照している
- [ ] `model` のロジックが、そのデータだけで決まる判定と派生値に収まっている
- [ ] `api` が読み取りだけで、キャッシュキーを定義し、レスポンス形を外に漏らしていない
- [ ] `ui` が props だけで動き、操作は slot で差し込ませている
- [ ] `@x` は entities 同士だけで、最小の部分型だけを公開している
- [ ] 上位レイヤー(features / widgets / pages)を import していない
