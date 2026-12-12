import ael
import ael.impl
import ael.ref

# ---------------------------------------------------------------------------
# アサイン (Assignment)
# ADR 0004 (半開区間)、 ADR 0005 (ドラッグ / リサイズの PATCH)、 ADR 0012 (安定キー + 楽観ロック)
# ---------------------------------------------------------------------------

ael.Invariant("half_open_assignment_interval") {
    title = "アサインの期間は半開区間 [startDate, endDateExclusive)"
    category = "consistency"
    statement = "DB・API・repository・型・ResourceTimeline では期間を半開区間 [startDate, endDateExclusive) で扱い、 inclusive な終了日 (フォームの「終了日 (含む)」) から +1 日する変換は Zod schema の .transform() (toExclusivePayload) の 1 か所だけで行う。"
    rationale = "変換を 1 か所に閉じれば ±1 日がレイヤをまたいで散らばらない。 隣接する期間 [5/1, 5/3) と [5/3, 5/5) が重ならない。"
    description = "フィールド名を endDateExclusive にし、 フォーム生の型 (z.input、 endDate) と変換後の型 (z.output、 endDateExclusive) を別にして、 取り違えをコンパイラに見つけさせる。 編集画面で DB の値を「終了日 (含む)」に戻すときだけ -1 日する。 PATCH API の body はすでに endDateExclusive なので変換しない。"
    scope = [ref.component("assignment")]
}

ael.Invariant("assignment_optimistic_lock") {
    title = "アサインの更新は version で楽観ロックする"
    category = "consistency"
    statement = "Assignment の更新は attribute_exists(sk) AND version = :expected を条件にした 1 回の PutItem で行い、 成功したら version を +1 する。 条件が合わなければ書き込まず、 呼び出し元に競合 (API は 409 と最新の項目) を返す。"
    rationale = "複数人で同時に編集したとき、 後から保存した人が他人の変更を黙って上書きする (lost update) のを防ぐ。"
    scope = [ref.component("assignment"), ref.component("web_routes")]
}

ael.Interface("assignment_patch_api") {
    mechanism = "api"
    title = "PATCH /api/assignments/[id]"
    statement = "タイムラインのドラッグ / リサイズで使う JSON API。 body は { resourceId, projectId, startDate, endDateExclusive, expectedVersion }、 成功は 200 { success, version }、 検証エラーは 400 { errors } (form action と同じ ServerErrors の形)、 競合は 409 { conflict: true, latest }。"
    compatibility = "アプリ内部の RPC。 同じデプロイの client (api-client.ts) だけが呼ぶので、 両方を同じ PR で変える。"
    description = "CSRF: SvelteKit の origin check は JSON を対象外にするため、 SameSite=Lax の cookie と CORS の preflight に頼っている (#169)。"
    preserves = [ref.invariant("assignment_optimistic_lock"), ref.invariant("tenant_partition_from_session")]
}

ael.Operation(ref.component("assignment"), "create") {
    title = "アサインを作る"
    statement = "フォームの値を assignmentCreateSchema で検証・変換し、 sk = ASN#{新しい ULID}、 version = 1 の項目を attribute_not_exists(sk) を条件に PutItem する。"
    writes = [ref.component("db_package").state("assignment_items")]
    effects = ["io"]
    pre = ["startDate <= endDate (inclusive) を schema が確かめている。"]
    post = ["保存した項目は endDateExclusive = endDate + 1 日、 version = 1。"]
    preserves = [ref.invariant("half_open_assignment_interval"), ref.invariant("tenant_partition_from_session")]
    satisfies = [ref.requirement("plan_assignments_per_team")]
}

ael.Operation(ref.component("assignment"), "update") {
    title = "アサインを変える (楽観ロック)"
    statement = "sk = ASN#{id} は startDate を変えても変わらないので、 1 回の PutItem で上書きする。 条件 attribute_exists(sk) AND version = :expected、 書き込む version は expectedVersion + 1。"
    writes = [ref.component("db_package").state("assignment_items")]
    effects = ["io"]
    pre = ["expectedVersion はクライアントが最後に読んだ version。"]
    post = ["書き込んだ新しい version を返す。"]
    errors = {
        AssignmentVersionConflictError = "ConditionalCheckFailedException を変換したもの。 他の人が先に更新したか、 項目が消えている。 何も書き込んでいない。"
    }
    preserves = [ref.invariant("assignment_optimistic_lock"), ref.invariant("half_open_assignment_interval")]
}

ael.Operation(ref.component("assignment"), "delete") {
    title = "アサインを消す"
    statement = "sk = ASN#{id} を DeleteItem する。 条件はなく、 すでにない項目を消しても成功する (冪等)。"
    writes = [ref.component("db_package").state("assignment_items")]
    effects = ["io"]
}

ael.Operation(ref.component("assignment"), "get") {
    title = "アサインを 1 件読む"
    statement = "GetItem で 1 件読む。 主に競合 (409) のとき最新の項目をクライアントへ返すために使う。 version がない古い行は 1 とみなす。"
    reads = [ref.component("db_package").state("assignment_items")]
    effects = ["io"]
}

