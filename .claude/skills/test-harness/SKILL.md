---
name: test-harness
description: テストを実行する仕組みの整備(依存する資源によるテストサイズの分類、pytest の marker・conftest・fixture のスコープ)。テストをサイズで分類したいとき、どのテストをいつ走らせるか決めるとき、pytest の marker や conftest を設計するとき、CI の実行を段階に分けたいとき、遅い・不安定なテストを扱うときに使う。CI の速度改善は ci-test-performance、層ごとのテスト方針は ddd-testing-strategy を使う。
---

# テストハーネス (Test Harness)

テストをどう走らせるか(分類、marker、conftest、CI 構成)。何をテストするかは
[ddd-testing-strategy](../ddd-testing-strategy/SKILL.md)、CI の速度改善は
[ci-test-performance](../ci-test-performance/SKILL.md)。前提は pytest + Django。

サイズは層と別の軸。層は「何を検証するか」、サイズは「何に依存するか」で、対応はするが
同じものではない。

## 1. サイズは「依存する資源」で決まる

**サイズは依存する資源で決め、実行時間では決めない。** 時間はマシン性能で変わって境界が
ぶれるが、何に依存するかは客観的に判定できる。

| サイズ | 依存してよい資源 | 使えないもの | 対応する層 |
| --- | --- | --- | --- |
| small | プロセス内のメモリのみ | DB・ネットワーク・ファイル I/O・時刻・乱数・sleep | `domain/` `usecases/` |
| medium | localhost の DB / キャッシュ | 外部ホストへの通信 | `infrastructure/` `interfaces/` |
| large | 外部システム、ブラウザ | — | E2E、契約テスト |

- 新しいテストは、まず small で書けないかを考える。
- medium にするのは、実 DB でしか出ないバグを検証するときだけ(マッピングの往復、
  制約違反、トランザクションの挙動)。
- large は主要な導線 1〜2 本にとどめる。増やすと CI が壊れやすくなる。

時間は分類には使わず、逸脱を見つける上限として別に持つ。small が遅いのは、依存が
紛れ込んでいるサイン。

| サイズ | 1 テストの目安 | 合計の上限 |
| --- | --- | --- |
| small | < 100ms | 数十秒(毎回走らせられること) |
| medium | < 2s | 数分 |
| large | 制限しない | 別枠 |

## 2. ディレクトリで分け、marker は自動で付ける

`@pytest.mark.small` を手で書かせると付け忘れるので、ディレクトリから自動で付ける。
ディレクトリの第 1 階層はサイズにし、層はその下に置く。逆にすると「small だけ走らせる」が
パスで表現できない。

```text
src/tests/
├── conftest.py           # 全体共通(最小限)
├── small/
│   ├── conftest.py       # DB 遮断・ソケット遮断
│   ├── domain/
│   └── usecases/
├── medium/
│   ├── conftest.py       # DB fixture
│   ├── repositories/
│   └── api/
└── large/
    └── conftest.py
```

```python
# src/tests/conftest.py
def pytest_collection_modifyitems(config, items):
    """ディレクトリからサイズ marker を自動付与する。"""
    for item in items:
        parts = item.nodeid.split("/")
        for size in ("small", "medium", "large"):
            if size in parts:
                item.add_marker(getattr(pytest.mark, size))
                break
        else:
            raise pytest.UsageError(f"サイズ未分類のテスト: {item.nodeid}")
```

未分類のテストはエラーにする。どのタイミングで走るか誰も分からないテストを残さない。

```toml
# pyproject.toml
[tool.pytest.ini_options]
markers = [
    "small: プロセス内のみ。DB・ネットワーク・ファイル I/O なし",
    "medium: localhost の DB / サービスまで",
    "large: 外部システム・ブラウザ",
]
addopts = "--strict-markers"     # 未定義 marker をエラーに
```

## 3. 違反を機械的に止める

規約は文書だけでは破られるので、small で DB と外部通信を使えないように conftest で塞ぐ。

```python
# src/tests/small/conftest.py
import pytest


@pytest.fixture(autouse=True)
def _no_db(request):
    """small では DB アクセスを禁止する。"""
    if request.node.get_closest_marker("django_db"):
        pytest.fail(
            f"small テストで django_db が使われている: {request.node.nodeid}\n"
            "→ medium/ へ移すか、フェイクで書き直す"
        )


@pytest.fixture(autouse=True)
def _no_socket(socket_disabled):
    """外部通信を遮断する(pytest-socket)。"""
```

