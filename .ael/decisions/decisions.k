import ael
import ael.ref

# ---------------------------------------------------------------------------
# 設計判断 (旧 docs/adr/ の ADR 0001〜0016 と、 その後の 0017)
#
# id に ADR の番号を残しているので、 コードのコメントにある 「ADR 0012」 などはそのまま
# ここの adr_0012_* を指す。 新しい判断は番号を続けて ael.Decision を足す。
# 却下した案は rejected_alternatives に、 理由と一緒に残す (同じ案の再提案を防ぐ)。
# ---------------------------------------------------------------------------

ael.Decision("adr_0001_typescript_types_as_api_spec") {
    title = "ADR 0001: API 仕様の正本は TypeScript 型と Zod"
    statement = "API の仕様は packages/db の TypeScript 型と、 実行時の検証も兼ねる Zod schema を正本とし、 OpenAPI は書かない。"
    rationale = "API はすべて同じリポジトリの SvelteKit が呼ぶ内部 RPC (form action と少数の +server.ts) で、 外部の消費者がいない。 OpenAPI を書いても読む人がおらず、 型と食い違っていく。 型と schema ならコンパイラとテストが食い違いを止める。"
    description = "2026-05-08 採用。 振る舞い・境界・判断の記録は .ael/ に置く (ADR 0017。 当初は docs/use-cases.md、 docs/adr/、 docs/db/ の手書き文書だった)。 構成図 docs/architecture.drawio と tbls の生成物 docs/db/schema/ は引き続き使う。"
    governs = [ref.component("db_package"), ref.component("features"), ref.interface("assignment_patch_api")]
    motivated_by = [ref.constraint("typescript_single_language")]
    rejected_alternatives = {
        openapi = "内部 RPC と意味が噛み合わず、 形だけ書いても消費者がいない。"
        jsdoc_typedoc = "生成した文書を読む文化が小さなチームでは根付きにくい。 型そのものを読ませる方が直接的。"
    }
}

ael.Decision("adr_0002_id_generation_with_ulid") {
    title = "ADR 0002: id は ULID"
    statement = "すべての entity の id を ulid パッケージの ULID で作り、 shared/db/id.ts の newId() から repository が呼ぶ。"
    rationale = "作成時刻の順に並ぶので、 DynamoDB の SK やログを見たときに追いやすい。 調整なしに衝突せず、 26 文字で URL にもそのまま使える。"
    description = "2026-05-08 採用。"
    governs = [ref.component("shared_db"), ref.interface("single_table_keys")]
    rejected_alternatives = {
        uuid_v4 = "時刻順に並ばず、 調査のときに不便。"
        nanoid = "短いが時刻の情報がない。"
        counter_item = "マルチテナントで counter の項目がボトルネックになり、 強い整合性の読み込みも要る。 複雑さに見合わない。"
    }
}

ael.Decision("adr_0004_end_date_exclusive_with_form_transform") {
    title = "ADR 0004: 終了日は排他的な半開区間で保存する"
    statement = "Assignment の終了日は endDateExclusive (半開区間 [start, end)) で保存し、 フォームの「終了日 (含む)」からの +1 日の変換は Zod の transform 1 か所だけで行う。"
    rationale = "隣り合う期間が重ならず、 日数は end - start で求まり、 iCalendar や多くのライブラリと同じ向きになる。 利用者には「〜日まで (含む)」の方が自然なので、 画面の表示だけ inclusive にし、 変換を 1 か所に閉じ込める。"
    description = "2026-05-08 採用。 ADR 0003 (inclusive で保存し、 タイムラインの境界で ±1 日する) を置き換えた。 型でも区別する: フォームの入力は z.input (endDate)、 変換後と保存は z.output / Assignment (endDateExclusive)。 endDate を endDateExclusive に渡すとコンパイルが通らない。 ResourceTimeline には exclusive のまま型変換だけで渡す。"
    aliases = ["adr_0003_end_date_inclusive_storage"]
    governs = [
        ref.invariant("half_open_assignment_interval")
        ref.component("assignment").operation("create")
        ref.component("assignment").operation("update")
        ref.component("db_package").state("assignment_items")
    ]
    rejected_alternatives = {
        inclusive_everywhere = "ADR 0003 の案。 隣り合う期間が 1 日重なり、 境界で ±1 日の変換が要り、 業界の標準と逆向きになる。"
        exclusive_in_form = "画面も「解放日」にすれば変換は要らないが、 日本語の用語として馴染まない。"
        duration_model = "startDate + 日数で持つと、 「5 月末までに終わるもの」を毎回計算することになる。"
    }
}

