# resource-planner — 設計ドキュメント

要員計画アプリ resource-planner の設計ドキュメント集。
要件・境界・データモデル・不変条件・設計判断は、 リポジトリの [`.ael/`](https://github.com/tommykey-apps/resource-planner/tree/main/.ael) に
[AEL](https://ael.sh/) の仕様として書いている (ADR 0017)。 仕様はコードとテストに束縛してあり、
CI の `ael check --strict` がずれと境界違反を落とす。 下の「設計 (AEL)」のページは、 その仕様から公開のたびに生成する。

## ドキュメントの読み方

| 何が知りたい | どこを見る |
|---|---|
| **構造** (どのコンポーネントがどう繋がっているか) | [設計 (AEL)](design/) — コンポーネント図と system map / [`architecture.svg`](architecture.svg) — AWS の構成図 |
| **なぜ** その判断をしたか | [設計判断](design/decisions.md) — 旧 ADR 0001〜0016 と、 そのトレードオフ・仮定 |
| **守るべき規則** (要件・制約・不変条件) | [要件と不変条件](design/rules.md) |
| **どう動く** か | [振る舞い](design/behavior.md) — コンポーネントごとの操作 / [`use-cases.md`](use-cases.md) — 画面 → action → DB の流れ (Mermaid) |
| **データモデル** (PK / SK / 属性) | [データ](design/data.md) — キーと項目の種類 / [`db/`](db/) — tbls が生成するテーブル定義 |
| **API 仕様** (関数の入出力) | TypeScript 型 ([`packages/db/src/entities.ts`](https://github.com/tommykey-apps/resource-planner/blob/main/packages/db/src/entities.ts)、 Zod schema) — リポジトリ内のコードを直接読む |

## アーキテクチャ図

![構成図](architecture.svg)

> [`architecture.drawio`](https://github.com/tommykey-apps/resource-planner/blob/main/docs/architecture.drawio) を draw.io で開くと編集できる。
> 図を更新したら `flox activate -- xvfb-run -a drawio -x -f svg -o docs/architecture.svg docs/architecture.drawio` で書き出して commit する。
> flox の draw.io (32 系) を使う。31.7 より前の CLI は背景色を書き出さず、GitHub のダークモードで文字が背景に同化する。

## クイックリンク

- [設計 (AEL)](design/)
- [設計判断 (旧 ADR)](design/decisions.md)
- [Use Cases (UC-01 〜 UC-06)](use-cases.md)
- [DB Schema (tbls 自動生成)](db/)
- [GitHub Repository](https://github.com/tommykey-apps/resource-planner)

## アプリ本体

- 本番: <https://planner.tommykeyapp.com/>
- 認証: Auth.js + Email Magic Link、許可ドメイン制限 (具体ドメインは env で管理) — 詳細は [ADR 0008](design/decisions.md#decision-adr_0008_auth_migration_clerk_to_authjs)

## 開発フロー

新機能を追加するときは [`.github/ISSUE_TEMPLATE/feature.yml`](https://github.com/tommykey-apps/resource-planner/blob/main/.github/ISSUE_TEMPLATE/feature.yml) を使って起票する。AC に「`.ael/` の更新 / use-case Mermaid / TypeScript 型定義」の項目があり、本ドキュメント体系を維持する仕組みになっている。
