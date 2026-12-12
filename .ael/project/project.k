import ael
import ael.impl
import ael.ref

# ---------------------------------------------------------------------------
# 案件 (Project)
# ADR 0006 (cascade delete)、 ADR 0010 (詳細を同じ項目に持つ)、 ADR 0016 (部署と期間の絞り込み)
# ---------------------------------------------------------------------------

ael.Invariant("optional_attribute_absent_when_unset") {
    title = "未設定の任意属性は属性ごと持たない (REMOVE)"
    category = "consistency"
    statement = "任意の属性 (Project の description / tags / links / departmentId、 Resource の departmentId、 Department の parentId) は、 未設定・空文字・空配列なら属性そのものを書かない (作成時は入れず、 更新時は REMOVE)。 読み込みでは、 保存されている任意属性を落とさずに domain object へ戻し、 ないものはキーごと出さない。"
    rationale = "「保存されているけど空」の状態を作らないことで、 書き込みと読み込みの往復が一致する。 読み込みで項目を as <Entity> と丸ごとキャストすると、 任意属性を足したときに読み忘れを型が検出できず、 「保存されるが読み込むと常に undefined」という不具合を生んだ (#196)。"
    description = """
読み込みの規約 (#196 で確定): DynamoDB の項目から domain object を組むときは `as Project` のような全体キャストを禁止し、 フィールドごとのキャストと、 任意属性は条件付きの spread にする。

```ts
const project: Project = {
  id: item.id as string,
  name: item.name as string,
  color: item.color as string,
  ...(typeof item.description === 'string' && item.description.length > 0 ? { description: item.description } : {}),
  ...(Array.isArray(item.tags) && item.tags.length > 0 ? { tags: item.tags as string[] } : {}),
};
```

UpdateExpression は SET と REMOVE を同じ式に並べられるが、 同じ属性を両方に書くと ValidationException になるので、 属性ごとにどちらか一方に振り分ける。 存在しない属性の REMOVE は何もしない (古い項目にも安全)。 DocumentClient の removeUndefinedValues は undefined を消すが空配列は L: [] で保存するので、 空配列は自分で REMOVE に回す。
"""
    scope = [ref.component("project"), ref.component("resource"), ref.component("department"), ref.component("team")]
}

ael.Invariant("project_markdown_sanitized") {
    title = "案件の説明の markdown は sanitize してから HTML にする"
    category = "security"
    statement = "Project の description は server 側 (+layout.server.ts の load) で marked で HTML にし、 isomorphic-dompurify で sanitize してから client に渡す。 img / style / iframe / object / embed / form / input / button / script / svg と、 style / onerror / onload / onclick 属性を禁止し、 URI は http(s) と mailto だけ許す。"
    rationale = "description は利用者が自由に書ける。 sanitize しないと <img onerror> などの XSS の経路になる。 CSP (script-src 'self' 'nonce-...') と二段で防ぐ。"
    description = "SAFE_FOR_TEMPLATES は使わない (CVE-2025-26791 の発火条件)。 DOMPurify は <a> の target を落とすので、 markdown 内のリンクは同じタブで開く。 links 一覧は別途 target=\"_blank\" rel=\"noopener noreferrer\" で開く。 server で render するのは、 $effect 内の動的 import が SSR で動かず初回表示で説明が空になるため。"
    scope = [ref.component("project")]
}

ael.Operation(ref.component("project"), "create") {
    title = "案件を作る"
    statement = "sk = PRJ#{ULID} の項目を attribute_not_exists(sk) を条件に PutItem する。 空でない任意属性だけを入れる。"
    writes = [ref.component("db_package").state("project_items")]
    effects = ["io"]
    preserves = [ref.invariant("optional_attribute_absent_when_unset"), ref.invariant("tenant_partition_from_session")]
}

ael.Operation(ref.component("project"), "update") {
    title = "案件を変える"
    statement = "UpdateItem (attribute_exists(sk))。 name と color は SET、 任意属性は値があれば SET、 なければ REMOVE に属性ごとに振り分ける。 tags / links は部分更新せず全体を置き換える。"
    writes = [ref.component("db_package").state("project_items")]
    effects = ["io"]
    preserves = [ref.invariant("optional_attribute_absent_when_unset")]
}

ael.Operation(ref.component("project"), "delete_cascade") {
    title = "案件を消す (関連アサインごと)"
    statement = "projectId が一致する Assignment の sk を集め、 本体と合わせて 1 回の TransactWriteItems で消す。"
    calls = [ref.component("assignment").operation("query_related")]
    reads = [ref.component("db_package").state("assignment_items")]
    writes = [ref.component("db_package").state("project_items"), ref.component("db_package").state("assignment_items")]
    effects = ["io"]
    errors = {
        cascade_limit = "本体 + 関連 Assignment が 100 項目を超えた。 何も消さない。"
    }
    preserves = [ref.invariant("cascade_delete_related_assignments")]
}

