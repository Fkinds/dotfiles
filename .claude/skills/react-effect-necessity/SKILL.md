---
name: react-effect-necessity
description: その useEffect が本当に要るかを判断する決定木(React 公式の You Might Not Need an Effect に沿う)。useEffect を書こうとしているとき、Effect が増えて追えなくなったとき、state が一拍遅れて同期するとき、Effect が無限ループするとき、props の変更に合わせて state を作り直したいときに使う。
---

# React: その useEffect は要らない

Effect を書く前に、この木を通す。出典は
[You Might Not Need an Effect](https://react.dev/learn/you-might-not-need-an-effect)。

各分岐の実装の詳細は外部スキル `react-best-practices` が持っている。ここが持つのは入口の
判断と、外部スキルにない 2 つの分岐だけ。

## 決定木

```
その Effect は「外部システム」と同期している?
│  外部システム = React の外にあるもの。DOM API、ブラウザイベント、
│  WebSocket、タイマー、サードパーティ製ウィジェット、ネットワーク
│
├─ はい → Effect でよい(下の「Effect を使ってよい場合」へ)
│
└─ いいえ → 要らない。以下のどれか
   │
   ├─ props / state からデータを変換している
   │    → レンダリング中に計算する
   │
   ├─ ユーザー操作に反応している(送信・クリック・入力)
   │    → イベントハンドラに移す
   │
   ├─ 計算が本当に重い(実測した)
   │    → useMemo
   │
   ├─ props が変わったら state を作り直したい
   │    → key を渡してコンポーネントごと作り直す
   │
   └─ React の外のストアを購読している
        → useSyncExternalStore
```

| 分岐 | 対処 | 詳細 |
| --- | --- | --- |
| データ変換 | レンダリング中に計算 | `react-best-practices` の `rerender-derived-state-no-effect` / `rerender-derived-state` |
| ユーザー操作 | イベントハンドラ | 同 `rerender-move-effect-to-event` |
| 重い計算 | `useMemo` | 同 `rerender-memo` / `rerender-simple-expression-in-memo` |
| state のリセット | `key` | 下記(外部スキルにない) |
| 外部ストアの購読 | `useSyncExternalStore` | 下記(外部スキルにない) |

## props が変わったら state をリセットする → `key`

Effect で「props が変わったら setState する」と、古い値で一度描画してから再描画される。
state が一拍遅れて見えるのはこれ。

- リセットしたい state を持つコンポーネントの親で、`<Profile key={userId} userId={userId} />` の
  ように `key` を渡す。コンポーネントは自分自身に `key` を付けられない。
- 一部の state だけを調整したいなら、レンダリング中に `setState` を呼ぶ形もある(Effect より
  速い)。ただし読みにくいので、まず `key` で作り直せないかを考える。

## 外部ストアを購読する → `useSyncExternalStore`

`window` のイベントや外部ライブラリのストアを Effect で購読して state に写すと、Concurrent
Rendering で表示が裂ける(tearing)。`useSyncExternalStore(subscribe, getSnapshot,
getServerSnapshot)` を使う。

- `subscribe` は解除関数を返す。
- SSR するなら第 3 引数の `getServerSnapshot` を渡す。省略するとサーバー側で落ちる
  (サーバーには `navigator` などがない)。

## Effect を使ってよい場合

外界と繋ぐものだけ。判断に迷ったら「React を消してもこの処理は要るか」を問い、要るなら外部
システムとの同期とみなす。DOM の直接操作(フォーカス、スクロール位置、計測)、タイマー、
WebSocket / EventSource の接続、サードパーティ製ウィジェットの初期化と破棄、ページ表示に
対するアナリティクスの送信がこれに当たる。`window` / `document` のイベント購読は、先に
`useSyncExternalStore` を検討する。ボタン押下に対する送信はイベントハンドラに書く。

データ取得は Effect でも書けるが、競合状態・キャンセル・キャッシュを自前で扱うことになる。
フレームワークの仕組み(Server Components、ルーターの loader、TanStack Query など)があれば、
そちらを使う。

## 疑わしい Effect を洗い出す

`useEffect` の中で `setState` を呼んでいるものは、ほとんどが上の 5 分岐のどれかに当たる。
候補を機械的に集めてから、1 つずつ木に通す。

```bash
# useEffect の中で set* を呼んでいる箇所(複数行にまたがるので -U)
# ripgrep の ts 型は .tsx も含む。--type tsx は存在しないので付けない
rg -U --type ts 'useEffect\(\s*\(\)\s*=>\s*\{[^}]*\bset[A-Z]\w*\(' src/ -n

# 依存配列が空でない Effect(props/state に反応している)
rg -U --type ts 'useEffect\([\s\S]*?\},\s*\[[^\]]+\]\)' src/ -c
```

これは候補を挙げるだけで、判定はしない。外部システムとの同期でも、接続状態を state に
持つときなどは `setState` を呼ぶ。