ael.Decision("adr_0005_assignment_drag_resize_transport") {
    title = "ADR 0005: ドラッグとリサイズは JSON API と楽観的 UI"
    statement = "タイムラインのドラッグとリサイズは +server.ts の PATCH /api/assignments/[id] を fetch で呼び、 画面には先に反映して、 失敗したら元に戻してトーストで知らせる。"
    rationale = "ドラッグは画面遷移を伴わない細かい操作で、 ResourceTimeline の onMove / onResize から JSON で呼ぶのが自然。 先に反映すると操作が軽く感じられ、 失敗は元に戻すだけで済む。"
    description = "2026-05-08 採用。 当初は last-write-wins だったが、 ADR 0012 で version による楽観ロックと 409 の扱いに改めた。 トーストは svelte-sonner (layout に Toaster を 1 つ置く)。"
    governs = [ref.interface("assignment_patch_api"), ref.component("assignment").operation("patch_from_timeline"), ref.component("web_routes").operation("patch_assignment")]
    rejected_alternatives = {
        form_action = "form data の組み立てが面倒で、 ドラッグの callback の中で form を作るのが不自然。"
        websocket_ot = "実装の負担が大きい。 複数人の同時編集の同期が要件になったら別の判断で扱う。"
    }
}

ael.Decision("adr_0006_cascade_delete_strategy") {
    title = "ADR 0006: メンバーと案件の削除はアサインを原子的に消す"
    statement = "Resource / Project を削除するときは、 関連する Assignment を Query で集め、 本体と一緒に 1 回の TransactWriteItems で消す。 100 項目を超えたら何もせずにエラーにする。"
    rationale = "参照先のない Assignment を残すと、 見えないゴミがデータの質を落としていく。 原子的に消せば途中で失敗しても中途半端な状態が残らない。 社内ツールでは「まず消させて」という要望が強く、 削除を禁止すると窮屈。"
    description = "2026-05-08 採用。 画面では各行に関連のアサイン件数を出し、 確認ダイアログで「関連 N 件のアサインも消える」ことを伝える。 部署の削除はこれと逆に、 配下を消さずに繰り上げる (ADR 0013)。"
    governs = [
        ref.invariant("cascade_delete_related_assignments")
        ref.component("resource").operation("delete_cascade")
        ref.component("project").operation("delete_cascade")
    ]
    motivated_by = [ref.constraint("transact_write_items_limit")]
    assumes = [ref.assumption("small_internal_user_base")]
    rejected_alternatives = {
        block_delete = "安全だが、 先にアサインを全部消させるのは窮屈。"
        allow_orphans = "見えないゴミが増え、 データの質が落ちていく。"
        batch_write_fallback = "100 項目を超えた分を BatchWriteItem で分けると原子性を失い、 途中で止まったときの回復が面倒。 現実に超えるようになったら別の判断で扱う。"
        soft_delete = "復元できるが、 要件に対して過剰で、 保存量も増える。"
    }
}

