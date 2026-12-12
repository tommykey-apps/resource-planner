import ael
import ael.impl
import ael.ref

# ---------------------------------------------------------------------------
# resource-planner の設計 (AEL)
#
# 要員計画アプリ。 「誰 (Resource) を・いつ (期間) ・どの案件 (Project) に割り当てるか
# (Assignment)」 を組織 (Team) 単位で計画する。
#
# このファイルはサブシステムをまたぐもの (コンポーネントの木、 外部依存、 境界、 横断的な
# 要求・制約・不変条件) を持つ。 各業務の振る舞いは <subsystem>/*.k に、 設計判断 (旧 ADR) は
# decisions/*.k に、 DynamoDB の項目定義は data/*.k にある。
#
# 読み方: `ael map` (全体の地図)、 `ael contract <file>` (編集前に守ること)、
#         `ael inspect <id>` (1 件の詳細)、 `ael inspect --mermaid` (図)。
# ---------------------------------------------------------------------------

# ── 要求 (Intent) ─────────────────────────────────────────────────────

ael.Requirement("plan_assignments_per_team") {
    title = "チーム単位の要員計画"
    statement = "Team ごとに、 Resource を期間 [startDate, endDateExclusive) で Project に割り当てる計画を作成・閲覧・変更できる。"
    description = """
用語 (旧 CONTEXT.md):
- Team: マルチテナントの単位 (= 利用する会社・組織そのもの)。 全アプリデータの所有・隔離境界。 1 User は複数 Team に所属しうる (TeamMembership)。 言い換え禁止: Organization / Org / Tenant / 会社。
- Department: 1 つの Team の中の組織ツリーのノード (部署・課・本部)。 親は高々 1 つ (親なし = ルート、 ルートは複数ありうる)。 グルーピング専用で、 隔離境界でも権限境界でもない。 言い換え禁止: Team / Group / Unit / 組織。
- Resource: 計画対象の人 (被アサイン対象)。 高々 1 つの Department の任意ノードに属する。 未所属も有効。 言い換え禁止: Member / User / Person / Employee。
- Project: 割り当て先の案件。 受注した (または受注を見込む) Department を高々 1 つ持つ。 期間は持たない (期間は Assignment が持つ)。
- Assignment: ある Resource を、 ある期間 [startDate, endDateExclusive)、 ある Project に割り当てた事実。 このアプリの中核の事実で、 Resource / Project / Department はそれが参照するマスタ、 タイムライン (/) とアサイン一覧 (/assignments) は同じ Assignment のビューにすぎない。
- TeamMembership: User が Team に所属する関係 (role: admin / member)。 Resource の Department 所属とは別物。
- User: 認証されたアプリ利用者 (Auth.js が管理)。 計画対象の人 (Resource) とは別概念。

紛らわしい語:
- 「人」: 計画対象なら Resource、 ログインする利用者なら User。
- Department ≠ Team: 部署 = 1 Team 内の Department (グルーピング)。 テナント境界ではない (decision.adr_0013_department_grouping_tree)。
"""
}

ael.Requirement("sign_in_with_company_email") {
    title = "会社のメールアドレスでログインする"
    statement = "許可ドメインのメールアドレスに Magic Link を送り、 そのリンクでログインできる。 不達・苦情のあったアドレスには送らない。"
}

ael.Requirement("filter_by_department_and_period") {
    title = "部署と期間で絞り込む"
    statement = "タイムライン・アサイン一覧・メンバー一覧・案件一覧を部署 (子孫を含む) で絞り込め、 初期値はログインユーザーの部署。 案件一覧は期間 (今日 / 今月 / 今年 / すべて) でも絞り込める。"
}

# ── 制約 (Constraint) ─────────────────────────────────────────────────

ael.Constraint("typescript_single_language") {
    title = "TypeScript 単一言語・外部公開 API なし"
    statement = "アプリは SvelteKit (load + form actions + 内部 JSON API) で完結し、 外部に公開する REST / GraphQL API と、 TypeScript 以外の言語のクライアントを持たない。"
    rationale = "decision.adr_0001_typescript_types_as_api_spec の前提。 これが崩れたら OpenAPI の後付けを検討する。"
    category = "compatibility"
    scope = [ref.component("web")]
}

