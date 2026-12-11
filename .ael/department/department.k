import ael
import ael.impl
import ael.ref

# ---------------------------------------------------------------------------
# 部署 (Department)
# ADR 0013 (Team 内のグルーピング用ツリー)、 ADR 0015 (絞り込みの初期値)、 ADR 0016 (案件の部署)
# ---------------------------------------------------------------------------

ael.Invariant("department_tree_acyclic") {
    title = "部署のツリーに循環を作らない"
    category = "consistency"
    statement = "部署の付け替えでは、 自分自身・自分の子孫・存在しない部署を新しい親にできない (サーバー側で必ず拒否する)。 ルート (親なし) への付け替えは許す。"
    rationale = "adjacency list は親ポインタだけなので、 循環を許すとツリーを組めず、 子孫の計算が終わらなくなる。"
    description = "検証は listDepartments で読んだスナップショットで行ってから書くので、 読んでから書くまでの間に別のリクエストが木を変えると (例: 2 つの付け替えが互いを親にする) 理論上は循環が成立しうる。 部署の書き込みは低頻度・少人数なので許容し、 version 楽観ロックは入れていない (assumption.small_internal_user_base)。 descendantIds は既存データが壊れていても止まるよう訪問済みを記録する。"
    scope = [ref.component("department")]
}

ael.Invariant("department_sibling_names_unique") {
    title = "部署名は同じ親の下で一意"
    category = "consistency"
    statement = "作成・改名・付け替えのどれでも、 同じ親 (ルート同士を含む) の下に同じ名前の部署を作らない。 改名と付け替えでは自分自身は比べない。"
    rationale = "Team 全体で一意は厳しすぎ (別の本部に同名の課がありうる)、 無制約だと紛らわしい。"
    scope = [ref.component("department")]
}

ael.Invariant("department_delete_reparents") {
    title = "部署を消しても人と案件は消えない"
    category = "consistency"
    statement = "部署を削除すると、 子部署と所属メンバーは削除した部署の親へ繰り上げ (ルートの削除なら子部署は新しいルート、 メンバーは未所属)、 直接属する案件は未所属にし (departmentId を REMOVE)、 最後に本体を消す。 これらを 1 回の TransactWriteItems で行い、 100 項目を超えたら何もしない。 対象がすでになければ何もしない。"
    rationale = "部署はグルーピングにすぎず、 配下のメンバーは独立した実体 (Resource / Project の削除で Assignment を cascade で消すのとは意図的に逆)。 案件の部署は「どの部署が受注したか」という事実なので、 親へ移すと事実を書き換えてしまう。"
    description = "人が黙って上の部署へ移るので、 確認ダイアログで子部署・メンバー・案件の件数と「案件は消えず、 あとで別の部署に紐づけられる」ことを伝える。 Assignment は部署を参照しないので関係しない。"
    scope = [ref.component("department")]
}

ael.Operation(ref.component("department"), "create") {
    title = "部署を作る"
    statement = "Team の全部署を読んで親の存在と兄弟名の一意を確かめ、 sk = DEPT#{ULID} を attribute_not_exists(sk) を条件に PutItem する。 ルートなら parentId を書かない。"
    reads = [ref.component("db_package").state("department_items")]
    writes = [ref.component("db_package").state("department_items")]
    effects = ["io"]
    errors = {
        parentNotFound = "親の部署がない。"
        nameConflict = "同じ親の下に同じ名前の部署がある。"
    }
    preserves = [ref.invariant("department_sibling_names_unique"), ref.invariant("optional_attribute_absent_when_unset")]
}

ael.Operation(ref.component("department"), "move") {
    title = "部署を付け替える"
    statement = "Team の全部署を読んで、 対象と新しい親の存在、 循環、 兄弟名を確かめてから、 parentId を SET (ルートにするなら REMOVE) する (attribute_exists(sk))。"
    reads = [ref.component("db_package").state("department_items")]
    writes = [ref.component("db_package").state("department_items")]
    effects = ["io"]
    errors = {
        notFound = "対象の部署がない。"
        parentNotFound = "新しい親の部署がない。"
        cycle = "自分自身か子孫を親にしようとした。"
        nameConflict = "新しい親の下に同じ名前の部署がある。"
    }
    preserves = [ref.invariant("department_tree_acyclic"), ref.invariant("department_sibling_names_unique")]
    description = "DepartmentTreeError は form action が 400 にする。"
}

ael.Operation(ref.component("department"), "rename") {
    title = "部署名を変える"
    statement = "対象の存在と兄弟名の一意 (自分自身は除く) を確かめてから name だけを SET する (attribute_exists(sk))。 メンバーと案件は departmentId (id) で参照するので書き換えない。"
    reads = [ref.component("db_package").state("department_items")]
    writes = [ref.component("db_package").state("department_items")]
    effects = ["io"]
    errors = {
        notFound = "対象の部署がない。"
        nameConflict = "同じ親の下に同じ名前の部署がある。"
    }
    preserves = [ref.invariant("department_sibling_names_unique")]
}