ael.Decision("adr_0007_tdd_with_vitest_and_playwright") {
    title = "ADR 0007: Vitest と Playwright で TDD"
    statement = "赤 → 緑 → リファクタの順で開発し、 単体と結合 (DynamoDB Local) は Vitest、 Svelte の部品は Vitest + Testing Library (jsdom)、 画面を通した確認は Playwright で書く。"
    rationale = "移行や改修で何が壊れたかを、 その場で分かるようにする。 SvelteKit と Vite の環境では Vitest が標準で、 Vite の設定をそのまま使える。"
    description = "2026-05-09 採用。 Vitest の設定は vite.config.ts の test に置き、 既定の環境は node、 部品のテストだけファイル先頭の指示で jsdom にする。 名前の規約は *.test.ts (単体・結合)、 *.svelte.test.ts (部品)、 tests/e2e/specs/**/*.spec.ts (E2E)。 +page.svelte は load と form action を通さないと現実的に動かないので、 部品のテストではなく E2E で確かめる (#185)。 Claude Code の hook が、 テストを stage せずに src を編集しようとすると確認を求める。 .ael の verified_by に束縛したテストを変えると ael lock が要る (ADR 0017)。"
    governs = [ref.component("web"), ref.component("db_package"), ref.component("ses_bounce")]
    rejected_alternatives = {
        jest = "SvelteKit + Vite では Vitest が事実上の標準で、 ESM と Svelte 5 への対応も先行している。"
        node_test = "assertion と mock の力で Vitest に劣る。"
        cypress = "Playwright は WebKit と Firefox も同じ API で扱え、 OAuth のコールバックも安定している。"
        separate_vitest_config = "設定が重複する。 vite.config.ts に併設するのが Vitest の推奨。"
        tests_after_migration = "移行で何が壊れたか分からない危険を受け入れられない。"
    }
}

ael.Decision("adr_0008_auth_migration_clerk_to_authjs") {
    title = "ADR 0008: 認証は Auth.js と Email Magic Link"
    statement = "Clerk をやめ、 Auth.js (@auth/sveltekit) の Email Magic Link でログインさせ、 callbacks.signIn で許可ドメインに制限する。 本番のメールは SES SDK で送る。"
    rationale = "Magic Link なら Azure の管理権限なしに、 会社のメールアドレスとドメイン制限だけで社内認証の要件を満たせる。 Auth.js は provider の追加が設定 1 行なので、 将来 Microsoft Entra ID を足せば SSO を並行して使える (#68)。 DynamoDB adapter が既存のテーブルに GSI1 を足すだけで使える。"
    description = "2026-05-09 採用。 SES のドメイン ID (tommykeyapp.com) と DKIM は Terraform で管理する。 AUTH_SECRET は SSM の SecureString に手で入れ、 起動時に読む。 初回ログインで team_default に自動参加させる (events.signIn)。 SMTP の認証情報は持たない。"
    governs = [
        ref.component("auth")
        ref.invariant("sign_in_gate_fail_closed")
        ref.component("auth").operation("send_magic_link")
        ref.component("auth").config("auth_secret")
        ref.component("db_package").state("authjs_records")
    ]
    motivated_by = [ref.requirement("sign_in_with_company_email")]
    rejected_alternatives = {
        keep_clerk = "Microsoft のソーシャルログインを本番化するには Azure の管理権限が要り、 取れない。"
        auth0 = "Auth.js と機能が重なり、 セルフホストできず、 同じ OAuth の設定も要る。"
        cognito = "Magic Link は別に作る必要があり、 UI が古く、 SvelteKit との統合も後付けになる。"
        entra_external_tenant = "個人アカウントでの利用は社内ポリシーに反する。"
    }
}

ael.Decision("adr_0009_org_to_team_redesign") {
    title = "ADR 0009: テナントは自前の Team"
    statement = "Clerk の Organization をやめ、 自前の Team と TeamMembership を同じテーブルに持つ。 アプリのデータは pk = TEAM#{teamId} に置き、 GSI1 を Auth.js の 2 用途とユーザーの所属 Team 一覧で兼用する。"
    rationale = "認証基盤を替えてもテナントの境界が変わらないよう、 テナントのモデルを自分で持つ。 pk で Team を分ければ、 server 側で pk を組み立てる限りクロステナントの混入が起きない。"
    description = "2026-05-09 採用。 初めは team_default の 1 つだけで運用し、 session の teamId もそれに固定する。 複数の Team に必要な部品 (addMembership、 getUserTeamIds、 getOrCreateDefaultTeam) は実装済み。"
    governs = [
        ref.component("team")
        ref.invariant("tenant_partition_from_session")
        ref.interface("single_table_keys")
        ref.component("db_package").state("gsi1")
        ref.component("db_package").state("team_items")
    ]
    motivated_by = [ref.requirement("plan_assignments_per_team")]
    rejected_alternatives = {
        keep_clerk_org_id = "接頭辞を TEAM# に変えるだけでは Clerk から離れられない。"
        org_team_workspace_hierarchy = "社内 1 組織の想定では 3 階層は過剰。"
        team_in_url = "/t/{teamId}/... にすると layout が深くなり、 初めの 1 Team には見合わない。"
        postgresql = "Single Table Design を捨てる大改修で、 コストに見合わない。"
    }
}

