import ael
import ael.impl
import ael.ref

# ---------------------------------------------------------------------------
# 入口と実行環境
# routes の JSON API、 Lambda Web Function の入口、 DynamoDB の接続先、
# SES の不達の受け口、 データ移行
# ADR 0005 / 0012 (PATCH API)、 ADR 0014 (Lambda Web Functions)、 #134 / #143 / #235
# ---------------------------------------------------------------------------

# ── routes ────────────────────────────────────────────────────────────

ael.Operation(ref.component("web_routes"), "patch_assignment") {
    title = "PATCH /api/assignments/[id]"
    interface = ref.interface("assignment_patch_api")
    statement = "requireSession で teamId を取り、 path の id と body を assignmentApiUpdateSchema で検証して updateAssignment を呼ぶ。 版の競合なら最新を読み直して 409 で返す。 body の teamId は無視する。"
    calls = [
        ref.component("auth").operation("require_session")
        ref.component("assignment").operation("update")
        ref.component("assignment").operation("get")
    ]
    effects = ["io"]
    errors = {
        validation = "400 { errors }: id がない、 JSON が壊れている、 Zod の検証に落ちた。"
        unauthenticated = "401: session がない (requireSession が投げる)。"
        conflict = "409 { conflict: true, latest }: expectedVersion が古い。"
    }
    preserves = [ref.invariant("tenant_partition_from_session"), ref.invariant("assignment_optimistic_lock")]
}

ael.Operation(ref.component("web_routes"), "layout_load") {
    title = "ルートの +layout.server.ts の load"
    statement = "未ログインなら /sign-in 以外を /sign-in へリダイレクトする。 ログイン済みなら queryAllByTeam で Team の全データを読み、 案件の説明を HTML に変換して全画面に渡す。 部署の絞り込みの初期値もここで決める。"
    calls = [
        ref.component("auth").operation("require_session")
        ref.component("team").operation("query_all")
        ref.component("project").operation("render_description")
        ref.component("department").operation("filter_ids")
    ]
    effects = ["io"]
    satisfies = [ref.requirement("plan_assignments_per_team")]
}

impl.Bind(ref.component("web_routes").operation("patch_assignment")) {
    code = [impl.symbol("PATCH", file="apps/web/src/routes/api/assignments/[id]/+server.ts")]
    verified_by = [
        impl.symbol("patch_api_assignments_id::calls_updateassignment_teamid_payload_incl_expectedversion_and_returns_new_version_adr_0012", file="apps/web/src/routes/api/assignments/[id]/server.test.ts")
        impl.symbol("patch_api_assignments_id::returns_409_latest_on_version_conflict_adr_0012", file="apps/web/src/routes/api/assignments/[id]/server.test.ts")
        impl.symbol("patch_api_assignments_id::returns_400_with_formatted_zod_errors_when_startdate_enddateexclusive_179", file="apps/web/src/routes/api/assignments/[id]/server.test.ts")
    ]
}

impl.Bind(ref.component("web_routes").operation("layout_load")) {
    code = [impl.file("apps/web/src/routes/+layout.server.ts")]
    verified_by = [
        impl.symbol("layout_server_ts_load_pr_n4_refs_187::throws_redirect_for_unauthenticated_user_on_non_sign_in_path", file="apps/web/src/routes/layout.server.test.ts")
        impl.symbol("layout_server_ts_load_pr_n4_refs_187::attaches_descriptionhtml_sanitized_markdown_html_to_each_project_when_authenticated", file="apps/web/src/routes/layout.server.test.ts")
    ]
}

# ── Lambda Web Function ───────────────────────────────────────────────

ael.Operation(ref.component("web_function_runtime"), "start_server") {
    title = "Web Function の入口で adapter-node を起動する"
    statement = "AWS_LAMBDA_HTTP_ENDPOINT を最後のコロンで HOST と PORT に分けて環境変数に入れ、 adapter-node の出力 (build/index.js) を読み込む。 値が欠けていれば起動時に例外を投げる。"
    effects = ["io"]
    description = "配布物は scripts/package-web-function.mjs が esbuild でこの入口を index.js にし、 build/ と本番依存 (node-linker=hoisted) を zip にする。 デプロイ後に scripts/smoke-web-function.mjs が署名付きで疎通を確かめる。"
}

