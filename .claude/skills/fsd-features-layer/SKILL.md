---
name: fsd-features-layer
description: Feature-Sliced Design (FSD) の features レイヤーの設計指針。features にコードを置こうとしているとき、フォームや送信処理、更新系 API とキャッシュ無効化の置き場所に迷うとき、feature 同士が参照し合ったとき、feature が肥大化してきたときに使う。
---

# FSD: features レイヤー

ユーザーが起こす操作 1 つが 1 スライス。レイヤーの選び方と依存ルールは
[fsd-layers](../fsd-layers/SKILL.md)。操作の対象となる名詞は
[fsd-entities-layer](../fsd-entities-layer/SKILL.md)、feature を束ねる先は
[fsd-widgets-layer](../fsd-widgets-layer/SKILL.md)。

## 1. スライスの単位

スライス名は動詞で言い切る。言い切れないなら feature ではない。

| feature になる | ならない |
| --- | --- |
| `create-project`(案件を作成する) | `project-management`(名詞。範囲が定まらず、あらゆる操作が集まる) |
| `filter-project-list`(一覧を絞り込む) | `project-form`(部品名。何をする操作か分からない) |
| `auth-by-password`(パスワードで認証する) | `auth`(ログイン・ログアウト・更新と、操作が複数入る) |

1 操作 1 スライスにし、`login` と `logout` も分ける。同じ画面に出るという理由でまとめると、
片方だけ使いたい画面に要らない依存が付いてくる。並べるのは widget の仕事。

作らない判断:

- 表示するだけなら feature は不要。entity の ui を page / widget に置けば済む。
- 画面遷移するだけのリンクは feature ではない。
- 1 つの page でしか使わない操作は、その page の `ui/` に書いたままにし、2 か所目が
  現れてから切り出す。

## 2. `ui` — 操作の起点だけ

feature の ui は、その操作を起こすための UI(入力欄・ボタン・確認ダイアログ)。

- 対象の一覧やカードの見た目は entity の ui を借りる。自前で書くと見た目がずれていく。
- 幅・余白・グリッドを固定しない。配置は置き場所(page / widget)が決める。

## 3. `api` — 更新系とキャッシュ無効化

作成・更新・削除は feature の `api` に置く。読み取りは entity の `api`
([fsd-entities-layer](../fsd-entities-layer/SKILL.md))。

```typescript
// features/create-project/model/useCreateProject.ts
import { projectKeys } from "@/entities/project";

export function useCreateProject() {
  const queryClient = useQueryClient();
  return useMutation({
    mutationFn: createProject,
    onSuccess: () => queryClient.invalidateQueries({ queryKey: projectKeys.all }),
  });
}
```

- 無効化のキーは entity が公開しているものを使う。feature 側で組み立てると entity のキーと
  ずれ、更新が画面に反映されない。
- **成功後の画面遷移とトースト表示は feature に書かず、呼び出し側(page / widget)から
  `onSuccess` として渡す。** 同じ操作でも、画面によって後処理が違う。

## 4. `model` — 送信の状態

- 送信の状態は判別可能なユニオン 1 本で持ち、`loading` / `error` / `result` を別々の
  `useState` にしない。
- データ取得ライブラリを使っているなら、サーバー由来の状態を `useState` に写さず、
  `isPending` / `error` / `data` をそのまま読む。二重に持つと、無効化しても画面が古いままになる。
- 入力中の検証は補助で、最終判断はサーバーに任せる。送信中はボタンを `disabled` にして
  多重送信を防ぎ、失敗はユーザーに見える形で伝える。

## 5. feature 同士は参照しない

`features/a` から `features/b` を import しない。直し方は
[fsd-layers](../fsd-layers/SKILL.md) と同じ 3 つで、feature では次の形になる。

| 状況 | 直し方 |
| --- | --- |
| 共通の入力部品・検証を使い回したい | `shared/ui` か対象の entity へ下ろす |
| 2 つの操作を並べたい・連続させたい | widget / page で合成する(片方の `onSuccess` でもう片方を呼ぶ) |
| 実は 1 つの操作だった | 1 スライスに統合する |

features 同士では `@x` を使わない。使いたくなったのは、上位で合成すべきものを下位で
繋ごうとしている合図。

## チェックリスト

- [ ] スライス名が動詞で、1 スライス 1 操作。表示するだけの機能を feature にしていない
- [ ] 対象データの表示を entity の ui から借り、レイアウトを固定していない
- [ ] 更新系が feature の `api`、読み取りが entity の `api` にあり、無効化のキーを entity から参照している
- [ ] 成功後の遷移・通知を呼び出し側に渡している
- [ ] 送信状態が判別可能なユニオン 1 本で、サーバー状態を `useState` に写していない
- [ ] 多重送信のガードがあり、エラーがユーザーに伝わる
- [ ] 他の feature を import していない(`@x` も使っていない)
