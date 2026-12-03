---
name: ci-test-performance
description: CI でのテスト実行を速くする具体策(まず計測、DB を使わない、DB の再利用、pytest-xdist での並列化、GitHub Actions のキャッシュとジョブ分割)。「CI が遅い」とき、DB のセットアップに時間がかかるとき、並列化で DB が衝突するとき、どこが遅いのか分からないときに使う。テストの分類と実行段階の設計は test-harness を使う。
---

# CI テストの高速化 (CI Test Performance)

テストの実行を速くする手段。テストの分類と配置(small / medium / large、marker、conftest)は
[test-harness](../test-harness/SKILL.md)。前提は pytest + pytest-django + GitHub Actions。

節の順に手を付ける。上ほど効果が大きく、コストが小さい。選択実行やキャッシュの作り込みから
始めると、労力の割に効かない。

## 1. まず測る

推測で最適化せず、`pytest --durations=20` と CI の工程ごとの時間で、どこが遅いかを分解する。
「テストが遅い」と思ったら、実は依存のインストールと DB のマイグレーションだった、
というのが最も多い。

| 工程 | 効く手段 |
| --- | --- |
| 依存のインストール | キャッシュ(第 6 節) |
| DB のセットアップ / マイグレーション | 第 3 節 |
| テストの実行 | DB を減らす(第 2 節)、並列化(第 4 節) |
| 収集 (collection) | 収集対象の絞り込み(`pytest --collect-only -q` で数を見る) |

## 2. そもそも DB を使わない

DB を使わないテストは 1〜2 桁速く、ここが最も効く。

- ドメイン層と usecase は DB なしで書ける([ddd-testing-strategy](../ddd-testing-strategy/SKILL.md))。
- small で `django_db` を機械的に塞ぐと、なし崩しに増えない([test-harness](../test-harness/SKILL.md))。
- 既存テストで `django_db` が付いているものを数え(`grep -rl "django_db" src/tests/ | wc -l`)、
  減らせる比率を見る。

**DB を減らす前に並列化しない。** 遅いテストを並列に流しても、CI の費用が増えるだけで
根本は変わらない。

## 3. DB のセットアップを再利用する

| 手段 | 効果 | 注意 |
| --- | --- | --- |
| `--reuse-db` | 作成とマイグレーションを飛ばす | ローカル向け。CI は毎回クリーンな DB なので効かない |
| `--no-migrations` | マイグレーションが多いほど激減する。CI ではこちらを使う | マイグレーション自体は検証されなくなる |
| テンプレート DB (PostgreSQL) | `CREATE DATABASE ... TEMPLATE` で複製する | 並列時に効く(第 4 節) |

- `--no-migrations` を既定にするなら、マイグレーションを流して起動するだけの medium テストを
  別のジョブで 1 本持つ。持たないと、本番でだけ落ちる。
- データの投入はテストの中でビルダーを使う([ddd-testing-strategy](../ddd-testing-strategy/SKILL.md))。
  巨大な fixture ファイル(`loaddata`)は遅く、スキーマの変更で壊れる。

## 4. 並列化とワーカーごとの DB 分離

pytest-django は、pytest-xdist のワーカーごとに別の DB(`test_xxx_gw0`, `test_xxx_gw1`, …)を
自動で作る。

- small は `-n auto`(`--dist load`)で素直に速くなる。依存がないので分散が安全。
- medium は `--dist loadscope`(クラス / モジュール単位)で分散し、同じ fixture を使い回す。
  モジュールスコープの重い準備があるなら `--dist loadfile`。
- medium の並列度は DB の接続上限・メモリ・ディスクと相談して決める。ワーカー数だけ DB が
  増えるので、超えるとかえって遅くなる。
- PostgreSQL なら、1 回だけマイグレーションを流した DB をテンプレートにし、ワーカーは
  そこから複製する。
- **並列で落ちるようになったら、並列度を下げて隠さない。** 元からあるバグが表に出ている。
  順序依存、session スコープの状態、共有ファイルを疑う([test-harness](../test-harness/SKILL.md))。

## 5. Django のテスト専用設定

本番の設定のままテストを走らせない。特にパスワードハッシュは、ユーザーを作るテストが
多いほど効く。