ael.Constraint("lambda_node_cannot_require_esm") {
    title = "Lambda の Node は CommonJS から ES モジュールを require できない"
    statement = "Lambda (Web Function を含む) の Node.js は --no-experimental-require-module で動くため、 CommonJS から ES モジュールを require する依存は起動時に失敗する。 isomorphic-dompurify が使う jsdom は 26.1.0 に固定する (pnpm-workspace.yaml の overrides)。"
    rationale = "jsdom 27 以降は ES モジュール専用の @exodus/bytes を require する。 NODE_OPTIONS で require(esm) を有効にすると Lambda の SLA と AWS サポートの対象外になる。"
    description = "CI の Smoke test Web Function package が、 Lambda と同じ起動オプションで配布物を立ち上げて確かめる。 Lambda が require(esm) を有効にするか jsdom が ES モジュールに移ったら外す。"
    category = "platform"
    scope = [ref.component("web_function_runtime"), ref.component("project")]
}

ael.Constraint("no_table_scan") {
    title = "Scan を使わない"
    statement = "DynamoDB への読み取りは pk を固定した Query / GetItem に限り、 Scan を使わない。 集計が必要なら GSI を新設する。"
    rationale = "Scan は Team の分離を破る (別 Team のデータを引きうる)。 Single Table Design の利点は全 query が pk 固定で完結すること。"
    category = "policy"
    scope = [ref.component("features"), ref.component("ses_bounce"), ref.component("db_migrations")]
}

ael.Constraint("transact_write_items_limit") {
    title = "TransactWriteItems は 1 回 100 項目まで"
    statement = "1 回の TransactWriteItems に入れられる項目は 100 まで。 原子的な cascade / 一括更新 / 部署の繰り上げはこの上限を超えたら書き込まずに例外を投げる。"
    rationale = "DynamoDB の制限。 超えた場合のフォールバック (BatchWriteItem の分割) は原子性を失うため実装しない。"
    category = "resource"
    scope = [ref.component("resource"), ref.component("project"), ref.component("department")]
}

# ── 横断的な不変条件 (Invariant) ──────────────────────────────────────

ael.Invariant("tenant_partition_from_session") {
    title = "Team の分離は session から組み立てた pk で守る"
    category = "security"
    statement = "アプリデータの読み書きは常に pk = TEAM#{teamId} に閉じ、 teamId は server 側で認証済み session から取る。 HTTP の body / query / path の teamId や userId を pk に使わない。"
    rationale = "pk が違えば物理的に到達できないので、 pk を server 側で組み立てる限りクロステナント混入が起きない。 クライアント入力を pk に使うと権限昇格の経路になる。"
    scope = [ref.component("features"), ref.component("web_routes")]
}

ael.Invariant("no_production_db_from_local") {
    title = "ローカルから本番の DynamoDB に繋がない"
    category = "safety"
    statement = "Lambda の外では、 DynamoDB の endpoint がループバックか、 ドットを含まない Docker ネットワークのホスト名 (CI の service container) でない限り起動時に例外を投げる。"
    rationale = "ローカル (resource-planner-local) と本番のテーブルの取り違えや、 .env.local の値が AWS SDK に届かないことで、 開発中に本番へ書き込む事故を防ぐ (#143 / #235)。 tbls を素手で打たず make db-docs を使うのも同じ理由。"
    scope = [ref.component("shared_db")]
}

# ── 仮定 (Assumption) ─────────────────────────────────────────────────

ael.Assumption("small_internal_user_base") {
    title = "利用者は 100 人以下の社内ツール"
    statement = "利用者は 100 人以下で、 同じ部署やメンバーを同時に書き換える競合は稀。 組織ツリーは数十ノード、 1 人・1 案件あたりのアサインは 100 件未満。"
    if_broken = "読んでから書く検証 (部署の循環・兄弟名・メールアドレスの重複) の競合が現実に起き、 in-memory のツリー計算と cascade の 100 項目上限が足りなくなる。 version 楽観ロックか一意性用の項目、 materialized path / GSI、 BatchWriteItem のフォールバックを検討する。"
}

# ---------------------------------------------------------------------------
# コンポーネント (配置する単位: apps/、 共有する部品: packages/)
# ---------------------------------------------------------------------------

ael.Component("web") {
    title = "Web アプリ (apps/web)"
    statement = "SvelteKit (adapter-node) のアプリ本体。 SSR + form actions + 内部 JSON API で画面と DynamoDB への読み書きを提供する。"
    runtime = "sveltekit_adapter_node_on_lambda_web_function"
    satisfies = [
        ref.requirement("plan_assignments_per_team")
        ref.requirement("sign_in_with_company_email")
        ref.requirement("filter_by_department_and_period")
    ]
}

