import ael
import ael.impl
import ael.ref

# ---------------------------------------------------------------------------
# 認証 (Auth.js + Email Magic Link)
# ADR 0008 (Clerk から Auth.js へ)、 ADR 0011 (Better Auth への移行は保留)、 #134 (送信停止リスト)
# ---------------------------------------------------------------------------

ael.Invariant("sign_in_gate_fail_closed") {
    title = "ログインは許可ドメインかつ送信停止されていないアドレスだけ"
    category = "security"
    statement = "Magic Link を送るのは、 メールアドレスが @{ALLOWED_DOMAIN} で終わり (大文字小文字は無視、 サブドメインは不可)、 かつ送信停止リストにないときだけ。 ALLOWED_DOMAIN が未設定ならすべて拒否する。"
    rationale = "社内ツールなので、 ドメインの外の人を入れない。 設定漏れで全員を通すより、 誰も入れない方が安全。 不達や苦情のあったアドレスに送り続けると SES の送信評価が下がり、 アカウントが停止される。"
    scope = [ref.component("auth")]
}

ael.Config(ref.component("auth"), "allowed_domain") {
    title = "ALLOWED_DOMAIN"
    set_at = "boot"
    statement = "ログインを許すメールアドレスのドメイン (例: tommykeyapp.com)。 未設定ならすべて拒否する。"
}

ael.Config(ref.component("auth"), "auth_secret") {
    title = "AUTH_SECRET / AUTH_SECRET_PARAM"
    set_at = "boot"
    statement = "Auth.js の署名鍵。 開発とテストでは AUTH_SECRET をそのまま使い、 本番では AUTH_SECRET_PARAM (SSM の SecureString) をモジュールの読み込み時に取得する。 どちらもなければ起動時に例外を投げる。"
    description = "Lambda の Parameters and Secrets Extension は使わない (コンテナ時代に layer が使えず、 SDK で直接取る形が残っている。 #168)。"
}

ael.Config(ref.component("auth"), "email_transport") {
    title = "Magic Link の送り方"
    set_at = "boot"
    values = ["ses", "dev_log"]
    default = "dev_log"
    statement = "EMAIL_FROM が @tommykeyapp.com で、 EMAIL_SERVER が未設定なら SES (SESv2 SendEmail) で送る。 それ以外は標準エラーにリンクを出し、 AUTH_TEST_MAGIC_LINK_FILE があればそのファイルにも追記する (E2E がリンクを読む)。"
}

ael.Operation(ref.component("auth"), "sign_in_gate") {
    title = "ログインを許すか決める"
    statement = "Auth.js の callbacks.signIn から呼ばれ、 ドメインを確かめてから送信停止リストを 1 件 GetItem で引く。"
    reads = [ref.component("db_package").state("suppression_list")]
    effects = ["io"]
    satisfies = [ref.requirement("sign_in_with_company_email")]
    preserves = [ref.invariant("sign_in_gate_fail_closed")]
}

ael.Operation(ref.component("auth"), "send_magic_link") {
    title = "Magic Link を送る"
    statement = "Auth.js の Nodemailer provider の sendVerificationRequest を差し替え、 email_transport に従って SES で送るか、 開発用にリンクを出力する。 SMTP には接続しない (server はダミー)。"
    effects = ["io"]
}

ael.Operation(ref.component("auth"), "authjs_handle") {
    title = "Auth.js の handle"
    statement = "SvelteKitAuth の設定 (DynamoDB adapter、 Nodemailer provider、 画面の URL、 callbacks、 events)。 ログインのたびに events.signIn で既定の Team を用意して参加させる (失敗してもログインは成功させ、 次のログインで再試行する)。"
    calls = [
        ref.component("auth").operation("sign_in_gate")
        ref.component("auth").operation("send_magic_link")
        ref.component("team").operation("get_or_create_default")
        ref.component("team").operation("add_membership")
    ]
    reads = [ref.component("db_package").state("authjs_records")]
    writes = [ref.component("db_package").state("authjs_records")]
    effects = ["io"]
    description = "User / Account / Session / VerificationToken は @auth/dynamodb-adapter が同じテーブルに書く (キーの形は adapter が決める。 ADR 0009)。"
}

ael.Operation(ref.component("auth"), "require_session") {
    title = "認証済みの session を取る"
    statement = "Auth.js の session を読み、 user.id と user.email がなければ 401 (code = authRequired) を投げる。 返す AppSession の teamId は server 側で決める (現状は team_default 固定)。"
    effects = ["io"]
    preserves = [ref.invariant("tenant_partition_from_session")]
}

ael.Operation(ref.component("auth"), "form_action") {
    title = "form action の共通処理"
    statement = "requireSession → formData → Zod の safeParse → 失敗なら fail(400, { errors }) / 成功なら業務処理 → { action, success: true, ... } を返す、 を 1 か所にまとめた factory。"
    calls = [ref.component("auth").operation("require_session")]
    description = "エラーの形 (ServerErrors) を全 form action で揃える (#171 / #179)。 server 専用 (client の bundle に入るとビルドが失敗する)。"
}

