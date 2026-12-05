---
name: domain-logic-patterns
description: 業務ロジックの形(トランザクションスクリプト / テーブルモジュール / ドメインモデル)を機能ごとに選び、ドメインモデルを選んだ機能ではトランザクションスクリプトを書かせない指針。新機能の設計を始めるとき、DDD を入れるべきか迷うとき、CRUD で足りるか判断するとき、usecase・view・service 関数に業務の if が増えてきたとき、Django モデルにロジックを持たせるか迷うとき、Service Layer を置くか決めるときに使う。DB との対応づけは data-source-patterns、既存コードの移行は ddd-legacy-refactoring を使う。
---

# 業務ロジックの組み立て方 (Domain Logic Patterns)

業務ロジックをどの形で書くかを、機能ごとに最初に選ぶ。他の `ddd-*` スキルは「ドメインモデルで
書く」と決めた後の設計を扱う。ここはその手前の判断と、選んだ形を守るための禁止(第 6 節)。
用語は Fowler の PoEAA
([カタログ](https://martinfowler.com/eaaCatalog/))に従い、定義は書かない。

関連スキル:

- どの領域に設計コストをかけるか(コア / 支援 / 汎用) → [ddd-bounded-context](../ddd-bounded-context/SKILL.md)
- 既存の手続き的なコードをドメインモデルへ移す手順 → [ddd-legacy-refactoring](../ddd-legacy-refactoring/SKILL.md)
- ドメインモデルを採った後の usecase の書き方 → [ddd-application-layer](../ddd-application-layer/SKILL.md)
- 層や抽象を足すかどうか → [clean-architecture-boundaries](../clean-architecture-boundaries/SKILL.md)

## 1. Django での 3 つの形

| 形 | Django での姿 |
| --- | --- |
| トランザクションスクリプト | `services.py` の関数や view が ORM を直接触る |
| テーブルモジュール | 独自の `QuerySet` メソッド(`Order.objects.overdue().total()`) |
| ドメインモデル | 軽量版: Django モデルのメソッド / 本格版: ORM から分離した dataclass(第 4 節) |

テーブルモジュールは Django では主役にせず、集計や一括更新に部分的に使うだけにする。実際の
選択はトランザクションスクリプトか、ドメインモデルかになる。

## 2. 選ぶ基準は「業務ルールの複雑さ」

トランザクションスクリプトは始めるコストが最小だが、ルールが増えると条件分岐と重複で変更
コストが急に上がる。ドメインモデルは始めるコストが高い代わりに、判断が 1 か所に集まるので伸びが
緩やか。どこで逆転するかは事前に測れないので、次の問いで複雑さを見積もる。

### 複雑さを測る問い

- [ ] 同じ判断(「この予約は取り消せるか」)が 2 つ以上の操作で使われる、または使われる予定がある
- [ ] 状態があり、状態によって許される操作が変わる
- [ ] 計算に例外規則がある(会員ランク・期間・地域で変わる)
- [ ] 業務担当者との会話に、テーブル名でない業務用語(「引当」「締め」「仮押さえ」)が出てくる
- [ ] 1 回の操作で、複数のフィールドにまたがる整合性を守る必要がある
- [ ] 今後もルールが増え続けると分かっている

### 判定

| 状況 | 選ぶ形 |
| --- | --- |
| 画面とテーブルがほぼ 1 対 1。判断は入力チェック程度(CRUD) | トランザクションスクリプト。DRF の `ModelViewSet` のままでよい |
| 上のチェックが 0〜1 個 | トランザクションスクリプト |
| 上のチェックが 2〜3 個 | ドメインモデル(軽量版)から始める |
| 上のチェックが 4 個以上、またはコアドメイン | ドメインモデル(本格版) |
| 行の集合への集計・一括更新が中心 | `QuerySet` で書く。ドメインモデルにしない |
| 汎用サブドメイン(認証・通知・帳票) | 書かない。既製品を使う([ddd-bounded-context](../ddd-bounded-context/SKILL.md)) |

- **CRUD の領域に集約・リポジトリ・usecase を一式持ち込まない。** このリポジトリには DDD の
  スキルが多いが、判断がない領域ではドメインモデルのコストだけを払うことになる。
- 複雑になると分かっている領域は、最初からドメインモデルで始める。トランザクション
  スクリプトからの移行は、呼び出し元をすべて書き換える作業になる。
- 分からないならトランザクションスクリプトで始めてよい。ただし、切り替えるサイン(第 5 節)を
  そのときに決めて残しておく。
- サブドメインの分類は「どこに投資するか」、ここは「ロジックをどの形で書くか」。たいてい
  一致するが、支援サブドメインでもルールが複雑ならドメインモデルにする。

## 3. 形を見直す時点

判断がコピーされ始めた時点が、形を見直す時点。たとえば「開始後は取り消せない、3 日前を過ぎたら
取消料」という判断が `cancel_reservation()` にあり、日程変更の `reschedule_reservation()` にも
同じ条件式と計算がコピーされたら、`Reservation.change_fee(now)` のようにドメインオブジェクトへ
集める。サインの一覧は第 5 節。

## 4. Django でのドメインモデルは 2 段階

| | 軽量版: Django モデルに振る舞いを持たせる | 本格版: ORM から分離する |
| --- | --- | --- |
| 形 | `ReservationModel.cancel(now)` | `Reservation`(dataclass)+ リポジトリ + 変換 |
| 永続化の形 | Django モデルそのもの(Active Record) | リポジトリ実装が ORM と相互変換(Data Mapper) |
| 向く | オブジェクトの形がテーブルの形とほぼ同じ | 値オブジェクト・状態ごとの型など、テーブルの形とずれる |
| テスト | DB が要る | DB なしで回る |
| 追加コスト | ほぼなし | 変換とリポジトリの維持 |
| 設計の指針 | 下の 3 つのルール | [ddd-domain-object-completeness](../ddd-domain-object-completeness/SKILL.md) / [ddd-aggregate-repository-boundary](../ddd-aggregate-repository-boundary/SKILL.md) |

スキーマを変えられるか、admin などの道具で書き込むかといった永続化の側の事情による判断は
[data-source-patterns](../data-source-patterns/SKILL.md)。

軽量版でも次の 3 つを守る。守っておけば、本格版へ機械的に上げられる。

1. **振る舞いのメソッドの中で `save()` を呼ばない。** 判断と状態変更だけを行い、保存は
   呼び出し側に任せる。Django ではメソッド内で保存するのが普通だが、判断と永続化が混ざり、
   本格版へ上げられなくなる。
2. `save()` をオーバーライドせず、signals も使わない。理由は
   [ddd-django-pitfalls](../ddd-django-pitfalls/SKILL.md)。
3. フィールドを外から直接書き換えない。`r.status = "cancelled"` ではなく `r.cancel(now)` を呼ぶ。

同じ行を 2 か所で `get()` してそれぞれ `save()` すると、全列を書いて互いの変更を消す。
インスタンスの渡し方と `update_fields` の使い方は
[unit-of-work-identity-map](../unit-of-work-identity-map/SKILL.md) 第 5 節。

### 軽量版から本格版へ上げるサイン

- オブジェクトの形がテーブルの形からずれ始めた(値オブジェクトにしたいフィールド群、
  状態ごとに使うフィールドが違う、1 テーブルに 2 つの概念が同居)
- DB なしでテストしたい判断が増えた
- モデルのメソッドが、他のモデルを次々に import し始めた

上げる手順は [ddd-legacy-refactoring](../ddd-legacy-refactoring/SKILL.md) の第 4 節。

## 5. 形を切り替えるサイン

### トランザクションスクリプト → ドメインモデル

- 同じ判断(条件式・計算)が 2 つ目の操作にコピーされた
- 複数の関数の冒頭に、同じ前提チェックが並んでいる
- ステータスによる `if` / `elif` が増え続けている
  ([ddd-state-transition](../ddd-state-transition/SKILL.md))
- バグを直すたびに「別の関数も同じように直す」が発生する
- 関数が別の業務関数を呼び、呼び出しの連鎖を追わないと結果が分からない

### ドメインモデル → トランザクションスクリプト(戻す判断)

- ドメインオブジェクトがデータを持つだけで判断をせず、判断は usecase にある(貧血ドメインモデル)。
  ドメインモデルのコストを払って、トランザクションスクリプトの利点しか得ていない。判断を
  オブジェクトへ移すか、層をたたんで手続きに戻すかのどちらかにする。
- 対象がコアドメインでないと分かり、ルールも増えていない。

戻すのは機能単位の判断で、第 6 節の記録の 1 行も書き換える。関数 1 つだけを手続きに戻して、
第 6 節の禁止の抜け道にしない。

## 6. 機能ごとに選び、選んだ形を守る

形は機能(Django app・境界づけられたコンテキスト)ごとに選ぶ。予約はドメインモデル、
お知らせ管理はトランザクションスクリプト、が普通にあり得る。

選んだ形を、app の README か CLAUDE.md に次のどちらかの 1 行で残す。混在が意図的な選択だと
分かり、`design-review` はこの行を見て、DDD の点検を当てるかを決める。

```text
業務ロジックの形: ドメインモデル
業務ロジックの形: トランザクションスクリプト
```

### ドメインモデルを選んだ機能では、トランザクションスクリプトを書かない

業務の判断を、usecase・view・`services.py` の関数・管理コマンド・Celery タスクに書かない。
判断はドメインオブジェクトに置く(軽量版なら Django モデルのメソッド)。何が業務の判断かは
[ddd-application-layer](../ddd-application-layer/SKILL.md) 第 1 節の判定基準に従う。ドメインの
言葉で説明できる `if`・ループ・計算が、業務の判断に当たる。

**取得は usecase、判断はドメイン。** usecase は判断に要る事実(集約、設定、カレンダー、
為替レート)を集めてドメインに渡し、ドメインは取得しない。置き場所が見つからない判断を
ドメインサービスに逃がすことも禁じる([ddd-domain-service-specification](../ddd-domain-service-specification/SKILL.md))。

次は業務の判断を持たないので、手続きで書いてよい。

| 手続きで書いてよいもの | 置き場所 |
| --- | --- |
| 一覧・検索・集計の読み取り | `QuerySet` の query service([ddd-read-model-cqrs](../ddd-read-model-cqrs/SKILL.md)) |
| usecase の手順(取得 → ドメインの振る舞い → 保存) | usecase([ddd-application-layer](../ddd-application-layer/SKILL.md)) |
| 外部のデータの変換(腐敗防止層) | アダプタ([adapter-design](../adapter-design/SKILL.md)) |
| マイグレーションのデータ移行、一度だけ流す運用スクリプト | 製品のコードではないので問わない |

**同じ概念を 2 つの形で更新しない。** `Reservation` をドメインモデルにしたなら、ほかの場所で
`ReservationModel.objects.filter(...).update(status=...)` と直接書き換えない。ドメインモデルが
守っている規則を素通りする。

例外は、件数が多く、集約を 1 件ずつ読んで振る舞いを呼んでいては間に合わない一括更新だけ。

- リポジトリの抽象と実装にメソッドを足し、業務の言葉で名前を付ける(`expire_overdue(now)`)。
- 実装には、どの集約のどの振る舞いの規則を一括で当てているかと、なぜ一括にしたかをコメントで書く。
- usecase はそのメソッドを呼ぶだけにする。usecase に `QuerySet.update` を書かない。

```python
class DjangoReservationRepository(ReservationRepository):
    def expire_overdue(self, now: datetime) -> int:
        # Reservation.expire() の規則(仮押さえの期限切れ)を一括で当てる。
        # 対象が毎晩数十万件あり、1 件ずつ読み直すと夜間バッチに収まらない。
        return ReservationModel.objects.filter(
            status=ReservationStatus.HELD, hold_expires_at__lt=now
        ).update(status=ReservationStatus.EXPIRED)
```

## 7. Service Layer を置くか

業務操作の入口を一か所にまとめる層(usecase / application service)。

| 状況 | 判断 |
| --- | --- |
| 入口が DRF の view だけで、ロジックが単純 | 置かない。view から直接呼ぶ |
| 同じ操作を view・管理コマンド・Celery タスクなど複数の入口から呼ぶ | 置く |
| トランザクションや認可を操作単位で一か所に集めたい | 置く |
| ドメインモデル(本格版)を採った | 置く。ドメインを組み立てる役が要る |

- トランザクションスクリプトでは、スクリプト自体が Service Layer になる。別の層を重ねない。
- ドメインモデルの上に置く場合は薄く保つ。書き方は
  [ddd-application-layer](../ddd-application-layer/SKILL.md)、入口ごとの分担は
  [adapter-design](../adapter-design/SKILL.md)。

## チェックリスト

- [ ] 機能ごとに、複雑さを測る問いに答えてから形を選んだ。CRUD の領域にドメインモデル一式を持ち込んでいない
- [ ] トランザクションスクリプトで始めた場合、切り替えるサインを決めて残した
- [ ] 軽量版のドメインモデルで、メソッド内の `save()`・`save()` のオーバーライド・signals・フィールドの直接書き換えがない
- [ ] ドメインオブジェクトが判断を持っている(データだけの入れ物になっていない)
- [ ] 選んだ形を、`業務ロジックの形: ...` の 1 行で app の README か CLAUDE.md に残した
- [ ] ドメインモデルを選んだ機能で、usecase・view・`services.py`・管理コマンド・タスクに業務の判断が無い
- [ ] 同じ概念を 2 つの形で更新していない。一括更新はリポジトリのメソッドにあり、当てている規則と理由をコメントで書いた
- [ ] Service Layer を、複数の入口・操作単位の制御・本格版のドメインモデルのいずれかがある場合だけ置いた