ael.Component("web_routes") {
    title = "画面と入口 (routes / hooks)"
    parent = ref.component("web")
    statement = "SvelteKit の route (+page / +layout の load と form actions、 /api の +server.ts) と hooks.server.ts。 業務の処理は features に任せ、 自分では DynamoDB を直接読み書きしない。"
    uses = [
        ael.Use(ref.component("assignment")) { purpose = "アサインの form action と PATCH API、 タイムラインの部品。" }
        ael.Use(ref.component("project")) { purpose = "案件の form action と説明の HTML 化。" }
        ael.Use(ref.component("resource")) { purpose = "メンバーの form action。" }
        ael.Use(ref.component("department")) { purpose = "部署の form action と絞り込み。" }
        ael.Use(ref.component("team")) { purpose = "Team の全データを読む (ルートの load)。" }
        ael.Use(ref.component("auth")) { purpose = "Auth.js の handle、 session の取得、 form action の共通処理。" }
        ael.Use(ref.component("shared")) { purpose = "画面共通の部品と form のエラー形式を使う。" }
    ]
}

ael.Component("features") {
    title = "業務 (lib/features)"
    parent = ref.component("web")
    statement = "業務ごとのまとまり (assignment / project / resource / department / team / auth)。 各業務が DynamoDB の読み書き (repository)、 入力の検証 (Zod schema)、 画面部品を持つ。"
    uses = [ael.Use(ref.component("shared")) { purpose = "業務をまたぐ部品 (DynamoDB client、 日付、 form、 表) を使う。" }]
    preserves = [ref.invariant("tenant_partition_from_session")]
}

ael.Component("assignment") {
    title = "アサイン"
    parent = ref.component("features")
    statement = "Assignment の作成・変更・削除、 ドラッグ / リサイズ用の PATCH クライアント、 ResourceTimeline との型変換、 期間の扱い。"
    uses = [
        ael.Use(ref.component("auth")) { purpose = "form action を session 付きで実行する。" }
        ael.Use(ref.component("ui_components")) { purpose = "ResourceTimeline の型と部品。" }
    ]
}

ael.Component("project") {
    title = "案件"
    parent = ref.component("features")
    statement = "Project の作成・変更・削除 (関連 Assignment の cascade)、 詳細 (description / tags / links) の markdown 表示、 部署と期間での絞り込み。"
    uses = [
        ael.Use(ref.component("assignment")) { purpose = "削除時に関連 Assignment を集める。 期間の絞り込みに Assignment の期間を使う。" }
        ael.Use(ref.component("auth")) { purpose = "form action を session 付きで実行する。" }
        ael.Use(ref.component("markdown_sanitizer")) { purpose = "description を markdown から安全な HTML にする。" }
    ]
}

ael.Component("resource") {
    title = "メンバー"
    parent = ref.component("features")
    statement = "Resource の作成・変更・削除 (関連 Assignment の cascade)、 所属部署の一括変更、 メールアドレスの正規化と重複確認。"
    uses = [
        ael.Use(ref.component("assignment")) { purpose = "削除時に関連 Assignment を集める。" }
        ael.Use(ref.component("auth")) { purpose = "form action を session 付きで実行する。" }
    ]
}

ael.Component("department") {
    title = "部署"
    parent = ref.component("features")
    statement = "Department のツリー (adjacency list) の作成・改名・付け替え・削除 (繰り上げ) と、 部署での絞り込み (子孫を含む、 初期値はログインユーザーの部署)。"
    uses = [
        ael.Use(ref.component("resource")) { purpose = "削除時に所属メンバーを親へ繰り上げる。" }
        ael.Use(ref.component("project")) { purpose = "削除時に直接属する案件を未所属にする。" }
        ael.Use(ref.component("auth")) { purpose = "form action を session 付きで実行する。" }
    ]
}

ael.Component("team") {
    title = "チーム"
    parent = ref.component("features")
    statement = "Team とメンバーシップ (既定の team_default への自動参加) と、 Team の全データを 1 回の Query で読む queryAllByTeam。"
}