```python
# settings/test.py
PASSWORD_HASHERS = ["django.contrib.auth.hashers.MD5PasswordHasher"]  # bcrypt は遅い
DEBUG = False                       # True だとクエリを溜め込みメモリを食う
LOGGING = {"version": 1, "disable_existing_loggers": True}
EMAIL_BACKEND = "django.core.mail.backends.locmem.EmailBackend"
CACHES = {"default": {"BACKEND": "...locmem.LocMemCache"}}
STORAGES = {...}                    # 外部ストレージを使わない
```

- MD5 のハッシュはテスト専用の設定に閉じる。本番のパスワードの規則は NIST SP 800-63B-4 に
  従う([standards-compliance](../standards-compliance/SKILL.md))。
- テスト専用の設定は本番と別のファイルにする。本番の設定に `if TESTING:` の分岐を入れない
  ([ddd-django-pitfalls](../ddd-django-pitfalls/SKILL.md))。
- `TransactionTestCase` / `pytest.mark.django_db(transaction=True)` はテーブルを truncate
  するので遅い。必要なときだけ使う。

## 6. キャッシュ (GitHub Actions)

```yaml
- uses: actions/setup-python@v5
  with:
    python-version: "3.12"
    cache: pip                                   # poetry / pipenv も指定できる
    cache-dependency-path: requirements*.txt     # 固定済みの依存ファイルを指す
```

- キャッシュキーはロックファイルのハッシュにする。`pyproject.toml` だけだと、依存の解決結果が
  変わっても当たってしまう。
- ログで hit / miss を確かめる。miss し続けているキャッシュは、保存のコストだけを払っている。
- サービスコンテナで DB を立てるなら、起動待ちは `sleep` ではなく `--health-cmd` で行う。

```yaml
services:
  postgres:
    image: postgres:16
    options: >-
      --health-cmd pg_isready --health-interval 10s --health-retries 5
```

## 7. ジョブを分ける (GitHub Actions)

```yaml
jobs:
  small:
    steps:
      - run: pytest -m small -n auto        # 数十秒
  medium:
    needs: small                            # small が緑のときだけ
    services: { postgres: ... }
    steps:
      - run: pytest -m medium --no-migrations --dist loadscope -n 4
  large:
    if: github.event_name == 'schedule'     # 日次
```

- `needs` で small → medium の順に直列にする。small が落ちているのに medium を回すのは無駄。
- large は PR をブロックしない(外部要因で落ちる)。失敗の通知は置く。
- matrix で割るのは、単一のジョブが長すぎるときだけ。ジョブごとに依存のインストールが
  かかるので、細かく割ると逆効果。
- `timeout-minutes` を設定し、ハングしたジョブが枠を占有し続けるのを防ぐ。

## 8. 選択実行(最後の手段)

変更に関係するテストだけを走らせる。効果は大きいが、取りこぼしのリスクがある。

| 手段 | 仕組み | リスク |
| --- | --- | --- |
| パスベース | 変更ファイルからディレクトリを推定 | 依存を見ないので漏れる |
| `pytest-testmon` | 実行時のカバレッジで依存を追跡 | DB が絡むと精度が落ちる |

- 使うなら、PR では選択実行、マージ前か日次で全実行、と組み合わせる。選択実行だけにしない。
- 手を付けるのは第 2〜5 節をやり切ってから。選択実行は複雑さを持ち込む割に、DB を減らす
  効果より小さいことが多い。

## チェックリスト

- [ ] まず測り、遅いのがテストの実行か、依存やマイグレーションかを切り分けた
- [ ] DB を使うテストの比率を把握し、減らせるものを減らしてから並列化した
- [ ] `--no-migrations` を使うなら、マイグレーションの検証を別のジョブに持っている
- [ ] データの投入がビルダーで、巨大な `loaddata` に頼っていない
- [ ] small を `-n auto` で並列化し、medium の並列度を DB の接続数とメモリから決めた
- [ ] 並列で落ちるテストを、並列度を下げて隠していない
- [ ] テスト専用の設定ファイルがあり、`PASSWORD_HASHERS` が MD5、本番の設定に `if TESTING:` がない
- [ ] キャッシュキーがロックファイルのハッシュで、hit していることを確かめた
- [ ] DB の起動待ちが health check で、`timeout-minutes` が設定されている
- [ ] CI がサイズごとのジョブに分かれ、`needs` で直列になっている。large は PR をブロックしない
- [ ] 選択実行を使うなら、全実行を別のタイミングで持っている