ael.Decision("adr_0010_project_metadata") {
    title = "ADR 0010: 案件の詳細は同じ項目の属性に持つ"
    statement = "案件の説明 (Markdown、 1 万字まで)、 タグ (List、 20 件まで)、 リンク (List of Map、 10 件まで) を PRJ# の項目の任意属性として持ち、 未設定は属性ごと REMOVE する。 説明は SSR で HTML にしてから渡す。"
    rationale = "読み込みが 1 回で済み、 SSR で Markdown を描画する作りと合う。 空の値を保存しないことで、 読む側は「属性がない = 未設定」だけを扱えばよくなる。"
    description = "2026-05-13 採用。 タグは String Set ではなく List で持つ (空の Set を保存できず、 入力順も保てないため)。 XSS は 2 段で防ぐ: marked + isomorphic-dompurify で許可したタグと http(s)/mailto の URL だけ残し (SAFE_FOR_TEMPLATES は使わない。 CVE-2025-26791)、 CSP の nonce で inline script を止める。 項目が 80KB を超えそうになったら別の項目に分けることを再検討する。"
    governs = [
        ref.invariant("optional_attribute_absent_when_unset")
        ref.invariant("project_markdown_sanitized")
        ref.component("project").operation("render_description")
        ref.component("db_package").state("project_items")
    ]
    rejected_alternatives = {
        separate_detail_item = "PRJDETAIL#{id} に分けると読み込みが 2 段になり、 SSR の描画と合わない。"
        string_set_tags = "空の Set を保存できず、 REMOVE の意味が崩れる。"
        mdx = "標準の Markdown から外れる学習コストが、 得られる機能より大きい。"
        raw_dompurify = "SSR には window がなく動かない。 isomorphic-dompurify を使う。"
    }
}

ael.Assumption("no_driver_for_better_auth_migration") {
    title = "Better Auth へ移る理由がまだない"
    statement = "Auth.js は保守が続いており、 Better Auth にしかない機能を必要とする要件もなく、 DynamoDB を主な保存先にできる Better Auth の adapter もない。"
    if_broken = "次のどれかが起きたら ADR 0011 を見直す: Auth.js の EOL が告知される、 passkey / 2FA / OIDC の SSO / マルチテナントのロール管理が必須になる、 Single Table Design を別の理由で作り直す、 Aurora Serverless v2 / DSQL を社内で採用済みになる、 本番で使える DynamoDB adapter が出る。 何も起きなくても 2026-11-26 に見直す。"
}

ael.Decision("adr_0011_defer_better_auth_migration") {
    title = "ADR 0011: Better Auth への移行は保留"
    statement = "認証は Auth.js のまま据え置き、 Better Auth への移行は再評価の条件が起きるまで行わない。"
    rationale = "Better Auth は DynamoDB を主な保存先にすることに公式に向いておらず (better-auth#113)、 本当の移行コストは Auth.js → Better Auth ではなく DynamoDB → Aurora になる。 そこまでの投資を正当化する理由が今はない。"
    description = "2026-05-26 採用 (#207)。 再評価の条件は assumption.no_driver_for_better_auth_migration にまとめた。"
    governs = [ref.component("auth"), ref.component("db_package").state("authjs_records")]
    assumes = [ref.assumption("no_driver_for_better_auth_migration")]
    rejected_alternatives = {
        better_auth_with_aurora = "長期的には最も筋が通るが、 Single Table Design を一部捨てる大改修で、 Aurora の費用・移行・二重運用を正当化する理由がない。"
        better_auth_custom_dynamodb_adapter = "公式もコミュニティも主な保存先には不適と結論しており、 フレームワークと戦う保守を抱える価値がない。"
        dual_database = "保存先が 1 つである利点 (ADR 0009) を打ち消す。"
    }
}