ael.Operation(ref.component("auth"), "suppression_lookup") {
    title = "送信停止リストを読み書きする (web 側)"
    statement = "pk = SUPPRESS#{小文字のメールアドレス} / sk = META を 1 件で読み書きする。 項目の形は packages/db の buildSuppressionItem で ses-bounce と揃える。"
    reads = [ref.component("db_package").state("suppression_list")]
    writes = [ref.component("db_package").state("suppression_list")]
    effects = ["io"]
    preserves = [ref.invariant("suppression_item_shape_shared")]
}

# ── 束縛 ──────────────────────────────────────────────────────────────

impl.Bind(ref.component("auth").operation("sign_in_gate")) {
    code = [impl.symbol("shouldAllowSignIn"), impl.symbol("isDomainAllowed")]
}

impl.Bind(ref.component("auth").operation("send_magic_link")) {
    code = [impl.symbol("sendMagicLinkDev")]
    verified_by = [
        impl.symbol("sendmagiclinkdev_113::appends_email_t_url_n_to_auth_test_magic_link_file_when_set", file="apps/web/src/lib/features/auth/auth.server.test.ts")
        impl.symbol("sendmagiclinkdev_113::does_not_touch_the_filesystem_when_auth_test_magic_link_file_is_unset", file="apps/web/src/lib/features/auth/auth.server.test.ts")
    ]
}

impl.Bind(ref.component("auth").operation("require_session")) {
    code = [impl.symbol("requireSession"), impl.symbol("AppSession")]
    verified_by = [
        impl.symbol("requiresession_auth_js::throws_401_with_code_authrequired_when_session_is_null_signed_out", file="apps/web/src/lib/features/auth/session.server.test.ts")
        impl.symbol("requiresession_auth_js::throws_401_with_code_authrequired_when_user_id_is_missing", file="apps/web/src/lib/features/auth/session.server.test.ts")
        impl.symbol("requiresession_auth_js::throws_401_with_code_authrequired_when_user_email_is_missing", file="apps/web/src/lib/features/auth/session.server.test.ts")
        impl.symbol("requiresession_auth_js::returns_appsession_when_auth_js_session_has_user_id_user_email", file="apps/web/src/lib/features/auth/session.server.test.ts")
    ]
}

impl.Bind(ref.component("auth").operation("form_action")) {
    code = [impl.symbol("makeFormAction")]
    verified_by = [
        impl.symbol("makeformaction_171::requiresession_failure_propagates_throws_no_run_no_fail", file="apps/web/src/lib/features/auth/form-action.server.test.ts")
        impl.symbol("makeformaction_171::schema_fail_returns_fail_400_with_formatted_servererrors_action_field", file="apps/web/src/lib/features/auth/form-action.server.test.ts")
    ]
}

impl.Bind(ref.component("auth").operation("suppression_lookup")) {
    code = [impl.symbol("isSuppressed"), impl.symbol("getSuppression"), impl.symbol("putSuppression", file="apps/web/src/lib/features/auth/suppression.server.ts")]
    verified_by = [
        impl.symbol("getsuppression_134::getcommand_key_lower_case_email_mixed_case_hit", file="apps/web/src/lib/features/auth/suppression.server.test.ts")
        impl.symbol("issuppressed_134::true_when_record_found", file="apps/web/src/lib/features/auth/suppression.server.test.ts")
    ]
}

impl.Bind(ref.invariant("sign_in_gate_fail_closed")) {
    verified_by = [
        impl.symbol("isdomainallowed::returns_false_fail_closed_when_allowed_is_undefined", file="apps/web/src/lib/features/auth/auth.server.test.ts")
        impl.symbol("isdomainallowed::rejects_subdomain_prefix_when_allowed_is_the_bare_domain", file="apps/web/src/lib/features/auth/auth.server.test.ts")
        impl.symbol("isdomainallowed::rejects_subdomain_emails_when_allowed_is_bare_domain_endswith_uses_prefix", file="apps/web/src/lib/features/auth/auth.server.test.ts")
        impl.symbol("isdomainallowed::is_case_insensitive_on_both_sides", file="apps/web/src/lib/features/auth/auth.server.test.ts")
        impl.symbol("shouldallowsignin_134::allowed_undefined_false_fail_closed", file="apps/web/src/lib/features/auth/auth.server.test.ts")
        impl.symbol("shouldallowsignin_134::domain_suppression_hit_false", file="apps/web/src/lib/features/auth/auth.server.test.ts")
        impl.symbol("shouldallowsignin_134::domain_false_suppression_reject", file="apps/web/src/lib/features/auth/auth.server.test.ts")
    ]
}

impl.Bind(ref.invariant("tenant_partition_from_session")) {
    verified_by = [
        impl.symbol("patch_api_assignments_id::uses_session_teamid_server_resolved_body_teamid_cross_tenant", file="apps/web/src/routes/api/assignments/[id]/server.test.ts")
        impl.symbol("patch_api_assignments_id::propagates_requiresession_failure_e_g_unauth_without_repository_call", file="apps/web/src/routes/api/assignments/[id]/server.test.ts")
        impl.symbol("requiresession_auth_js::throws_401_with_code_authrequired_when_session_has_no_user", file="apps/web/src/lib/features/auth/session.server.test.ts")
    ]
}