ael.Operation(ref.component("assignment"), "query_related") {
    title = "Resource / Project に紐づくアサインの sk を集める"
    statement = "pk = TEAM#{teamId} AND begins_with(sk, ASN#) を Query し、 FilterExpression で resourceId か projectId を絞って sk の一覧を返す。 LastEvaluatedKey でページングする。"
    reads = [ref.component("db_package").state("assignment_items")]
    effects = ["io"]
    description = "対象外の Assignment も読む (RCU を使う)。 社内ツールの規模では問題ないが、 SaaS 化するなら GSI を検討する。"
}

ael.Operation(ref.component("assignment"), "patch_from_timeline") {
    title = "ドラッグ / リサイズを保存する (クライアント)"
    interface = ref.interface("assignment_patch_api")
    statement = "タイムラインで帯を動かしたら画面を先に変え (optimistic UI)、 PATCH /api/assignments/[id] を送る。 同じ id の前のリクエストが終わっていなければ AbortController で取り消して最後の 1 つだけを送る (cancel-latest)。"
    post = [
        "成功したら返ってきた version を手元に反映する。"
        "失敗したら変更前の状態に戻し、 toast で知らせる。 409 なら最新の項目を表示して自分の変更を捨てる。"
    ]
    errors = {
        superseded = "同じ id の新しいリクエストで取り消された。 何もしない。"
    }
    description = "自分の速い連続ドラッグで、 前の PATCH が取り消される前にサーバーで確定していると、 まれに自分自身と 409 になる (データは壊れない)。"
}

# ── 束縛 ──────────────────────────────────────────────────────────────

impl.Bind(ref.component("assignment").operation("create")) {
    code = [impl.symbol("createAssignment"), impl.symbol("assignmentCreateSchema"), impl.symbol("toExclusivePayload")]
    verified_by = [impl.symbol("createassignment_adr_0012::uses_stable_sk_asn_id_version_1_half_open_interval", file="apps/web/src/lib/features/assignment/repository.server.test.ts")]
}

impl.Bind(ref.component("assignment").operation("update")) {
    code = [impl.symbol("updateAssignment"), impl.symbol("AssignmentVersionConflictError")]
}

impl.Bind(ref.component("assignment").operation("delete")) {
    code = [impl.symbol("deleteAssignment")]
    verified_by = [impl.symbol("deleteassignment_adr_0012::sends_deletecommand_with_stable_sk_asn_id", file="apps/web/src/lib/features/assignment/repository.server.test.ts")]
}

impl.Bind(ref.component("assignment").operation("get")) {
    code = [impl.symbol("getAssignment")]
}

impl.Bind(ref.component("assignment").operation("query_related")) {
    code = [impl.symbol("queryRelatedAssignmentSk")]
    verified_by = [impl.symbol("queryrelatedassignmentsk_172::pagination_lastevaluatedkey_page", file="apps/web/src/lib/features/assignment/repository.server.test.ts")]
}

impl.Bind(ref.component("assignment").operation("patch_from_timeline")) {
    code = [impl.symbol("patchAssignment")]
    verified_by = [
        impl.symbol("patchassignment_cancel_latest_231::aborts_the_previous_in_flight_request_for_the_same_id_old_call_resolves_to_superseded", file="apps/web/src/lib/features/assignment/api-client.test.ts")
        impl.symbol("patchassignment_180_adr_0012::returns_ok_false_conflict_true_latest_on_409_version_conflict_adr_0012", file="apps/web/src/lib/features/assignment/api-client.test.ts")
    ]
}

impl.Bind(ref.invariant("half_open_assignment_interval")) {
    verified_by = [
        impl.symbol("assignmentcreateschema::transforms_inclusive_enddate_to_exclusive_enddateexclusive_1_day", file="apps/web/src/lib/features/assignment/schema.test.ts")
        impl.symbol("assignmentcreateschema::transforms_across_month_boundary_correctly", file="apps/web/src/lib/features/assignment/schema.test.ts")
        impl.symbol("assignmentapiupdateschema::rejects_startdate_enddateexclusive_would_be_empty_interval", file="apps/web/src/lib/features/assignment/schema.test.ts")
        impl.symbol("fromtimelineassignment::survives_a_roundtrip_db_timeline_db_without_drift", file="apps/web/src/lib/features/assignment/timeline/adapter.test.ts")
    ]
}

impl.Bind(ref.invariant("assignment_optimistic_lock")) {
    verified_by = [
        impl.symbol("updateassignment_adr_0012_optimistic_lock::single_putcommand_to_stable_sk_with_version_condition_increments_version", file="apps/web/src/lib/features/assignment/repository.server.test.ts")
        impl.symbol("updateassignment_adr_0012_optimistic_lock::maps_conditionalcheckfailedexception_to_assignmentversionconflicterror", file="apps/web/src/lib/features/assignment/repository.server.test.ts")
        impl.symbol("updateassignment_adr_0012_optimistic_lock::startdate_change_keeps_the_same_sk_no_rename_no_transactwrite", file="apps/web/src/lib/features/assignment/repository.server.test.ts")
        impl.symbol("patch_api_assignments_id::returns_409_latest_on_version_conflict_adr_0012", file="apps/web/src/routes/api/assignments/[id]/server.test.ts")
        impl.symbol("optimistic_lock_stale_expectedversion_is_rejected_with_assignmentversionconflicterror_adr_0012", file="apps/web/src/lib/features/team/integration.test.ts")
    ]
}
