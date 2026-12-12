.PHONY: help dev build db db-docs db-docs-diff design-docs clean

-include .env
export

help: ## Show available commands
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' Makefile | sort | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  \033[36m%-20s\033[0m %s\n", $$1, $$2}'

# ── Development ──

dev: ## Start SvelteKit dev server
	cd apps/web && pnpm dev

build: ## Build SvelteKit for production
	cd apps/web && pnpm build

# ── Infrastructure ──

# #186: create-table 定義は bin/create-ddb-table.sh に集約 (旧: 4 箇所コピペ)。
db: ## Start DynamoDB Local + create resource-planner-local table (with GSI1)
	docker compose up -d dynamodb-local
	@for i in $$(seq 1 30); do \
		curl -s http://localhost:8000 > /dev/null && break; \
		sleep 1; \
	done
	@# #235: ローカルは本番と別名 `resource-planner-local`。 endpoint 誤設定時に
	@# 「table not found」 で即落ち = 本番への誤接続をサイレントに成立させない。
	@AWS_ACCESS_KEY_ID=local AWS_SECRET_ACCESS_KEY=local AWS_DEFAULT_REGION=ap-northeast-1 \
		TABLE_NAME=resource-planner-local ./bin/create-ddb-table.sh > /dev/null 2>&1 || true

# ── DB Docs ──

TBLS_VERSION := v1.94.5
TBLS := $(PWD)/bin/tbls
TBLS_OS := $(shell uname -s | tr '[:upper:]' '[:lower:]')
TBLS_ARCH := $(shell uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/')

$(TBLS):
	@mkdir -p $(PWD)/bin
	curl -sSL "https://github.com/k1LoW/tbls/releases/download/$(TBLS_VERSION)/tbls_$(TBLS_VERSION)_$(TBLS_OS)_$(TBLS_ARCH).tar.gz" \
		| tar -xz -C $(PWD)/bin tbls
	@chmod +x $(TBLS)

db-docs: db $(TBLS) ## Generate DynamoDB schema docs (docs/db/schema/)
	@AWS_ENDPOINT_URL=http://localhost:8000 \
		AWS_DEFAULT_REGION=ap-northeast-1 \
		AWS_ACCESS_KEY_ID=local \
		AWS_SECRET_ACCESS_KEY=local \
		$(TBLS) doc --force

db-docs-diff: db $(TBLS) ## Show diff between docs/db/schema/ and live DynamoDB Local
	@AWS_ENDPOINT_URL=http://localhost:8000 \
		AWS_DEFAULT_REGION=ap-northeast-1 \
		AWS_ACCESS_KEY_ID=local \
		AWS_SECRET_ACCESS_KEY=local \
		$(TBLS) diff

# ── Design Docs (AEL) ──

design-docs: ## Generate design pages (docs/design/) from .ael/ (needs: npm i -g @0xff-ai/ael@0.1.0)
	node bin/ael-pages.mjs

# ── Cleanup ──

clean: ## Stop and remove containers
	docker compose down
