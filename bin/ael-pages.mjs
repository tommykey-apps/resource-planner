#!/usr/bin/env node
// .ael/ の AEL 仕様から GitHub Pages 用の Markdown を docs/design/ に生成する。
//
// 使い方 (リポジトリのルートで):
//   node bin/ael-pages.mjs            # docs/design/*.md を作り直す
//
// ael (npm の @0xff-ai/ael) が PATH にあること。 出力は .gitignore 済みで、
// .github/workflows/pages.yaml が Jekyll のビルド前に実行する。
// 図は ael inspect --mermaid、 一覧は ael map、 各 entity は ael inspect --kind <kind> --json から作る。
import { execFileSync } from 'node:child_process';
import { mkdirSync, rmSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';

const OUT_DIR = join('docs', 'design');

function ael(...args) {
	return execFileSync('ael', args, {
		encoding: 'utf8',
		env: { ...process.env, AEL_NO_DAEMON: '1' },
		maxBuffer: 64 * 1024 * 1024
	});
}

function entities(kind) {
	const { entities: list } = JSON.parse(ael('inspect', '--kind', kind, '--json'));
	return list.map((e) => ({ ...e, body: e.body[Object.keys(e.body)[0]] ?? {} }));
}

// どの kind をどのページに載せるか。 参照のリンク先もこれで決める。
const PAGE_OF_KIND = {
	requirement: 'rules',
	constraint: 'rules',
	invariant: 'rules',
	interface: 'data',
	state: 'data',
	component: 'behavior',
	operation: 'behavior',
	flow: 'behavior',
	config: 'behavior',
	decision: 'decisions',
	tradeoff: 'decisions',
	assumption: 'decisions'
};

const KIND_LABEL = {
	requirement: '要件',
	constraint: '制約',
	invariant: '不変条件',
	interface: 'インターフェース',
	state: '状態',
	component: 'コンポーネント',
	operation: '操作',
	flow: 'フロー',
	config: '設定',
	decision: '設計判断',
	tradeoff: 'トレードオフ',
	assumption: '仮定'
};

const anchor = (key) => `${key.kind}-${key.id.replaceAll('::', '--')}`;

// 本文は Markdown として書かれているので、 HTML のタグと強調記号だけ無効にする。
const prose = (text) => (text ?? '').replaceAll('<', '&lt;').replaceAll('*', '\\*');

const external = new Set(
	entities('component')
		.filter((c) => c.body.external)
		.map((c) => c.key.id)
);

function link(key) {
	const label = `\`${key.kind}.${key.id}\``;
	if (key.kind === 'component' && external.has(key.id)) return label;
	const page = PAGE_OF_KIND[key.kind];
	return page ? `[${label}](${page}.md#${anchor(key)})` : label;
}

// 参照は 1 件の object のこともあれば配列のこともある (State.derived_from など)。
const links = (refs) =>
	[refs ?? []]
		.flat()
		.map((r) => link(r.target ?? r))
		.join('、 ');

function section(e, extra = []) {
	const lines = [
		`### ${prose(e.title)} {#${anchor(e.key)}}`,
		'',
		`\`${e.key.kind}.${e.key.id}\``,
		''
	];
	lines.push(prose(e.statement), '');
	if (e.rationale) lines.push(`**理由**: ${prose(e.rationale)}`, '');
	for (const [label, value] of extra) {
		if (value && value.length !== 0) lines.push(`- **${label}**: ${value}`);
	}
	if (extra.some(([, v]) => v && v.length !== 0)) lines.push('');
	if (e.description) lines.push(prose(e.description), '');
	return lines.join('\n');
}

function page(title, intro, body) {
	return [
		'---',
		`title: ${title}`,
		'---',
		'',
		'{% raw %}',
		`# ${title}`,
		'',
		'> `.ael/` の AEL 仕様から `bin/ael-pages.mjs` が生成したページ。 編集は `.ael/*.k` で行う。',
		'> [設計の目次](index.md) / [判断](decisions.md) / [要件と不変条件](rules.md) / [データ](data.md) / [振る舞い](behavior.md)',
		'',
		intro,
		'',
		body,
		'{% endraw %}',
		''
	].join('\n');
}

const byId = (a, b) => a.key.id.localeCompare(b.key.id);

// ── index: 図と system map ────────────────────────────────────────────
function indexPage() {
	const mermaid = ael('inspect', '--mermaid').trim();
	const map = ael('map')
		.split('\n')
		.filter(
			(line) => !line.startsWith('# System map') && !line.startsWith('Before you edit a file')
		)
		.join('\n')
		.replace(/^#/gm, '##')
		.trim();
	return page(
		'設計 (AEL)',
		'コンポーネントとその依存。 実線は `uses` (使ってよい依存)、 赤の破線は `forbids` (禁止した依存) で、 CI の `ael check --strict` が import を検査して違反を落とす。',
		['```mermaid', mermaid, '```', '', map, ''].join('\n')
	);
}

// ── decisions: 設計判断 / トレードオフ / 仮定 ──────────────────────────
function decisionsPage() {
	const decisions = entities('decision')
		.sort(byId)
		.map((e) => {
			const rejected = Object.entries(e.body.rejected_alternatives ?? {});
			const text = section(e, [
				['対象', links(e.body.governs)],
				['動機', links(e.body.motivated_by)],
				['前提', links(e.body.assumes)],
				['旧 id', (e.aliases ?? []).map((a) => `\`${a}\``).join('、 ')]
			]);
			if (rejected.length === 0) return text;
			return [
				text,
				'却下した案:',
				'',
				...rejected.map(([k, v]) => `- \`${k}\`: ${prose(v)}`),
				''
			].join('\n');
		});
	const tradeoffs = entities('tradeoff')
		.sort(byId)
		.map((e) =>
			[
				section(e, [
					['経路', links(e.body.via)],
					['前提', links(e.body.assumes)]
				]),
				...e.body.sides.map(
					(s) =>
						`- ${s.direction === 'improves' ? '良くなる' : '悪くなる'}: ${link(s.item)} — ${prose(s.explanation)}`
				),
				''
			].join('\n')
		);
	const assumptions = entities('assumption')
		.sort(byId)
		.map((e) =>
			section(e, [
				['状態', e.body.status === 'challenged' ? '**疑われている**' : '有効'],
				['崩れたら', prose(e.body.if_broken)]
			])
		);
	return page(
		'設計判断',
		'旧 `docs/adr/` の ADR はここに移した。 id の番号 (adr_0012 など) はコードのコメントの「ADR 0012」に対応する。',
		[
			'## 設計判断',
			'',
			...decisions,
			'## トレードオフ',
			'',
			...tradeoffs,
			'## 仮定',
			'',
			...assumptions
		].join('\n')
	);
}

// ── rules: 要件 / 制約 / 不変条件 ─────────────────────────────────────
function rulesPage() {
	const parts = ['requirement', 'constraint', 'invariant'].map((kind) => {
		const list = entities(kind)
			.sort(byId)
			.map((e) =>
				section(e, [
					['分類', e.body.category ? `\`${e.body.category}\`` : ''],
					['範囲', links(e.body.scope)]
				])
			);
		return [`## ${KIND_LABEL[kind]}`, '', ...list].join('\n');
	});
	return page(
		'要件と不変条件',
		'不変条件はテストに束縛してあり (`verified_by`)、 束縛したテストやコードのシグネチャが変わると `ael check` が落ちる。',
		parts.join('\n')
	);
}

// ── data: DynamoDB のキーと項目 ────────────────────────────────────────
function dataPage() {
	const interfaces = entities('interface')
		.sort(byId)
		.map((e) =>
			section(e, [
				['種類', `\`${e.body.mechanism}\``],
				['互換性', prose(e.body.compatibility)],
				['守る', links(e.body.preserves)]
			])
		);
	const states = entities('state')
		.sort(byId)
		.map((e) =>
			section(e, [
				[
					'形',
					`\`${e.body.form}\` / \`${e.body.persistence}\` / \`${e.body.access}\` / \`${e.body.concurrency}\``
				],
				['由来', links(e.body.derived_from)],
				['守る', links(e.body.preserves)]
			])
		);
	return page(
		'データ (DynamoDB)',
		'旧 `docs/db/entities.md` と `docs/db/access-patterns.md` はここに移した。 テーブルの定義そのものは tbls が生成する [DB Schema](../db/) を見る。',
		['## インターフェース', '', ...interfaces, '## 状態 (項目の種類)', '', ...states].join('\n')
	);
}

// ── behavior: コンポーネントごとの操作 / 設定、 フロー ─────────────────
function behaviorPage() {
	const operations = entities('operation');
	const configs = entities('config');
	const components = entities('component')
		.filter((c) => !c.body.external)
		.sort(byId)
		.map((c) => {
			const ops = operations.filter((o) => o.body.component.id === c.key.id).sort(byId);
			const cfgs = configs.filter((o) => o.body.component.id === c.key.id).sort(byId);
			const head = section(c, [
				['親', c.body.parent ? link(c.body.parent) : ''],
				['使う', links(c.body.uses)],
				['禁止', links(c.body.forbids)],
				['満たす', links(c.body.satisfies)],
				['守る', links(c.body.preserves)]
			]).replace(/^### /, '## ');
			const opText = ops.map((o) =>
				section(o, [
					['API', o.body.interface ? link(o.body.interface) : ''],
					['呼ぶ', links(o.body.calls)],
					['読む', links(o.body.reads)],
					['書く', links(o.body.writes)],
					['副作用', (o.body.effects?.has ?? []).join(', ')],
					['禁止する副作用', (o.body.effects?.forbids ?? []).join(', ')],
					['事前条件', (o.body.pre ?? []).map(prose).join(' / ')],
					['事後条件', (o.body.post ?? []).map(prose).join(' / ')],
					[
						'エラー',
						Object.entries(o.body.errors ?? {})
							.map(([k, v]) => `\`${k}\` ${prose(v)}`)
							.join(' / ')
					],
					['満たす', links(o.body.satisfies)],
					['守る', links(o.body.preserves)]
				])
			);
			const cfgText = cfgs.map((o) =>
				section(o, [
					['決まる時点', `\`${o.body.set_at}\``],
					['値', (o.body.values ?? []).map((v) => `\`${v}\``).join(', ')],
					['既定', o.body.default ? `\`${o.body.default}\`` : '']
				])
			);
			return [head, ...opText, ...cfgText].join('\n');
		});
	const flows = entities('flow')
		.sort(byId)
		.map((f) =>
			[
				section(f, [
					['起点', prose(f.body.trigger)],
					['守る', links(f.body.preserves)]
				]),
				...f.body.steps.map((s, i) => `${i + 1}. ${link(s.target)} — ${prose(s.action)}`),
				''
			].join('\n')
		);
	return page(
		'振る舞い',
		'コンポーネントごとの操作と設定。 コードとの対応 (シンボルとテスト) は `.ael/` の `impl.Bind` と `ael contract <file>` で確かめる。',
		[...components, '## フロー', '', ...flows].join('\n')
	);
}

rmSync(OUT_DIR, { recursive: true, force: true });
mkdirSync(OUT_DIR, { recursive: true });
const pages = {
	'index.md': indexPage(),
	'decisions.md': decisionsPage(),
	'rules.md': rulesPage(),
	'data.md': dataPage(),
	'behavior.md': behaviorPage()
};
for (const [name, text] of Object.entries(pages)) writeFileSync(join(OUT_DIR, name), text);
console.log(`wrote ${Object.keys(pages).length} pages to ${OUT_DIR}/`);