ael.Operation(ref.component("department"), "delete_reparent") {
    title = "部署を消す (繰り上げ)"
    statement = "子部署、 所属メンバー (begins_with(sk, RES#) + departmentId で絞る)、 直接属する案件 (begins_with(sk, PRJ#) + departmentId) を集め、 繰り上げ・未所属化・本体の削除 (attribute_exists(sk)) を 1 回の TransactWriteItems で行う。"
    reads = [
        ref.component("db_package").state("department_items")
        ref.component("db_package").state("resource_items")
        ref.component("db_package").state("project_items")
    ]
    writes = [
        ref.component("db_package").state("department_items")
        ref.component("db_package").state("resource_items")
        ref.component("db_package").state("project_items")
    ]
    calls = [
        ref.component("resource").operation("query_by_department")
        ref.component("project").operation("query_by_department")
    ]
    effects = ["io"]
    errors = {
        department_delete_limit = "子部署 + メンバー + 案件 + 本体が 100 項目を超えた。 何もしない。"
    }
    preserves = [ref.invariant("department_delete_reparents")]
}

ael.Operation(ref.component("department"), "filter_ids") {
    title = "部署で絞り込む"
    statement = "選んだ部署とその子孫に属する id を返す。 特別な値として「すべて」(__all__) と「未所属」(__unassigned__) を持つ。 URL に部署の指定がないときの初期値は、 ログインユーザーとメールアドレスで照合したメンバーの部署 (未所属なら「未所属」、 照合できなければ「すべて」)。"
    effects = {forbids = ["io"]}
    satisfies = [ref.requirement("filter_by_department_and_period")]
    description = "子孫の計算はメモリ上で O(ツリーの大きさ)。 URL にキーがない状態は「初期値」を意味するので、 「すべて」は __all__ を URL に書いて表す。"
}

# ── 束縛 ──────────────────────────────────────────────────────────────

impl.Bind(ref.component("department").operation("create")) {
    code = [impl.symbol("createDepartment"), impl.symbol("DepartmentTreeError")]
    verified_by = [
        impl.symbol("createdepartment_adr_0013_240_validation::departmenttreeerror_parentnotfound_put", file="apps/web/src/lib/features/department/repository.server.test.ts")
        impl.symbol("createdepartment_adr_0013_240_validation::departmenttreeerror_nameconflict_put", file="apps/web/src/lib/features/department/repository.server.test.ts")
    ]
}

impl.Bind(ref.component("department").operation("move")) {
    code = [impl.symbol("moveDepartment"), impl.symbol("wouldCreateCycle")]
    verified_by = [
        impl.symbol("movedepartment_adr_0013_240::set_parentid_attribute_exists", file="apps/web/src/lib/features/department/repository.server.test.ts")
        impl.symbol("movedepartment_adr_0013_240::newparentid_null_remove_parentid", file="apps/web/src/lib/features/department/repository.server.test.ts")
    ]
}

impl.Bind(ref.component("department").operation("rename")) {
    code = [impl.symbol("renameDepartment")]
    verified_by = [impl.symbol("renamedepartment_250::nameconflict", file="apps/web/src/lib/features/department/repository.server.test.ts")]
}

impl.Bind(ref.component("department").operation("delete_reparent")) {
    code = [impl.symbol("deleteDepartment")]
}

impl.Bind(ref.component("department").operation("filter_ids")) {
    code = [impl.symbol("idsForDepartmentFilter"), impl.symbol("descendantIds"), impl.symbol("defaultDepartmentFilter")]
    verified_by = [
        impl.symbol("idsfordepartmentfilter_242::departmentid_resource", file="apps/web/src/lib/features/department/tree.test.ts")
        impl.symbol("descendantids::returns_all_descendants_not_including_self", file="apps/web/src/lib/features/department/tree.test.ts")
        impl.file("apps/web/src/lib/features/department/default-filter.test.ts")
    ]
}

impl.Bind(ref.invariant("department_tree_acyclic")) {
    verified_by = [
        impl.symbol("wouldcreatecycle::rejects_moving_a_node_under_itself", file="apps/web/src/lib/features/department/tree.test.ts")
        impl.symbol("wouldcreatecycle::rejects_moving_a_node_under_its_own_descendant", file="apps/web/src/lib/features/department/tree.test.ts")
        impl.symbol("movedepartment_action_240::departmenttreeerror_cycle_fail_400_errors_parentid", file="apps/web/src/lib/features/department/actions.server.test.ts")
    ]
}

impl.Bind(ref.invariant("department_sibling_names_unique")) {
    verified_by = [
        impl.symbol("siblingnameconflict::true_when_a_sibling_under_the_same_parent_already_has_the_name", file="apps/web/src/lib/features/department/tree.test.ts")
        impl.symbol("siblingnameconflict::false_when_the_conflicting_node_is_excluded_self_rename_move", file="apps/web/src/lib/features/department/tree.test.ts")
        impl.symbol("siblingnameconflict::scopes_by_parent", file="apps/web/src/lib/features/department/tree.test.ts")
        impl.symbol("movedepartment_adr_0013_240::nameconflict", file="apps/web/src/lib/features/department/repository.server.test.ts")
    ]
}

impl.Bind(ref.invariant("department_delete_reparents")) {
    verified_by = [
        impl.symbol("deletedepartment_adr_0013_241_reparent::remove_parentid_resource_remove_departmentid", file="apps/web/src/lib/features/department/repository.server.test.ts")
        impl.symbol("deletedepartment_adr_0013_241_reparent::adr_0016_remove_departmentid", file="apps/web/src/lib/features/department/repository.server.test.ts")
        impl.symbol("deletedepartment_adr_0013_241_reparent::transactwriteitems_100_throw", file="apps/web/src/lib/features/department/repository.server.test.ts")
        impl.symbol("deletedepartment_adr_0013_241_reparent::no_op_transactwrite_idempotent", file="apps/web/src/lib/features/department/repository.server.test.ts")
    ]
}
