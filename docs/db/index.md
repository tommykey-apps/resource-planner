# DynamoDB Schema Documentation

このディレクトリは resource-planner の DynamoDB シングルテーブル設計のドキュメント。

| File | Owner | When updated |
|---|---|---|
| [`schema/`](schema/) | tbls (auto) | `make db-docs` で再生成 |

キーの形、 項目の種類と属性、 アクセスの仕方 (旧 `entities.md` / `access-patterns.md`) は
`.ael/data/data.k` と各業務の `.ael/*/*.k` に AEL の仕様として書いている (ADR 0017)。
Pages では [データ](../design/data.md) と [振る舞い](../design/behavior.md) に生成される。

## ドキュメント生成

```bash
make db-docs        # DynamoDB Local 起動 + tbls 実行 + docs/db/schema/ 再生成
make db-docs-diff   # 現状の docs と live スキーマの差分表示
```

**`tbls doc` を素手で打たないこと。** `AWS_ENDPOINT_URL` を設定し忘れると本番 AWS DynamoDB
に誤接続する。本番テーブル名と Local が同じ `resource-planner` なので誤接続が成功する可能性
がある。必ず `make db-docs` 経由で実行する。

## 更新ポリシー

`schema/` を再生成すべきタイミング:
- `infra/dynamodb.tf` の変更 (テーブル名 / KeySchema / GSI 追加)
- `.tbls.yml` の comment 更新

項目の属性やアクセスの仕方を変えたら、 同じ PR で `.ael/` の State / Operation を更新する。
repository のシンボルや束縛したテストのシグネチャが変わると `ael check` が落ちるので、
仕様を見直してから `ael lock` する。

## CI による drift 検出の限界

`.github/workflows/db-docs.yaml` は `tbls diff` でテーブル定義の drift を検出する。
項目の属性やアクセスの仕方は tbls には出ないので、 `.ael/` の仕様と `ael check` (CI の `ael` job) で守る。
`ael check` が見るのはシンボルとテストのシグネチャと import で、 文章の正しさまでは保証しないため、
仕様の文面は code review で確認する。

CI が捕捉できる範囲:
- PK / SK の型変更
- テーブル追加 / 削除 / 名前変更
- `.tbls.yml` の comment 更新が `schema/` に反映されてない

## tbls の DynamoDB 出力の制約

tbls の DynamoDB driver は `DescribeTable` API しか呼ばないため、
`AttributeDefinitions` で宣言された属性 (このテーブルでは `pk` / `sk` のみ) しか
カラム化されない。実アイテムの属性 (`id`, `name`, `color`, `resourceId`, `projectId`,
`startDate`, `endDateExclusive` など) は `schema/` に出力されない。
これらは [データ](../design/data.md) (`.ael/data/data.k`) を参照。
