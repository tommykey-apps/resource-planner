<script lang="ts">
	import type { Snippet } from 'svelte';
	import { ScrollShadow } from 'lav-svelte';

	let { labelledby, children }: { labelledby: string; children: Snippet } = $props();
</script>

<!-- lav の Table 内蔵のスクロール領域には名前を渡せないため、同じ表の CSS と ScrollShadow を組み合わせる。 -->
<ScrollShadow role="region" aria-labelledby={labelledby} tabindex={0}>
	<div class="dads-table grow" data-size="dense" data-row-stripe>
		{@render children()}
	</div>
</ScrollShadow>