ael.Operation(ref.component("project"), "render_description") {
    title = "案件の説明を HTML にする"
    statement = "markdown の description を marked (同期 API) で HTML にし、 isomorphic-dompurify で sanitize する。 null / undefined / 空なら空文字。"
    effects = {forbids = ["io"]}
    preserves = [ref.invariant("project_markdown_sanitized")]
}

ael.Operation(ref.component("project"), "filter_by_period") {
    title = "案件を期間で絞る"
    statement = "選んだ期間 (今日 / 今月 / 今年 / すべて、 初期値は今月) と 1 日でも重なる Assignment を 1 件以上持つ案件の id を返す。 「すべて」は絞らない (割り当て 0 件の案件はここでだけ出る)。"
    effects = {forbids = ["io"]}
    satisfies = [ref.requirement("filter_by_department_and_period")]
    description = "手元にある Team の全データで絞るので DynamoDB のアクセスパターンは増えない。"
}

# ── 束縛 ──────────────────────────────────────────────────────────────

impl.Bind(ref.component("project").operation("create")) {
    code = [impl.symbol("createProject")]
    verified_by = [impl.symbol("createproject::stores_id_name_color_only_when_description_tags_links_empty", file="apps/web/src/lib/features/project/repository.server.test.ts")]
}

impl.Bind(ref.component("project").operation("update")) {
    code = [impl.symbol("updateProject")]
}

impl.Bind(ref.component("project").operation("delete_cascade")) {
    code = [impl.symbol("deleteProject"), impl.symbol("deleteProjects")]
}

impl.Bind(ref.component("project").operation("render_description")) {
    code = [impl.symbol("renderMarkdown"), impl.symbol("SANITIZE_CONFIG")]
}

impl.Bind(ref.component("project").operation("filter_by_period")) {
    code = [impl.symbol("projectIdsInPeriod"), impl.symbol("periodRange")]
}

impl.Bind(ref.invariant("optional_attribute_absent_when_unset")) {
    verified_by = [
        impl.symbol("updateproject::sets_name_color_and_removes_description_tags_links_when_all_detail_empty", file="apps/web/src/lib/features/project/repository.server.test.ts")
        impl.symbol("updateproject::mixes_set_and_remove_per_attribute_description_set_tags_links_remove", file="apps/web/src/lib/features/project/repository.server.test.ts")
        impl.symbol("queryallbyteam::returns_partial_optional_fields_when_only_some_are_present", file="apps/web/src/lib/features/team/query-all.server.test.ts")
        impl.symbol("queryallbyteam::skips_empty_list_attributes_from_result_defense_write_side_uses_remove", file="apps/web/src/lib/features/team/query-all.server.test.ts")
        impl.symbol("project_optional_fields_round_trip_create_full_query_update_remove_query_refs_196", file="apps/web/src/lib/features/team/integration.test.ts")
    ]
}

impl.Bind(ref.invariant("project_markdown_sanitized")) {
    verified_by = [
        impl.symbol("rendermarkdown_xss_protection_bp_b2_owasp::strips_event_handler_attribute_on_allowed_tag", file="apps/web/src/lib/features/project/markdown.test.ts")
        impl.symbol("rendermarkdown_xss_protection_bp_b2_owasp::strips_style_attribute_on_allowed_tag", file="apps/web/src/lib/features/project/markdown.test.ts")
        impl.symbol("rendermarkdown_gfm_features::strips_task_list_input_forbid_tags", file="apps/web/src/lib/features/project/markdown.test.ts")
        impl.symbol("layout_server_ts_load_pr_n4_refs_187::attaches_descriptionhtml_sanitized_markdown_html_to_each_project_when_authenticated", file="apps/web/src/routes/layout.server.test.ts")
    ]
}

ael.Operation(ref.component("project"), "query_by_department") {
    title = "部署に直接属する案件を集める"
    statement = "Team パーティションを begins_with(sk, PRJ#) と departmentId の FilterExpression で読み、 該当案件の sk を返す。 部署の削除で案件を未所属にするために使う。"
    reads = [ref.component("db_package").state("project_items")]
    effects = ["io"]
}

impl.Bind(ref.component("project").operation("query_by_department")) {
    code = [impl.symbol("queryProjectSkByDepartment")]
}