impl.Bind(ref.component("web_function_runtime").operation("start_server")) {
    code = [impl.symbol("parseListenAddress"), impl.file("apps/web/src/lambda/web-function-entry.ts")]
    verified_by = [
        impl.symbol("parselistenaddress::splits_at_the_last_colon_so_an_ipv6_host_keeps_its_colons", file="apps/web/src/lambda/listen-address.test.ts")
        impl.symbol("parselistenaddress::throws_when_the_value_is_missing", file="apps/web/src/lambda/listen-address.test.ts")
    ]
}

ael.Config(ref.component("web_function_runtime"), "execution_environment") {
    title = "実行環境の判定"
    set_at = "boot"
    values = ["lambda", "local"]
    default = "local"
    statement = "AWS_EXECUTION_ENV が AWS_Lambda_ で始まり、 さらに Event Function の印 (AWS_LAMBDA_FUNCTION_NAME と LAMBDA_TASK_ROOT) か Web Function の印 (AWS_LAMBDA_HTTP_ENDPOINT と AWS_LAMBDA_METADATA_TOKEN) が揃っていれば Lambda とみなす。 Lambda では DynamoDB の endpoint を設定せず、 SDK の既定 (IAM ロールとリージョン) を使う。"
}

# ── DynamoDB の接続先 ─────────────────────────────────────────────────

ael.Operation(ref.component("shared_db"), "build_client_config") {
    title = "DynamoDB の接続設定を作る"
    statement = "Lambda の外では AWS_ENDPOINT_URL (なければ DYNAMODB_ENDPOINT) を使い、 SDK に渡すのと同じ endpoint を assertSafeDbEnv で確かめる。 Lambda では endpoint も認証情報も渡さない。"
    preserves = [ref.invariant("no_production_db_from_local")]
    description = "Auth.js の adapter も同じ設定を使う。 ローカルのテーブル名は resource-planner-local。"
}

impl.Bind(ref.component("shared_db").operation("build_client_config")) {
    code = [impl.symbol("buildDynamoConfig"), impl.symbol("dynamoClientConfig"), impl.symbol("assertSafeDbEnv"), impl.symbol("detectLambda")]
    verified_by = [
        impl.symbol("builddynamoconfig_235::endpoint_lambda_sdk_iam_role_runtime_region", file="apps/web/src/lib/shared/db/client-config.server.test.ts")
        impl.symbol("detectlambda_web_functions::returns_true_when_all_3_web_function_markers_are_set", file="apps/web/src/lib/shared/db/env-guard.test.ts")
        impl.symbol("detectlambda_143::returns_false_if_any_single_marker_is_missing_paranoid_and", file="apps/web/src/lib/shared/db/env-guard.test.ts")
    ]
}

impl.Bind(ref.invariant("no_production_db_from_local")) {
    verified_by = [
        impl.symbol("assertsafedbenv::throws_when_endpoint_is_unset_and_not_in_lambda", file="apps/web/src/lib/shared/db/env-guard.test.ts")
        impl.symbol("assertsafedbenv::throws_when_endpoint_points_to_a_non_localhost_host_and_not_in_lambda", file="apps/web/src/lib/shared/db/env-guard.test.ts")
        impl.symbol("assertsafedbenv::rejects_http_localhost_evil_com_prefix_bypass_attempts", file="apps/web/src/lib/shared/db/env-guard.test.ts")
        impl.symbol("assertsafedbenv::rejects_dotted_hostnames_even_when_the_first_label_looks_like_a_service_name", file="apps/web/src/lib/shared/db/env-guard.test.ts")
        impl.symbol("assertsafedbenv::rejects_non_http_s_schemes_143_file_data_bypass", file="apps/web/src/lib/shared/db/env-guard.test.ts")
        impl.symbol("assertsafedbenv::allows_a_dotless_docker_network_hostname_such_as_a_ci_service_container_name", file="apps/web/src/lib/shared/db/env-guard.test.ts")
    ]
}

# ── SES の不達と苦情 ──────────────────────────────────────────────────

