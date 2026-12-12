import ael
import ael.impl
import ael.ref

# ---------------------------------------------------------------------------
# DynamoDB の保存形式 (旧 docs/db/entities.md と access-patterns.md のキー設計)
#
# テーブルは 1 つ (Single Table Design)。 キーの形は packages/db (component.db_package) が
# 一元管理し、 web の各業務と ses-bounce と移行スクリプトがそれを使う。 各業務の読み書きは
# <業務>/*.k の Operation (reads / writes) を参照。
#
# tbls が生成する docs/db/schema/ はテーブル定義 (pk / sk / GSI1) だけを出す
# (DescribeTable の AttributeDefinitions しか見ないため)。 項目の属性はここにある。
# ---------------------------------------------------------------------------

ael.Interface("single_table_keys") {
    mechanism = "format"
    title = "テーブルのキーの形"
    statement = "pk / sk / GSI1 の文字列の形。 Team scope は pk = TEAM#{teamId} と sk = RES# / PRJ# / ASN# / DEPT# / MEMBER# / META、 User scope は pk = USER#{userId}、 送信停止リストは pk = SUPPRESS#{小文字の email}。"
    compatibility = "保存済みの項目があるので後方互換を保つ。 形を変えるときは packages/db/migrations に forward / --rollback / --dry-run を持つ移行スクリプトを置き、 本番では実行前に aws dynamodb create-backup を取る (decision.adr_0012_assignment_stable_key_and_optimistic_locking の移行が前例)。"
    description = """
| 範囲 | pk | sk | 用途 |
|---|---|---|---|
| Team | TEAM#{teamId} | META | Team 自体 (name, createdAt) |
| Team | TEAM#{teamId} | MEMBER#{userId} | Team のメンバーシップ (role) |
| Team | TEAM#{teamId} | RES#{id} | Resource |
| Team | TEAM#{teamId} | PRJ#{id} | Project |
| Team | TEAM#{teamId} | ASN#{id} | Assignment (安定キー、 ADR 0012) |
| Team | TEAM#{teamId} | DEPT#{id} | Department (adjacency list、 ADR 0013) |
| User | USER#{userId} | META | Auth.js User |
| User | USER#{userId} | ACCOUNT#{provider}#{providerAccountId} | Auth.js Account (Magic Link では作られない) |
| Auth | SESSION#{token} | META | Auth.js Session (TTL: expires) |
| Auth | VERIFICATION#{token} | META | Magic Link の一時トークン (TTL: expires) |
| 送信停止 | SUPPRESS#{email 小文字} | META | SES の不達・苦情 |

SK プレフィックスの辞書順は ASN# < DEPT# < MEMBER# < META < PRJ# < RES#。 begins_with で個別に取るときは関係ないが、 BETWEEN で複数種別を範囲指定するときは考慮する。
id はすべて ULID (decision.adr_0002_id_generation_with_ulid)。
"""
    preserves = [ref.invariant("tenant_partition_from_session")]
}

ael.State(ref.component("db_package"), "single_table") {
    form = "store"
    persistence = "replicated"
    access = "shared_write"
    concurrency = "atomic"
    consistency = "項目ごとの条件付き書き込みとトランザクション (TransactWriteItems) で原子的。 Query は既定で結果整合。"
    title = "DynamoDB テーブル resource-planner"
    statement = "アプリの全データ (Team scope の業務データ、 Auth.js の User / Account / Session / VerificationToken、 送信停止リスト) を置く 1 つのテーブル。 pk / sk は文字列、 TTL 属性は expires。"
    description = """
- テーブル名: 本番 resource-planner、 ローカル resource-planner-local (make db が作る)。 定義は infra/dynamodb.tf、 ローカルの作成は bin/create-ddb-table.sh。
- 1 回の Query (pk = TEAM#{teamId}) で Team の全データが取れるので、 Scan を使わない (constraint.no_table_scan)。
- FK 制約はない。 参照の整合性 (削除時の cascade / 繰り上げ) はアプリ側で TransactWriteItems を使って守る。
- 項目サイズの上限は 400KB。 Project は description を最大 1 万字持つので 1 項目 80KB 前後を超えたら分割を検討する (decision.adr_0010_project_metadata)。
"""
}

ael.State(ref.component("db_package"), "gsi1") {
    form = "cache"
    persistence = "replicated"
    access = "shared_read"
    derived_from = ref.component("db_package").state("single_table")
    invalidation = "DynamoDB が書き込みごとに非同期で更新する (結果整合)。"
    consistency = "eventual"
    title = "GSI1 (3 用途を兼用)"
    statement = "GSI1PK / GSI1SK の 1 つの GSI を、 Auth.js の User by email・User by account と、 アプリの user → 所属 Team 一覧の 3 用途で兼用する。"
    description = """
| 用途 | GSI1PK | GSI1SK |
|---|---|---|
| Auth.js: User by email | USER#email#{email} | USER#email#{email} |
| Auth.js: User by account | ACCOUNT#{provider} | ACCOUNT#{providerAccountId} |
| アプリ: user → 所属 Team 一覧 | USER#{userId} | TEAM#{teamId} |

Auth.js の DynamoDB adapter が GSI1 を必須とするため、 アプリの逆引きも同じ GSI に載せて GSI の追加を避けた (decision.adr_0009_org_to_team_redesign)。
"""
}