ael.Decision("adr_0012_assignment_stable_key_and_optimistic_locking") {
    title = "ADR 0012: アサインは安定キーと version の楽観ロック"
    statement = "Assignment の SK を ASN#{id} の安定キーにし (startDate は普通の属性)、 version 属性を条件にした書き込みで楽観ロックする。 クライアントは同じアサインへの PATCH を最新の 1 件だけ残して直列にする。"
    rationale = "SK に startDate があると、 日付の変更が削除 + 作成の 2 項目の書き込みになり、 同時編集でレースが起きる。 安定キーなら 1 回の条件付き PutItem で済み、 version を載せれば他人の変更を黙って上書きせず 409 で知らせられる。"
    description = "2026-05-28 採用。 移行は packages/db/migrations/migrate-assignment-keys.mjs (前後どちらにも冪等、 実行前にオンデマンドバックアップ)。 prevStartDate は廃止し expectedVersion に置き換えた。 自分の連続操作が自分の前の書き込みと競合する自己 409 は、 AbortController で前の PATCH を取り消して防ぐ。"
    governs = [
        ref.invariant("assignment_optimistic_lock")
        ref.interface("assignment_patch_api")
        ref.component("assignment").operation("update")
        ref.component("assignment").operation("patch_from_timeline")
        ref.component("db_package").state("assignment_items")
        ref.component("db_migrations").operation("migrate_assignment_keys")
    ]
    rejected_alternatives = {
        last_write_wins = "実装は最小だが、 複数人の同時編集で他人の変更を黙って上書きする。"
        relax_conditions_keep_startdate_sk = "2 項目に分かれる書き換えの脆さが残り、 version も載せにくい。"
        streams_websocket = "競合の検出ではなく即時同期の話で、 別の範囲。 今回は検出・通知・手動の再読み込みに留める。"
    }
}

ael.Decision("adr_0013_department_grouping_tree") {
    title = "ADR 0013: 部署は Team の中のグルーピング用ツリー"
    statement = "部署を Team のパーティションの DEPT# 項目として、 親 ID を持つ adjacency list のツリーで表す。 隔離の境界にはせず、 削除は配下の子部署とメンバーを親へ繰り上げる。"
    rationale = "部署は表示と集計のためのグルーピングで、 部署をまたいだ一覧が必要なので Team と同じ隔離は過剰。 組織の規模なら木全体を 1 回の Query で読んでメモリで組めば十分速い。 人は部署がなくなっても組織のどこかに属するので、 消さずに繰り上げる。"
    description = "2026-05-29 採用 (#240 / #241 / #250)。 メンバーは木の任意のノードに属してよく (葉に限らない)、 未所属も有効。 ルートは複数あってよい。 名前の一意は同じ親の下だけ。 検証は読んでから書くので競合の窓がある (TOCTOU) が、 書き込みの頻度と人数から受け入れる (tradeoff.read_then_write_validation_vs_locking)。"
    governs = [
        ref.component("department")
        ref.invariant("department_tree_acyclic")
        ref.invariant("department_sibling_names_unique")
        ref.invariant("department_delete_reparents")
        ref.component("db_package").state("department_items")
    ]
    assumes = [ref.assumption("small_internal_user_base")]
    rejected_alternatives = {
        department_as_team = "隔離と権限が過剰で、 部署をまたいだ集計や表示が難しくなる。"
        materialized_path_or_closure_table = "任意の部分木の Query には強いが、 組織の規模では過剰で、 付け替えのたびに path の再計算が重い。 大きくなったら再検討する。"
        block_delete_when_not_empty = "安全だが「先に空にして」が煩雑。 繰り上げの方が使いやすい。"
        leaf_only_membership = "「本部直属の部長」を表せず、 再編が窮屈になる。"
    }
}