- `django_db` の検出が最も効く。ドメイン層のテストに DB マークが付いたら、テストではなく
  実装を疑う([ddd-testing-strategy](../ddd-testing-strategy/SKILL.md))。
- medium でも外部ホストへの通信は遮断し、localhost だけ許可する。
- **時刻と乱数は fixture で固定せず、引数で受け取る設計にする**
  ([ddd-modeling-primitives](../ddd-modeling-primitives/SKILL.md))。fixture で固定すると、
  `datetime.now()` を直接呼ぶ実装がそのまま残る。

## 4. conftest.py の階層

上に置くほど広く効くので、上には最小限しか置かない。fixture は使う場所の近くに定義する。

| 場所 | 置くもの |
| --- | --- |
| `tests/conftest.py` | サイズ marker の自動付与、全体で使うビルダーの import |
| `tests/small/conftest.py` | DB / ソケットの遮断 |
| `tests/medium/conftest.py` | DB fixture、API クライアント |
| `tests/medium/api/conftest.py` | 認証済みクライアントなど、その範囲だけの fixture |

- `autouse=True` は、効かせたい範囲の conftest に置く。上位に置くと全テストに効き、
  何が有効か追えなくなる。
- **テストデータビルダーは fixture にせず、素の関数にして import する。** fixture にすると
  引数に現れ、何を渡したのかが読みにくくなる([ddd-testing-strategy](../ddd-testing-strategy/SKILL.md))。

## 5. fixture のスコープ

既定は `function`。広いスコープはテスト間の結合を生む。

| スコープ | 使ってよいもの | 注意 |
| --- | --- | --- |
| `function`(既定) | ほぼ全部 | — |
| `module` / `package` | 読み取り専用の重い準備 | 変更されると後続が壊れる |
| `session` | DB の作成、コンテナ起動 | 状態を持つものは置かない |

- session スコープの fixture が状態を持つと、実行順で結果が変わり、並列実行で顕在化する。
- `--randomly-seed` などで順序をランダム化しておくと、順序への依存に早く気付ける。
- `django_db` は既定でテストごとにロールバックされる。`transaction=True` は実際にコミットし、
  後始末でテーブルを truncate するので遅い。コミット後の挙動を確かめるときだけ使う。

## 6. 実行コマンドと CI

開発中に毎回走らせるのは small だけ。

```bash
pytest -m small                    # 開発中(数十秒)
pytest -m "small or medium"        # コミット前
pytest -m large                    # 手動 / 日次
```

```toml
# 既定を small に固定するなら
addopts = "--strict-markers -m small"
```

| タイミング | サイズ | 目安 |
| --- | --- | --- |
| 保存時 / 開発中 | small | 数十秒 |
| PR の CI | small + medium | 数分 |
| マージ後 / 日次 | large | 別ジョブ |

- CI ではサイズごとにジョブを分け、small が落ちた時点で medium を走らせない。
- small は `pytest-xdist` で並列化する。medium は DB を共有するので並列度に注意する。
  ワーカーごとの DB 分離やマイグレーションの回避などの高速化は
  [ci-test-performance](../ci-test-performance/SKILL.md)。
- large の失敗では PR をブロックしない(外部要因で落ちる)。代わりに、失敗を通知して
  担当を決める仕組みを置く。

## 7. 遅いテスト・不安定なテストの扱い

- `--durations=10` で定期的に上位を見る。100ms を超える small は、依存が紛れているか
  ループが大きすぎる。
- **flaky なテストは `skip` で隠さず、原因(順序依存、時刻、並列)を特定するか、消す。**
  隠すと、検証していないのに緑になる。
- リトライ(`pytest-rerunfailures`)は large だけに使う。small / medium で必要なら設計の問題。
- `xfail` には理由と期限を書く。期限のない `xfail` は死んだテストになる。

## チェックリスト

- [ ] サイズを依存する資源で定義した(実行時間で分類していない)
- [ ] ディレクトリの第 1 階層がサイズで、marker が自動付与され、未分類がエラーになる
- [ ] `--strict-markers` で未定義 marker を弾いている
- [ ] small で `django_db` とソケットが塞がれ、medium で外部ホストへの通信が遮断されている
- [ ] 時刻と乱数は引数で受け取り、fixture で固定していない
- [ ] `autouse=True` が効かせたい範囲の conftest にだけある
- [ ] fixture のスコープは既定 `function`。session スコープが状態を持っていない
- [ ] テストデータビルダーが素の関数
- [ ] 開発中は small だけで数十秒に収まり、CI はサイズごとにジョブが分かれている
- [ ] flaky を `skip` / リトライで隠さず、`xfail` に理由と期限がある
