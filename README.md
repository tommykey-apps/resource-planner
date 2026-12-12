# resource-planner

要員計画アプリ — Svelte 5 + Tailwind v4 + `@tommykey-apps/ui-components` 消費。

## Tech Stack

| Layer | Tool | Version |
|---|---|---|
| Runtime | Node.js | 24 |
| Package Manager | pnpm | 10 |
| Framework | SvelteKit | 2.58 |
| UI | Svelte | 5.55+ |
| Bundler | Vite | 8 |
| Styling | Tailwind CSS | 4 |
| Component Library | [`@tommykey-apps/ui-components`](https://github.com/tommykey-apps/ui-components) (private) | 0.9.x |
| Adapter | `@sveltejs/adapter-node` | 5 |
| Auth | Auth.js + Email Magic Link | `@auth/sveltekit` 1.11+ |
| DB | DynamoDB (Single Table Design) | — |
| Hosting | Lambda Web Functions + CloudFront (ADR 0014) | — |
| 設計の仕様 | [AEL](https://ael.sh/) (`.ael/`、 CI で `ael check --strict`) | 0.1.0 |
| Type Checking | TypeScript / svelte-check | 6 / 4 |
| Linter | ESLint + Prettier | 10 / 3 |
| Dev Env | flox | 1.11 |

## 開発環境

**flox を使う。** 手動で Node や pnpm をインストールしない。

```bash
flox activate
```

## 認証 (`@tommykey-apps/*` private packageを取得)

GitHub Packages から private package を取得するため、`GITHUB_TOKEN` 環境変数(`read:packages` スコープを持つ PAT)が必要:

```bash
export GITHUB_TOKEN=$(gh auth token)   # gh が tommykey0925 / tommykey-apps 配下にアクセス権を持つ場合
# または明示的に PAT を設定:
# export GITHUB_TOKEN=ghp_xxxxxxxxxxxxxxxxx
```

`.npmrc` で `${GITHUB_TOKEN}` を参照しているので、env が設定されていれば `pnpm install` 経由で透過的に解決される。

CI では `secrets.GITHUB_TOKEN` をそのまま使う(`.github/workflows/ci.yaml` 参照)。

## コマンド

ルート (`Makefile`):

```bash
make help          # 利用可能なコマンド一覧
make dev           # SvelteKit dev server (cd apps/web && pnpm dev)
make build         # 本番ビルド
make db            # DynamoDB Local 起動 + table 作成 (port 8000)
make db-docs       # tbls で docs/db/schema/ 再生成
make db-docs-diff  # スキーマ drift 確認
make clean         # docker compose down
```

`apps/web/` 直接:

```bash
cd apps/web
pnpm install               # 依存インストール (要 GITHUB_TOKEN)
pnpm dev                   # Vite dev server
pnpm build                 # ビルド (build/ に出力)
pnpm check                 # svelte-check
pnpm format                # Prettier 自動修正
pnpm test                  # Vitest (unit; DDB Local 起動時は integration も含む)
pnpm test:watch            # Vitest watch mode
pnpm test:coverage         # Vitest + v8 coverage
```

### コード品質 audit

Claude Code セッションで `apps/web/src/` を編集すると、 ターン終了時に `/audit` skill 実行が自動推奨される (`.claude/hooks/stop-audit-gate.sh` 経由)。 audit は `pnpm check` / `pnpm test` / `knip` (unused exports) / `jscpd` (重複コード) / `madge` (循環依存) を順次実行し、 大規模変更時は `code-reviewer` subagent も spawn する。 ローカルバイパス防止のため PR 時に CI でも同 audit を走らせる (`.github/workflows/audit.yaml`、 `continue-on-error` で warning レベル)。 詳細は [CLAUDE.md](CLAUDE.md#コード品質-audit-自動化-188) 参照。

### 統合テストの実行

`apps/web/src/lib/features/team/integration.test.ts` は `AWS_ENDPOINT_URL` が設定されている時のみ実行
([`describe.runIf`](https://vitest.dev/api/#describe-runif))。ローカルで integration まで含めて実行するには:

```bash
make db                    # DynamoDB Local 起動 + table 作成
cd apps/web
AWS_ENDPOINT_URL=http://localhost:8000 \
AWS_ACCESS_KEY_ID=local AWS_SECRET_ACCESS_KEY=local AWS_DEFAULT_REGION=ap-northeast-1 \
DYNAMODB_TABLE=resource-planner-local \
pnpm test
```

> #235: ローカルの table 名は本番と別名 `resource-planner-local` (`make db` が作成)。 `dev` サーバ起動時も
> `AWS_ENDPOINT_URL` を **シェルの環境変数として** 渡すこと (例: `AWS_ENDPOINT_URL=http://localhost:8000 ... pnpm dev`)。
> `.env.local` に書くだけでは AWS SDK の `process.env` に届かず本番に繋がる場合がある (app 側で明示注入するよう是正済だが、 dev では env で渡すのが確実)。

CI では `.github/workflows/ci.yaml` の `test` job が `services.dynamodb` で起動して unit + integration を一括実行する。
詳細方針は [ADR 0007](https://tommykey-apps.github.io/resource-planner/design/decisions.html#decision-adr_0007_tdd_with_vitest_and_playwright) 参照 (`.ael/decisions/decisions.k`)。

## UI 構成

主要画面 (home `/` / assignments `/assignments`) は [`@tommykey-apps/ui-components`](https://github.com/tommykey-apps/ui-components) の `ResourceTimeline` + `TimelineToolbar` を組み合わせて構成する。 直近の version で取り込んだ機能:

| 機能 | 採用箇所 | 関連 ui-components issue |
|---|---|---|
| Bar label sticky 化 (long bar / viewport scroll 中も label が常時 viewport 内に貼り付く、旧 hover tooltip は全廃 BREAKING in 1.0.0) | `apps/web/src/routes/+page.svelte` | #84 |
| Bar click → AssignmentEditor 起動 (`onActivate` prop、 click vs drag は threshold 4px で分離) | 同上 | #85 / #92 |
| Resource rail auto-fit (最長名 + chrome を Canvas measureText で実測、 `resourceColWidth="auto"`) | 同上 | #43 / #47 / #51 / #53 |
| i18n labels prop | 全 ResourceTimeline 利用箇所 | #33 |

ui-components 側の挙動と props 一覧は [tommykey-apps/ui-components README](https://github.com/tommykey-apps/ui-components#available-components) 参照。

## アーキテクチャ

![構成図](docs/architecture.svg)

1. 利用者のブラウザは CloudFront に接続する。CloudFront は OAC で署名して Lambda Web Function を呼ぶ
2. Lambda Web Function は SvelteKit をそのまま HTTP サーバーとして動かし、DynamoDB を読み書きする
3. ログインはメールのリンクで行う。SES の不達・苦情は SNS 経由で別の Lambda が DynamoDB に記録し、以後の送信を止める

> [docs/architecture.drawio](docs/architecture.drawio) を draw.io で開くと編集できる。
> 図を更新したら `flox activate -- xvfb-run -a drawio -x -f svg -o docs/architecture.svg docs/architecture.drawio` で書き出して commit する。
> flox の draw.io (32 系) を使う。31.7 より前の CLI は背景色を書き出さず、GitHub のダークモードで文字が背景に同化する。

## 設計ドキュメントの読み方

要件・境界・データモデル・不変条件・設計判断は [`.ael/`](.ael/) に [AEL](https://ael.sh/) の仕様として書いている
(ADR 0017。 旧 `docs/adr/`、 `docs/db/entities.md`、 `docs/db/access-patterns.md`、 `CONTEXT.md` はここに移した)。
仕様はコードのシンボルとテストに束縛してあり、 CI の `ael` job (`ael check --strict`) が次を落とす:

- コンポーネントの境界違反 (例: `lib/shared` から `lib/features` を import する)
- 束縛したシンボルやテストのシグネチャの変更 (`.ael/ael.lock` との差分。 仕様を見直してから `ael lock` する)
- どのコンポーネントにも属さないファイル、 参照の切れた仕様

API 仕様の正本は引き続き TypeScript 型 + Zod schema (ADR 0001)。 OpenAPI は使わない。

**📖 公開 docs**: <https://tommykey-apps.github.io/resource-planner/> (`.ael/` から `bin/ael-pages.mjs` で生成)

| 何が知りたい | どこを見る | Pages |
|---|---|---|
| **構造** (どのコンポーネントがどう繋がっているか) | `.ael/system.k` / [`docs/architecture.drawio`](docs/architecture.drawio) ([SVG](docs/architecture.svg)) — AWS の構成図 | [/design/](https://tommykey-apps.github.io/resource-planner/design/) |
| **なぜ** その判断をしたか | [`.ael/decisions/decisions.k`](.ael/decisions/decisions.k) — 旧 ADR 0001〜0016 と 0017 | [/design/decisions.html](https://tommykey-apps.github.io/resource-planner/design/decisions.html) |
| **守るべき規則** (要件・制約・不変条件) | `.ael/system.k` と各業務の `.ael/*/*.k` | [/design/rules.html](https://tommykey-apps.github.io/resource-planner/design/rules.html) |
| **どう動く** か (画面 → action → DB の流れ) | `.ael/*/*.k` の Operation / [`docs/use-cases.md`](docs/use-cases.md) — Mermaid sequence diagrams | [/design/behavior.html](https://tommykey-apps.github.io/resource-planner/design/behavior.html) / [/use-cases.html](https://tommykey-apps.github.io/resource-planner/use-cases.html) |
| **データモデル** (PK / SK / 属性 / クエリパターン) | [`.ael/data/data.k`](.ael/data/data.k) / [`docs/db/`](docs/db/) — tbls 自動生成 | [/design/data.html](https://tommykey-apps.github.io/resource-planner/design/data.html) / [/db/](https://tommykey-apps.github.io/resource-planner/db/) |
| **API 仕様** (関数の入出力) | TypeScript 型 (`packages/db/src/entities.ts`, Zod schema) | (コード直読) |

手元で読むときは `npm i -g @0xff-ai/ael@0.1.0` で CLI を入れる:

```bash
ael map                  # コンポーネント・制約・不変条件の一覧
ael contract <file>      # そのファイルを編集するときに守る規則と、 確かめるテスト
ael inspect <id>         # entity の詳細 (例: ael inspect decision.adr_0012_assignment_stable_key_and_optimistic_locking)
ael check                # 仕様とコードのずれを確かめる (CI と同じ)
node bin/ael-pages.mjs   # Pages の設計ページを docs/design/ に生成する
```

### Use Cases

| UC | タイトル | 実装 |
|---|---|---|
| [UC-01](docs/use-cases.md#uc-01-リソース-人-を追加編集削除する) | リソース (人) を追加・編集・削除する | PR-C |
| [UC-02](docs/use-cases.md#uc-02-案件-project-を追加編集削除する) | 案件 (Project) を追加・編集・削除する | PR-D |
| [UC-03](docs/use-cases.md#uc-03-アサインを作成する) | アサインを作成する | PR-E |
| [UC-04](docs/use-cases.md#uc-04-アサインの期間を変更する-ドラッグ--リサイズ) | アサインの期間を変更する (ドラッグ / リサイズ) | PR-F |
| [UC-05](docs/use-cases.md#uc-05-アサインを削除する) | アサインを削除する | PR-G |
| [UC-06](docs/use-cases.md#uc-06-人--案件を削除する-cascade) | 人 / 案件を削除する (cascade) | PR-H |

新機能を追加するときは [`.github/ISSUE_TEMPLATE/feature.yml`](.github/ISSUE_TEMPLATE/feature.yml) を使う。
`.ael/` の更新 (設計判断は `ael.Decision`) / use-case / 型定義の追加が AC に含まれる。

## 本番投入手順 (Auth.js infra、PR-A4)

`infra/` を `terraform apply` した後、以下を **手動で 1 度だけ** 実行する:

```bash
# 1. AUTH_SECRET を生成して SSM SecureString に投入 (terraform state には残さない)
SECRET=$(openssl rand -hex 32)
aws ssm put-parameter \
  --name /resource-planner/auth-secret \
  --value "$SECRET" \
  --type SecureString \
  --overwrite \
  --region ap-northeast-1

# 2. SES domain identity の verified 状態を確認 (DKIM CNAME 反映に最大 15 分)
aws sesv2 get-email-identity \
  --email-identity tommykeyapp.com \
  --region ap-northeast-1
# VerifiedForSendingStatus が true、DkimAttributes.Status が SUCCESS ならOK

# 3. SES Sandbox 解除を申請 (本番ユーザーへの送信を有効化、24-48 時間)
# AWS Console → SES → Account dashboard → Request production access
# `ALLOWED_DOMAIN` 配下の社内ユーザーのみに送信する旨を理由に記載
```

その後 `gh secret set` で CD 用の env を本番用に揃える (`AUTH_SECRET` は SSM 経由で Lambda 起動時に取得するため、CD には不要)。

## 関連リポジトリ

- [tommykey-apps/ui-components](https://github.com/tommykey-apps/ui-components) — Svelte コンポーネントライブラリ
