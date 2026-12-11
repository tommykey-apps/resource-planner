import ael
import ael.impl
import ael.ref

# ---------------------------------------------------------------------------
# メンバー (Resource)
# ADR 0006 (cascade delete)、 ADR 0015 (メールアドレスでログインユーザーと結び付ける)
# ---------------------------------------------------------------------------

ael.Invariant("cascade_delete_related_assignments") {
    title = "Resource / Project を消すと関連アサインも原子的に消える"
    category = "consistency"
    statement = "Resource か Project を削除するときは、 本体と resourceId / projectId が一致する全 Assignment を 1 回の TransactWriteItems で消す。 合わせて 100 項目を超えるなら何も消さずに例外を投げる。"
    rationale = "DynamoDB に FK 制約はない。 本体だけ消すと、 画面に出ないゴミの Assignment が残り続ける。 全部消えるか何も消えないかのどちらかにする。"
    description = "削除中に別の人が同じ Resource / Project の Assignment を足すと、 それは見落とされて残る (ConditionCheck を使っていない)。 社内の規模では実害が小さいとして許容している。 一括削除 (deleteResources / deleteProjects) は 1 件ずつこの原子的な削除を呼び、 失敗した id を返す (全体を 1 トランザクションにはしない)。"
    scope = [ref.component("resource"), ref.component("project")]
}

ael.Invariant("resource_email_unique_in_team") {
    title = "メンバーのメールアドレスはチーム内で一意・小文字"
    category = "consistency"
    statement = "Resource の email は必須で、 前後の空白を除いて小文字にして保存し (Auth.js の defaultNormalizer と同じ)、 同じ Team の別の Resource と重複しない。"
    rationale = "ログインユーザー (User) と Resource をメールアドレスで照合し、 部署の絞り込みの初期値を決める (decision.adr_0015_link_user_and_member_by_email)。 正規化が Auth.js とずれると照合できない。"
    description = "重複の確認は書き込みの前に Team のメンバーを Query して読む。 同時に 2 人が同じアドレスで登録する競合は防げない (assumption.small_internal_user_base)。 ログインしない人には届かない仮のアドレス (*@example.invalid、 RFC 2606) を入れる。 長さの上限は 254 字 (RFC 5321)。"
    scope = [ref.component("resource")]
}

ael.Operation(ref.component("resource"), "create") {
    title = "メンバーを作る"
    statement = "メールアドレスの重複を確かめてから、 sk = RES#{ULID} の項目を attribute_not_exists(sk) を条件に PutItem する。 未所属なら departmentId 属性を書かない。"
    reads = [ref.component("db_package").state("resource_items")]
    writes = [ref.component("db_package").state("resource_items")]
    effects = ["io"]
    errors = {
        ResourceEmailConflictError = "同じ Team の別のメンバーが同じアドレスを使っている。 何も書かない。 form action は 400 の emailConflict にする。"
    }
    preserves = [ref.invariant("resource_email_unique_in_team"), ref.invariant("tenant_partition_from_session")]
}

ael.Operation(ref.component("resource"), "update") {
    title = "メンバーを変える"
    statement = "自分以外との重複を確かめてから UpdateItem (attribute_exists(sk))。 departmentId は指定があれば SET、 なければ REMOVE (未所属)。"
    reads = [ref.component("db_package").state("resource_items")]
    writes = [ref.component("db_package").state("resource_items")]
    effects = ["io"]
    errors = {
        ResourceEmailConflictError = "自分以外のメンバーが同じアドレスを使っている。"
    }
    preserves = [ref.invariant("resource_email_unique_in_team"), ref.invariant("optional_attribute_absent_when_unset")]
}

ael.Operation(ref.component("resource"), "delete_cascade") {
    title = "メンバーを消す (関連アサインごと)"
    statement = "resourceId が一致する Assignment の sk を集め、 本体と合わせて 1 回の TransactWriteItems で消す。"
    calls = [ref.component("assignment").operation("query_related")]
    reads = [ref.component("db_package").state("assignment_items")]
    writes = [ref.component("db_package").state("resource_items"), ref.component("db_package").state("assignment_items")]
    effects = ["io"]
    errors = {
        cascade_limit = "本体 + 関連 Assignment が 100 項目を超えた。 何も消さない。 先に Assignment を減らす必要がある。"
    }
    preserves = [ref.invariant("cascade_delete_related_assignments")]
    description = "画面は各行に関連アサインの件数を出し、 確認ダイアログで「関連 N 件のアサインも消える。 取り消せない」と伝える。"
}