ael.State(ref.component("db_package"), "resource_items") {
    form = "store"
    persistence = "replicated"
    access = "shared_write"
    concurrency = "atomic"
    title = "Resource 項目 (sk = RES#{id})"
    statement = "計画対象の人。 属性は id (ULID)、 name、 email (必須・チーム内で一意・小文字)、 departmentId (任意、 属性なし = 未所属)。"
    description = """
| 属性 | 型 | 説明 |
|---|---|---|
| id | str (ULID) | sk の RES# 以降と同じ |
| name | str | 表示名 (100 字以内) |
| email | str | ログインユーザーと照合するメールアドレス (ADR 0015)。 必須、 チーム内で一意、 前後の空白を除いて小文字で保存。 ログインしない人は *@example.invalid |
| departmentId | str (任意) | 所属 Department の id。 属性なし = 未所属 |

`email` 属性がない古い行は読み込み時に空文字として扱う。
"""
}

ael.State(ref.component("db_package"), "project_items") {
    form = "store"
    persistence = "replicated"
    access = "shared_write"
    concurrency = "atomic"
    title = "Project 項目 (sk = PRJ#{id})"
    statement = "割り当て先の案件。 属性は id、 name、 color (#RRGGBB)、 任意の description / tags / links / departmentId。 期間は持たない。"
    description = """
| 属性 | 型 | 説明 |
|---|---|---|
| id | str (ULID) | sk の PRJ# 以降と同じ |
| name | str | 案件名 |
| color | str (#RRGGBB) | タイムラインの色 |
| description | str (任意) | markdown の原文 (1 万字以内、 ADR 0010) |
| tags | list of str (任意) | 使用技術 (20 件以内・各 30 字以内、 NFC 正規化 + 重複除去)。 String Set ではなく List |
| links | list of map (任意) | 関連リンク (10 件以内)。 各要素 { label?: str (50 字以内), url: http(s) の URL } |
| departmentId | str (任意) | 受注した (または受注を見込む) Department の id (ADR 0016)。 部署を削除すると REMOVE される |

期間は持たない。 一覧の期間の絞り込みは、 選んだ期間と 1 日でも重なる Assignment を持つかで決める (ADR 0016)。
"""
}

ael.State(ref.component("db_package"), "assignment_items") {
    form = "store"
    persistence = "replicated"
    access = "shared_write"
    concurrency = "atomic"
    title = "Assignment 項目 (sk = ASN#{id})"
    statement = "Resource を期間 [startDate, endDateExclusive) で Project に割り当てた事実。 属性は id、 resourceId、 projectId、 startDate、 endDateExclusive、 version。"
    description = """
| 属性 | 型 | 説明 |
|---|---|---|
| id | str (ULID) | sk の ASN# 以降と同じ |
| resourceId | str | Resource の id (FK 制約はない) |
| projectId | str | Project の id (FK 制約はない) |
| startDate | str (YYYY-MM-DD) | 開始日 (この日を含む)。 sk には入れない |
| endDateExclusive | str (YYYY-MM-DD) | 終了日の翌日 (この日を含まない)。 5/1〜5/31 なら 2026-05-01 / 2026-06-01 |
| version | number | 楽観ロック (ADR 0012)。 作成で 1、 更新ごとに +1。 属性がない古い行は 1 とみなす |

DB の物理順は ULID 順で、 startDate 順の並べ替えはクライアントの責務。 期間の範囲 Query は実装していない (必要になったら startDate を載せた GSI を作る)。
"""
    preserves = [ref.invariant("half_open_assignment_interval"), ref.invariant("assignment_optimistic_lock")]
}

ael.State(ref.component("db_package"), "department_items") {
    form = "store"
    persistence = "replicated"
    access = "shared_write"
    concurrency = "atomic"
    title = "Department 項目 (sk = DEPT#{id})"
    statement = "組織ツリーのノード。 属性は id、 name (兄弟内で一意)、 parentId (任意、 属性なし = ルート)。 ツリーは adjacency list で、 Team の全ノードを読んでメモリ上で組む。"
    description = """
| 属性 | 型 | 説明 |
|---|---|---|
| id | str (ULID) | sk の DEPT# 以降と同じ |
| name | str | 部署名 (同じ親の下で一意) |
| parentId | str (任意) | 親 Department の id。 属性なし = ルート (読み込みで null に正規化)。 1 Team 内にルートは複数ありうる |

materialized path や GSI は使わない (decision.adr_0013_department_grouping_tree)。
"""
    preserves = [ref.invariant("department_tree_acyclic"), ref.invariant("department_sibling_names_unique")]
}