ael.Decision("adr_0014_lambda_web_functions") {
    title = "ADR 0014: Lambda Web Functions と CloudFront の OAC"
    statement = "アプリを Lambda Web Function (nodejs24.x、 arm64) で動かし、 CloudFront から OAC (SigV4) で直接呼ぶ。 API Gateway、 ECR、 Dockerfile、 Lambda Web Adapter はやめる。"
    rationale = "Web Functions は HTTP サーバーをそのまま動かせるので、 コンテナとアダプタと API Gateway の部品を減らせる。 OAC なら関数の endpoint に CloudFront 経由でしか届かない。"
    description = "2026-11-03 採用。 関数本体・revision・endpoint・resource policy は、 aws provider に aws_lambdaweb_* が出るまで CD の aws lambda-web deploy が作り、 それ以外 (コード置き場の S3、 ログ群、 OAC、 設定値) は Terraform が持つ。 移行で分かった制約: jsdom を 26.1.0 に固定 (constraint.lambda_node_cannot_require_esm)、 OAC の always-amz-auth のため aws provider v6、 Web Function は AWS_LAMBDA_FUNCTION_NAME / LAMBDA_TASK_ROOT を設定しないので detectLambda に判定を追加、 CLI がシンボリックリンクとドットで始まるディレクトリを zip に入れないので node-linker=hoisted、 古い S3 の版を消すと revision が Failed になるのでコード置き場に lifecycle 規則を付けない、 revision が Active でもサーバーの起動は保証されないので CD で署名付きの疎通確認をする。"
    governs = [
        ref.component("web_function_runtime")
        ref.component("web_function_runtime").operation("start_server")
        ref.component("web_function_runtime").config("execution_environment")
        ref.component("shared_db").operation("build_client_config")
    ]
    motivated_by = [ref.constraint("lambda_node_cannot_require_esm")]
    rejected_alternatives = {
        keep_lambda_web_adapter_container = "動いてはいるが、 Web Functions が同じことを部品なしでできる。"
        node_options_require_module = "--experimental-require-module を使うと Lambda の SLA と AWS サポートの対象外になる。"
        bundle_jsdom = "jsdom は自分のファイルを __dirname から読むので、 bundle すると起動しない。"
        keep_api_gateway = "部品を減らすという移行の目的に反する。"
        application_managed_secret_header = "endpoint が公開のままになる。 AWS は OAC を CloudFront 経由でしか届かない形として案内している。"
    }
}

ael.Decision("adr_0015_link_user_and_member_by_email") {
    title = "ADR 0015: ログインユーザーとメンバーをメールで結ぶ"
    statement = "Resource にメールアドレスを必須・チーム内で一意の属性として持ち (前後の空白を除いて小文字で保存)、 ログインユーザーのメールアドレスと照合して結び付ける。 部署は Resource だけに持つ。"
    rationale = "User は初回ログインまで作られないので、 メンバー登録の時点で userId は決められない。 メールアドレスならどちらからも同じ値になり (Auth.js もログイン時に同じ正規化をする)、 部署を 1 か所に保てる。"
    description = "2026-11-04 採用。 ログインしないメンバー (パートナー会社の要員など) には、 届かないことが保証された *@example.invalid (RFC 2606) を入れる。 部署の絞り込みの初期値はログインユーザーの部署 (department::filter_ids)。 一意の確認は読んでから書くので競合の窓がある。"
    governs = [
        ref.invariant("resource_email_unique_in_team")
        ref.component("resource").operation("create")
        ref.component("resource").operation("update")
        ref.component("department").operation("filter_ids")
        ref.component("db_package").state("resource_items")
    ]
    assumes = [ref.assumption("small_internal_user_base")]
    rejected_alternatives = {
        user_department_id = "部署の情報が 2 か所に分かれ、 どちらが正しいか決まらなくなる。"
        resource_user_id = "User は初回ログインまで作られないので、 登録時に値を決められない。"
        optional_email = "入れ忘れに気づけず、 その人の画面で絞り込みが効かない。"
        uniqueness_item_with_transaction = "RES_EMAIL#{email} の項目とトランザクションで競合は防げるが、 作成・更新・削除・一括削除のすべてで付け外しが要る。 チームの規模では競合の見込みが小さい。"
    }
}

