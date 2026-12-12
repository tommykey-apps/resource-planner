import ael
import ael.impl
import ael.ref

# ---------------------------------------------------------------------------
# Team とメンバーシップ
# ADR 0009 (自前の Team モデル、 GSI1 の 3 用途兼用、 team_default)
# ---------------------------------------------------------------------------

ael.Operation(ref.component("team"), "query_all") {
    title = "Team の全データを読む (UC#1)"
    statement = "pk = TEAM#{teamId} を 1 回の Query (LastEvaluatedKey が尽きるまでページング) で読み、 SK の接頭辞で Resource / Project / Assignment / Department に振り分ける。 知らない接頭辞 (META、 MEMBER# など) は捨てる。"
    reads = [
        ref.component("db_package").state("resource_items")
        ref.component("db_package").state("project_items")
        ref.component("db_package").state("assignment_items")
        ref.component("db_package").state("department_items")
    ]
    effects = ["io"]
    satisfies = [ref.requirement("plan_assignments_per_team")]
    preserves = [ref.invariant("tenant_partition_from_session"), ref.invariant("optional_attribute_absent_when_unset")]
    description = "ルートの +layout.server.ts が毎回呼び、 全画面がこの結果を共有する。 期間や部署での絞り込みはメモリ上で行う (Assignment は startDate を SK に持たないので、 範囲 Query はしない。 ADR 0012)。 任意の属性は、 値が空なら結果から省く (#196)。 ADR 0015 より前に作られたメールアドレスのないメンバーは空文字として読む。"
}

ael.Operation(ref.component("team"), "get_or_create_default") {
    title = "既定の Team を用意する"
    statement = "team_default の META を attribute_not_exists(pk) を条件に PutItem し、 既にあればそれを読んで返す。 何度呼んでも 1 件だけ。"
    reads = [ref.component("db_package").state("team_items")]
    writes = [ref.component("db_package").state("team_items")]
    effects = ["io"]
    description = "現状 Team は team_default だけで、 session の teamId もこれに固定 (requireSession)。 複数の Team に対応するときは、 最後に使った Team を session に持つ。"
}

ael.Operation(ref.component("team"), "add_membership") {
    title = "Team に参加させる"
    statement = "1 件の項目 pk = TEAM#{teamId} / sk = MEMBER#{userId} に、 Team から見た面と、 GSI1PK = USER#{userId} / GSI1SK = TEAM#{teamId} のユーザーから見た面を両方書く。 既に参加済みなら何もしない (attribute_not_exists)。"
    writes = [ref.component("db_package").state("team_items")]
    effects = ["io"]
}

ael.Operation(ref.component("team"), "user_team_ids") {
    title = "ユーザーの所属 Team を引く"
    statement = "GSI1 を GSI1PK = USER#{userId} で Query して、 所属する teamId の一覧を返す。"
    reads = [ref.component("db_package").state("gsi1")]
    effects = ["io"]
}

impl.Bind(ref.component("team").operation("query_all")) {
    code = [impl.symbol("queryAllByTeam")]
    verified_by = [
        impl.symbol("queryallbyteam::partitions_returned_items_by_sk_prefix_into_resources_projects_assignments_departments", file="apps/web/src/lib/features/team/query-all.server.test.ts")
        impl.symbol("queryallbyteam::paginates_via_lastevaluatedkey_until_exhausted", file="apps/web/src/lib/features/team/query-all.server.test.ts")
        impl.symbol("queryallbyteam::ignores_items_with_unknown_sk_prefix", file="apps/web/src/lib/features/team/query-all.server.test.ts")
        impl.symbol("queryallbyteam::skips_empty_list_attributes_from_result_defense_write_side_uses_remove", file="apps/web/src/lib/features/team/query-all.server.test.ts")
    ]
}

impl.Bind(ref.component("team").operation("get_or_create_default")) {
    code = [impl.symbol("getOrCreateDefaultTeam"), impl.symbol("DEFAULT_TEAM_ID"), impl.symbol("getTeam")]
    verified_by = [impl.symbol("getorcreatedefaultteam_is_idempotent", file="apps/web/src/lib/features/team/integration.test.ts")]
}

impl.Bind(ref.component("team").operation("add_membership")) {
    code = [impl.symbol("addMembership")]
    verified_by = [impl.symbol("team_membership_addmembership_writes_both_team_centric_and_gsi1_user_centric_facets", file="apps/web/src/lib/features/team/integration.test.ts")]
}

impl.Bind(ref.component("team").operation("user_team_ids")) {
    code = [impl.symbol("getUserTeamIds")]
}