ael.State(ref.component("db_package"), "team_items") {
    form = "store"
    persistence = "replicated"
    access = "shared_write"
    concurrency = "atomic"
    title = "Team とメンバーシップ (sk = META / MEMBER#{userId})"
    statement = "Team 自体 (id, name, createdAt) と、 User の所属 (teamId, userId, role: admin | member, joinedAt)。 メンバーシップは 1 回の PutItem で team 側の項目と GSI1 の user 側の逆引きを同時に持つ。"
    description = "当面は team_default の 1 Team だけで運用する。 role の admin / member の区別は予約済みで、 画面はまだない。 Team の削除 (cascade) は未実装。"
}

ael.State(ref.component("db_package"), "authjs_records") {
    form = "store"
    persistence = "replicated"
    access = "shared_write"
    concurrency = "atomic"
    title = "Auth.js の User / Account / Session / VerificationToken"
    statement = "@auth/dynamodb-adapter が管理する項目。 Session と VerificationToken は TTL (expires) で消える。 1 email = 1 User。"
}

ael.State(ref.component("db_package"), "suppression_list") {
    form = "store"
    persistence = "replicated"
    access = "shared_write"
    concurrency = "atomic"
    title = "送信停止リスト (pk = SUPPRESS#{email})"
    statement = "SES で hard bounce か苦情のあったアドレス。 pk は小文字にした email、 属性は元の大小文字の email、 reason (bounce | complaint)、 bounceType / bounceSubType / complaintFeedbackType、 timestamp。"
    preserves = [ref.invariant("suppression_item_shape_shared")]
}

ael.Invariant("suppression_item_shape_shared") {
    title = "送信停止リストの項目の形は 1 か所で作る"
    category = "consistency"
    statement = "送信停止リストの項目は web と ses-bounce のどちらから書いても packages/db の buildSuppressionItem で作り、 pk は小文字にした email にする。"
    rationale = "以前は 2 つの Lambda で別々に組み立てていて、 片方だけ変える危険があった (#181)。 小文字化しないと大小文字の違うアドレスで停止をすり抜ける。"
    scope = [ref.component("db_package"), ref.component("auth"), ref.component("ses_bounce")]
}

# ── 束縛 ──────────────────────────────────────────────────────────────

impl.Bind(ref.interface("single_table_keys")) {
    code = [
        impl.symbol("pk", file="packages/db/src/keys.ts")
        impl.symbol("SK_PREFIX", file="packages/db/src/keys.ts")
        impl.symbol("assignmentSk", file="packages/db/src/keys.ts")
        impl.symbol("departmentSk", file="packages/db/src/keys.ts")
        impl.symbol("suppressionPk", file="packages/db/src/keys.ts")
        impl.symbol("userTeamsGsi1pk", file="packages/db/src/keys.ts")
    ]
    verified_by = [
        impl.symbol("repository_keys_81_single_table_design::team_scope_pk_sk::pk_teamid_team_teamid", file="packages/db/src/keys.test.ts")
        impl.symbol("repository_keys_81_single_table_design::team_scope_pk_sk::assignmentsk_id_asn_id_adr_0012_startdate", file="packages/db/src/keys.test.ts")
        impl.symbol("repository_keys_81_single_table_design::team_scope_pk_sk::departmentsk_id_dept_id_adr_0013", file="packages/db/src/keys.test.ts")
        impl.symbol("repository_keys_81_single_table_design::gsi1_user_team::gsi1_begins_with_gsi1sk_team_user_team", file="packages/db/src/keys.test.ts")
        impl.symbol("repository_keys_81_single_table_design::sk_prefix::ael_data_data_k_interface_single_table_keys_prefix", file="packages/db/src/keys.test.ts")
    ]
}

impl.Bind(ref.component("db_package").state("single_table")) {
    code = [impl.file("infra/dynamodb.tf"), impl.file("bin/create-ddb-table.sh")]
}

impl.Bind(ref.invariant("suppression_item_shape_shared")) {
    verified_by = [
        impl.symbol("buildsuppressionitem_181::builds_bounce_item_with_pk_lowercased_full_fields", file="packages/db/src/suppression-item.test.ts")
        impl.symbol("buildsuppressionitem_181::preserves_original_case_email_in_attribute_while_lowering_pk", file="packages/db/src/suppression-item.test.ts")
        impl.symbol("putsuppression_134::sends_putcommand_with_pk_suppress_email_lower_sk_meta_attributes", file="apps/web/src/lib/features/auth/suppression.server.test.ts")
    ]
}