ael.Decision("adr_0016_project_department_and_period_filter") {
    title = "ADR 0016: 案件の部署と期間での絞り込み"
    statement = "案件に任意の departmentId (受注した部署) を持たせ、 案件自体には期間を持たせない。 期間の絞り込みは、 選んだ期間と 1 日でも重なるアサインを持つ案件を出す。"
    rationale = "期間はアサインが持つ事実で、 案件にも持たせると 2 か所で食い違う。 部署は名前ではなく ID で持つので、 部署名を変えても案件を書き換えなくてよい。 案件の部署は「どの部署が受注したか」という事実なので、 部署を消したら親へは移さず未所属にする。"
    description = "2026-11-10 採用。 期間の選択肢は今日 / 今月 / 今年 / すべてで、 初期値は今月。 アサインが 0 件の案件は「すべて」でだけ出る。 部署の絞り込みは子孫を含み、 初期値はログインユーザーの部署。 既存の案件は migrate-project-departments.mjs で、 アサインされたメンバーの今の部署を 1 アサイン 1 票で数えた最多の部署を入れる (同数・0 件・全員未所属は入れずに一覧に出す)。"
    governs = [
        ref.component("project").operation("filter_by_period")
        ref.component("department").operation("delete_reparent")
        ref.invariant("department_delete_reparents")
        ref.component("db_package").state("project_items")
        ref.component("db_migrations").operation("migrate_project_departments")
    ]
    motivated_by = [ref.requirement("filter_by_department_and_period")]
    rejected_alternatives = {
        project_start_end_dates = "アサインと同じ事実を 2 か所に持ち、 食い違う。"
        period_from_first_and_last_assignment = "アサインに空白がある月にも案件が出る。"
        latest_assignment_only = "長期の案件が「今月」に出ない。"
        move_projects_to_parent_on_department_delete = "受注した部署という事実を書き換える。"
        block_department_delete_with_projects = "組織改編のたびに案件の付け替えを強いる。"
        project_archive_status = "今回の困りごとは絞り込みで解ける。 必要になったら別の判断で扱う。"
        skeleton_on_navigation = "ログイン後の画面遷移では load が再実行されず待ちが起きないので、 スケルトンを出す場面がない。"
        streaming_initial_load = "最初の表示の待ちには効くが、 全画面の data の受け取り方が変わるので別の判断で扱う。"
    }
}

ael.Decision("adr_0017_design_docs_in_ael") {
    title = "ADR 0017: 設計の文書は AEL の仕様に置く"
    statement = "要件・境界・データモデル・不変条件・設計判断を .ael/ の AEL 仕様に書き、 コードとテストに束縛して、 CI の ael check --strict でずれを落とす。 docs/adr/、 docs/db/entities.md、 docs/db/access-patterns.md、 CONTEXT.md はここに移して削除した。"
    rationale = "手書きの Markdown はコードと結びついておらず、 コードが変わっても誰も気づかないまま古くなる。 AEL ならシンボルとテストのシグネチャを ael.lock に記録し、 ずれや境界違反を CI で止められる。 エージェントは編集するファイルに関係する規則だけを ael contract で読める。"
    description = "2026-12 採用。 構成図 (docs/architecture.drawio) と tbls が生成する docs/db/schema/、 ユースケースの物語 (docs/use-cases.md) は Markdown のまま残す。 GitHub Pages には ael inspect --mermaid と ael map の出力を CI で生成して載せる。 .svelte は AEL が解析しないので、 Svelte の部品はファイルの所有だけを束縛する。 AEL は tsconfig の paths を解決しないので、 $lib/features への import は外部コンポーネント features_lib_alias として境界を表す。"
    governs = [ref.component("web"), ref.component("db_package"), ref.component("ses_bounce")]
    rejected_alternatives = {
        keep_markdown_adrs = "コードと結びつかず、 古くなっても検出できない。"
        markdown_and_ael_side_by_side = "同じ事実を 2 か所に持つと食い違う。 正本は 1 つにする。"
        archunit_style_tests_only = "依存の規則はテストにできるが、 判断の理由や却下した案、 前提を書く場所がない。"
    }
}