ael.Operation(ref.component("ses_bounce"), "record_suppression") {
    title = "不達と苦情を送信停止リストに入れる"
    statement = "SNS の各 record の Message (SES の通知 JSON) から、 hard bounce (bounceType = Permanent) の宛先と、 苦情のすべての宛先を選び、 送信停止リストに PutItem する。 soft bounce は SES が再送するので入れない。"
    writes = [ref.component("db_package").state("suppression_list")]
    effects = ["io"]
    preserves = [ref.invariant("suppression_item_shape_shared")]
}

impl.Bind(ref.component("ses_bounce").operation("record_suppression")) {
    code = [impl.symbol("handler"), impl.symbol("selectSuppressionsFromNotification"), impl.symbol("putSuppression", file="apps/ses-bounce/src/handler.ts")]
    verified_by = [
        impl.symbol("selectsuppressionsfromnotification_134::hard_bounce_1_permanent", file="apps/ses-bounce/src/handler.test.ts")
        impl.symbol("selectsuppressionsfromnotification_134::soft_bounce_transient_0_ses_retry", file="apps/ses-bounce/src/handler.test.ts")
        impl.symbol("selectsuppressionsfromnotification_134::complaint_1_reason_complaint_feedback_type", file="apps/ses-bounce/src/handler.test.ts")
        impl.symbol("handler_lambda_entry::soft_bounce_putsuppression", file="apps/ses-bounce/src/handler.test.ts")
    ]
}

ael.Flow("ses_bounce_suppression") {
    title = "不達のアドレスに Magic Link を送らない"
    statement = "SES の不達と苦情を ses-bounce が送信停止リストに入れ、 次のログインで web がそれを見て Magic Link を送らない。"
    mode = "pipeline"
    trigger = "SES が Magic Link の送信で hard bounce か苦情を受け、 SNS のトピックに通知する"
    steps = [
        ael.Step(ref.component("ses_bounce").operation("record_suppression")) {
            action = "通知から対象のアドレスを選び、 SUPPRESS#{email} を書く。"
        }
        ael.Step(ref.component("auth").operation("sign_in_gate")) {
            action = "次のログインで送信停止リストを引き、 該当すれば拒否する (Magic Link は送らない)。"
        }
    ]
    effects = ["io"]
    preserves = [ref.invariant("sign_in_gate_fail_closed")]
}

# ── データ移行 ────────────────────────────────────────────────────────

ael.Operation(ref.component("db_migrations"), "migrate_assignment_keys") {
    title = "Assignment のキーを安定キーへ移す (ADR 0012)"
    statement = "ASN#{startDate}#{id} を ASN#{id} + version = 1 に書き換える。 --rollback で逆向き。 どちらも冪等で、 移行済みの項目には触らない。 実行前にオンデマンドバックアップを取る。"
    reads = [ref.component("db_package").state("assignment_items")]
    writes = [ref.component("db_package").state("assignment_items")]
    effects = ["io"]
}

ael.Operation(ref.component("db_migrations"), "migrate_project_departments") {
    title = "案件に部署を入れる (ADR 0016)"
    statement = "部署のない案件に、 アサインされているメンバーの部署のうち最も多いものを入れる。 決められないものは未所属のまま残し、 一覧を出力する。 --dry-run で書かずに確認できる。"
    reads = [
        ref.component("db_package").state("project_items")
        ref.component("db_package").state("assignment_items")
        ref.component("db_package").state("resource_items")
    ]
    writes = [ref.component("db_package").state("project_items")]
    effects = ["io"]
}

impl.Bind(ref.component("db_migrations").operation("migrate_assignment_keys")) {
    verified_by = [
        impl.symbol("planassignmentkeymigration_adr_0012::round_trip_forward_rollback_sk", file="packages/db/migrations/migrate-assignment-keys.test.ts")
        impl.symbol("planassignmentkeymigration_adr_0012::forward_idempotent_item", file="packages/db/migrations/migrate-assignment-keys.test.ts")
    ]
}

impl.Bind(ref.component("db_migrations").operation("migrate_project_departments")) {
    verified_by = [impl.file("packages/db/migrations/migrate-project-departments.test.ts")]
}
