[package]
name = "resource_planner"
edition = "v0.13.3"
version = "0.1.0"

[dependencies]
ael = { path = ".gen/ael" }
packs = { path = ".gen/packs" }

[ael]
ignore = [
    # ビルド・lint・テストの設定ファイル
    "apps/ses-bounce/eslint.config.js",
    "apps/web/eslint.config.js",
    "apps/web/paraglide.options.js",
    "apps/web/svelte.config.js",
    "apps/web/vite.config.ts",
    "apps/web/src/app.d.ts",
    "apps/web/src/test-setup.ts",
    "packages/db/eslint.config.js",
    # 開発ツール (Claude Code の hook、 Pages の設計ページの生成)
    ".claude/**",
    "bin/ael-pages.mjs",
]