# ---------------------------------------------------------------------------
# トレードオフ
# ---------------------------------------------------------------------------

ael.Tradeoff("stable_key_vs_date_range_query") {
    title = "安定キーと日付の範囲 Query"
    statement = "Assignment の SK から startDate を外したことで、 日付の変更が 1 項目の条件付き書き込みになる代わりに、 期間での絞り込みは Team の全アサインを読んでメモリで行う。"
    rationale = "1 Team のアサインは数千件以下で、 ルートの load は元々 Team 全体を 1 回の Query で読んでいる。 範囲 Query の利点より、 同時編集の正しさを取る。"
    via = [ref.component("assignment"), ref.component("team")]
    sides = [
        ael.TradeoffSide {
            item = ref.invariant("assignment_optimistic_lock")
            direction = "improves"
            explanation = "更新が 1 回の PutItem になり、 version の条件を載せられる。 削除 + 作成のレースが消える。"
        }
        ael.TradeoffSide {
            item = ref.requirement("filter_by_department_and_period")
            direction = "degrades"
            explanation = "期間で絞るたびに Team の全アサインを読む。 件数が増えると load が重くなる。"
        }
    ]
    assumes = [ref.assumption("small_internal_user_base")]
}

ael.Tradeoff("read_then_write_validation_vs_locking") {
    title = "読んでから書く検証とロック"
    statement = "部署の循環・兄弟名・メールアドレスの重複を、 Team のデータを読んでから確かめて書く。 ロックや一意性用の項目は使わない。"
    rationale = "書き込みは低頻度で人数も少なく、 競合の見込みが小さい。 ロックや補助項目を入れると、 作成・更新・削除・一括操作のすべてに付け外しが要る。"
    via = [ref.component("department"), ref.component("resource")]
    sides = [
        ael.TradeoffSide {
            item = ref.requirement("plan_assignments_per_team")
            direction = "improves"
            explanation = "部署とメンバーの操作が 1 回の条件付き書き込みで済み、 実装と運用が単純になる。"
        }
        ael.TradeoffSide {
            item = ref.invariant("department_tree_acyclic")
            direction = "degrades"
            explanation = "読んでから書くまでの間に別の付け替えが入ると、 理論上は循環が成立しうる。"
        }
        ael.TradeoffSide {
            item = ref.invariant("resource_email_unique_in_team")
            direction = "degrades"
            explanation = "同じメールアドレスの同時登録は、 両方とも重複なしと判定されうる。"
        }
    ]
    assumes = [ref.assumption("small_internal_user_base")]
}

ael.Tradeoff("atomic_cascade_vs_size_limit") {
    title = "原子的な削除と 100 項目の上限"
    statement = "関連アサインの削除と部署の繰り上げを 1 回の TransactWriteItems で行い、 100 項目を超える操作は拒否する。"
    rationale = "途中で失敗しても中途半端な状態を残さないことを、 大きな削除ができないことより優先する。"
    via = [ref.component("resource"), ref.component("project"), ref.component("department")]
    sides = [
        ael.TradeoffSide {
            item = ref.invariant("cascade_delete_related_assignments")
            direction = "improves"
            explanation = "本体と関連アサインが一緒に消えるか、 何も消えないかのどちらかになる。"
        }
        ael.TradeoffSide {
            item = ref.requirement("plan_assignments_per_team")
            direction = "degrades"
            explanation = "関連が 99 件を超えるメンバーや案件、 配下が多い部署は画面から削除できない。"
        }
    ]
    assumes = [ref.assumption("small_internal_user_base")]
}