ael.Component("auth") {
    title = "認証"
    parent = ref.component("features")
    statement = "Auth.js (Email Magic Link) の設定、 ログイン可否 (許可ドメイン + 送信停止リスト)、 Magic Link の送信 (本番は SES)、 session の取得 (requireSession)、 form action の共通処理。"
    uses = [
        ael.Use(ref.component("team")) { purpose = "初回ログイン時に既定の Team に参加させる。 session の teamId を決める。" }
        ael.Use(ref.component("authjs")) { purpose = "SvelteKit 用の Auth.js と DynamoDB adapter。" }
        ael.Use(ref.component("aws_ses_sdk")) { purpose = "本番で Magic Link を送る。" }
    ]
}

ael.Component("shared") {
    title = "業務をまたぐ部品 (lib/shared)"
    parent = ref.component("web")
    statement = "DynamoDB client、 日付、 form の検証とエラー形式、 表・ダイアログ・テーマ・i18n などの部品。 業務 (features) を知らない。"
    forbids = [
        ael.Forbid(ref.component("features")) { reason = "依存の向きは features → shared だけ。 共通にしたいものは shared に移す (ESLint の no-restricted-imports と同じ規則)。" }
        ael.Forbid(ref.component("features_lib_alias")) { reason = "$lib/features/... 経由の import も features への依存。 ESLint の no-restricted-imports と同じ規則を AEL でも検査する。" }
    ]
}

ael.Component("shared_db") {
    title = "DynamoDB client と ID"
    parent = ref.component("shared")
    statement = "DynamoDB の DocumentClient (removeUndefinedValues)、 テーブル名、 接続先の安全確認 (env-guard)、 ULID の発行、 部署で項目を探す Query、 一括削除の共通処理。"
    uses = [
        ael.Use(ref.component("aws_dynamodb_sdk")) { purpose = "DynamoDB への読み書き。" }
        ael.Use(ref.component("ulid")) { purpose = "新しい entity の id。" }
    ]
    preserves = [ref.invariant("no_production_db_from_local")]
}

ael.Component("web_function_runtime") {
    title = "Lambda Web Function の入口と配布物"
    parent = ref.component("web")
    statement = "Web Function の入口 (AWS_LAMBDA_HTTP_ENDPOINT を HOST / PORT に分けて adapter-node の出力を起動する) と、 配布物の作成・スモークテスト・paraglide のコンパイルのスクリプト。"
}

ael.Component("db_package") {
    title = "保存形式の共有パッケージ (packages/db)"
    statement = "DynamoDB のキーの組み立て、 保存する entity の型、 送信停止リストの項目。 web と ses-bounce が同じキーを使うために共有する。"
    forbids = [
        ael.Forbid(ref.component("sveltekit_virtual_modules")) { reason = "SvelteKit の外 (esbuild で bundle する ses-bounce の Lambda) からも読むため、 $app/... や $env/... を import しない。" }
        ael.Forbid(ref.component("web")) { reason = "共有パッケージはアプリに依存しない。" }
        ael.Forbid(ref.component("ses_bounce")) { reason = "共有パッケージはアプリに依存しない。" }
    ]
}

ael.Component("db_migrations") {
    title = "データ移行スクリプト"
    parent = ref.component("db_package")
    statement = "本番の DynamoDB に一度だけ流すデータ移行 (Assignment のキー、 案件の部署)。 packages/db で実行し、 実行前に必ずオンデマンドバックアップを取る。"
    uses = [ael.Use(ref.component("aws_dynamodb_sdk")) { purpose = "移行対象の読み書き。" }]
}

ael.Component("ses_bounce") {
    title = "SES バウンス処理 (apps/ses-bounce)"
    statement = "SES の不達 (hard bounce) と苦情を SNS 経由で受け、 送信停止リストに入れる Lambda。 esbuild で bundle する。"
    runtime = "aws_lambda_esbuild_bundle"
    uses = [
        ael.Use(ref.component("db_package")) { purpose = "送信停止リストの項目の形を web と揃える。" }
        ael.Use(ref.component("aws_dynamodb_sdk")) { purpose = "送信停止リストに書く。" }
    ]
    forbids = [
        ael.Forbid(ref.component("web")) { reason = "別の Lambda として配布する。 web と共有したいものは packages/db に置く。" }
        ael.Forbid(ref.component("sveltekit_virtual_modules")) { reason = "SvelteKit の外で動く。" }
    ]
    satisfies = [ref.requirement("sign_in_with_company_email")]
}

# ── 外部依存 ──────────────────────────────────────────────────────────