ael.Operation(ref.component("resource"), "move_to_department") {
    title = "選んだメンバーの所属部署をまとめて変える"
    statement = "1 回の TransactWriteItems で全員の departmentId を SET (未所属なら REMOVE) し、 1 人でも存在しなければ (attribute_exists) 全体を取り消す。"
    writes = [ref.component("db_package").state("resource_items")]
    effects = ["io"]
    errors = {
        BulkTargetMissingError = "対象に存在しないメンバーが混ざっていた (他の人が先に消した等)。 誰も変わっていない。 action は 409 にする。"
        bulk_limit = "100 人を超えた。 書き込まない。"
    }
}

# ── 束縛 ──────────────────────────────────────────────────────────────

impl.Bind(ref.component("resource").operation("create")) {
    code = [impl.symbol("createResource"), impl.symbol("assertEmailUnused"), impl.symbol("ResourceEmailConflictError")]
}

impl.Bind(ref.component("resource").operation("update")) {
    code = [impl.symbol("updateResource")]
    verified_by = [impl.symbol("updateresource_239_departmentid_set_remove::departmentid_set_name_email_remove_departmentid", file="apps/web/src/lib/features/resource/repository.server.test.ts")]
}

impl.Bind(ref.component("resource").operation("delete_cascade")) {
    code = [impl.symbol("deleteResource"), impl.symbol("deleteResources")]
}

impl.Bind(ref.component("resource").operation("move_to_department")) {
    code = [impl.symbol("moveResourcesToDepartment"), impl.symbol("BulkTargetMissingError")]
    verified_by = [
        impl.symbol("moveresourcestodepartment::bulktargetmissingerror", file="apps/web/src/lib/features/resource/repository.server.test.ts")
        impl.symbol("moveresourcestodepartment::100_throw_transactwriteitems", file="apps/web/src/lib/features/resource/repository.server.test.ts")
    ]
}

impl.Bind(ref.invariant("cascade_delete_related_assignments")) {
    verified_by = [
        impl.symbol("deleteresource_cascade::queries_related_assignments_then_transact_deletes_resource_assignments_atomically", file="apps/web/src/lib/features/resource/repository.server.test.ts")
        impl.symbol("deleteresource_cascade::throws_when_cascade_exceeds_100_items", file="apps/web/src/lib/features/resource/repository.server.test.ts")
        impl.symbol("deleteproject_cascade::queries_by_projectid_then_transact_deletes_project_assignments_atomically", file="apps/web/src/lib/features/project/repository.server.test.ts")
        impl.symbol("deleteproject_cascade::throws_when_cascade_exceeds_100_items", file="apps/web/src/lib/features/project/repository.server.test.ts")
        impl.symbol("cascade_delete_removes_resource_related_assignments_atomically", file="apps/web/src/lib/features/team/integration.test.ts")
    ]
}

impl.Bind(ref.invariant("resource_email_unique_in_team")) {
    verified_by = [
        impl.symbol("createresource::throws_resourceemailconflicterror_and_writes_nothing_when_another_member_uses_the_email", file="apps/web/src/lib/features/resource/repository.server.test.ts")
        impl.symbol("updateresource_239_departmentid_set_remove::keeps_the_member_own_email_the_match_is_the_member_itself", file="apps/web/src/lib/features/resource/repository.server.test.ts")
        impl.symbol("resourcecreateschema::normalizes_email_like_auth_js_does_trim_lowercase_so_login_can_match_it", file="apps/web/src/lib/features/resource/schema.test.ts")
    ]
}

ael.Operation(ref.component("resource"), "query_by_department") {
    title = "部署に属するメンバーを集める"
    statement = "Team パーティションを begins_with(sk, RES#) と departmentId の FilterExpression で読み、 該当メンバーの sk を返す。 部署の削除 (繰り上げ) が使う。"
    reads = [ref.component("db_package").state("resource_items")]
    effects = ["io"]
}

impl.Bind(ref.component("resource").operation("query_by_department")) {
    code = [impl.symbol("queryResourceSkByDepartment"), impl.symbol("TRANSACT_MAX_ITEMS")]
}
