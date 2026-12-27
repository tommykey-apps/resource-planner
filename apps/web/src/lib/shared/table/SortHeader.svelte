<script lang="ts">
	import { TableSortHeader } from 'lav-svelte';
	import type { SortDir } from '$lib/shared/table/list-table';

	let {
		label,
		active,
		dir,
		onSort,
		align = 'left'
	}: {
		label: string;
		active: boolean;
		dir: SortDir;
		onSort: () => void;
		align?: 'left' | 'right';
	} = $props();

	const ariaSort = $derived(
		active ? (dir === 'asc' ? ('ascending' as const) : ('descending' as const)) : undefined
	);
</script>

<TableSortHeader
	sort={ariaSort}
	onclick={onSort}
	class={['whitespace-nowrap', align === 'right' ? 'text-right' : 'text-left']}
	>{label}</TableSortHeader
>