ael.Component("aws_dynamodb_sdk") {
    title = "AWS SDK for DynamoDB"
    statement = "@aws-sdk/client-dynamodb と @aws-sdk/lib-dynamodb (DocumentClient)。"
    external = True
}

ael.Component("aws_ses_sdk") {
    title = "AWS SDK for SES v2"
    statement = "本番で Magic Link のメールを送る @aws-sdk/client-sesv2。"
    external = True
}

ael.Component("authjs") {
    title = "Auth.js"
    statement = "@auth/sveltekit と @auth/dynamodb-adapter。 User / Account / Session / VerificationToken を同じテーブルに置く。"
    external = True
}

ael.Component("ui_components") {
    title = "@tommykey-apps/ui-components"
    statement = "ResourceTimeline と TimelineToolbar を提供する private パッケージ (GitHub Packages)。 endDate は exclusive。"
    external = True
}

ael.Component("markdown_sanitizer") {
    title = "marked + isomorphic-dompurify"
    statement = "markdown を HTML にし (marked)、 server と client の両方で sanitize する (isomorphic-dompurify)。"
    external = True
}

ael.Component("ulid") {
    title = "ulid"
    statement = "ULID を発行する npm パッケージ。"
    external = True
}

ael.Component("sveltekit_virtual_modules") {
    title = "SvelteKit の仮想モジュール ($app / $env)"
    statement = "SvelteKit のビルドの中でだけ解決できる $app/... と $env/...。"
    external = True
}

ael.Component("features_lib_alias") {
    title = "$lib/features への import"
    statement = "$lib/features/... の import 指定子。 AEL は tsconfig の paths ($lib) を解決せず外部パッケージとして扱うため、 features への $lib 経由の依存を検査するための目印として置く。 実体は component.features。"
    external = True
}

# ---------------------------------------------------------------------------
# 所有 (ownership)
# ---------------------------------------------------------------------------

impl.Bind(ref.component("web_routes")) {
    owns = [impl.glob("apps/web/src/routes/**"), impl.glob("apps/web/src/hooks.server.ts")]
}

impl.Bind(ref.component("assignment")) { owns = [impl.glob("apps/web/src/lib/features/assignment/**")] }
impl.Bind(ref.component("project")) { owns = [impl.glob("apps/web/src/lib/features/project/**")] }
impl.Bind(ref.component("resource")) { owns = [impl.glob("apps/web/src/lib/features/resource/**")] }
impl.Bind(ref.component("department")) { owns = [impl.glob("apps/web/src/lib/features/department/**")] }
impl.Bind(ref.component("team")) { owns = [impl.glob("apps/web/src/lib/features/team/**")] }
impl.Bind(ref.component("auth")) { owns = [impl.glob("apps/web/src/lib/features/auth/**")] }

impl.Bind(ref.component("shared")) { owns = [impl.glob("apps/web/src/lib/shared/**")] }
impl.Bind(ref.component("shared_db")) { owns = [impl.glob("apps/web/src/lib/shared/db/**")] }

impl.Bind(ref.component("web_function_runtime")) {
    owns = [impl.glob("apps/web/src/lambda/**"), impl.glob("apps/web/scripts/**")]
}

impl.Bind(ref.component("db_package")) { owns = [impl.glob("packages/db/src/**")] }
impl.Bind(ref.component("db_migrations")) { owns = [impl.glob("packages/db/migrations/**")] }
impl.Bind(ref.component("ses_bounce")) { owns = [impl.glob("apps/ses-bounce/**")] }

impl.Bind(ref.component("aws_dynamodb_sdk")) { packages = ["@aws-sdk/client-dynamodb", "@aws-sdk/lib-dynamodb"] }
impl.Bind(ref.component("aws_ses_sdk")) { packages = ["@aws-sdk/client-sesv2"] }
impl.Bind(ref.component("authjs")) { packages = ["@auth/sveltekit", "@auth/dynamodb-adapter", "@auth/core"] }
impl.Bind(ref.component("ui_components")) { packages = ["@tommykey-apps/ui-components"] }
impl.Bind(ref.component("markdown_sanitizer")) { packages = ["marked", "isomorphic-dompurify"] }
impl.Bind(ref.component("ulid")) { packages = ["ulid"] }
impl.Bind(ref.component("sveltekit_virtual_modules")) { packages = ["$app", "$env"] }
impl.Bind(ref.component("features_lib_alias")) { packages = ["$lib/features"] }
