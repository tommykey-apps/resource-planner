// @vitest-environment jsdom
import { render } from '@testing-library/svelte';
import { describe, expect, it } from 'vitest';
import ScrollShadowHarness from '$lib/shared/table/ScrollShadowHarness.test.svelte';

describe('ScrollShadow', () => {
	it('focus でき、 見出しを名前に持つ region になる', () => {
		const { getByRole } = render(ScrollShadowHarness);
		const region = getByRole('region', { name: 'メンバー' });
		expect(region.getAttribute('tabindex')).toBe('0');
		expect(region.querySelector('table')).not.toBeNull();
	});

	it('左右の影には読み上げる内容やフォーカスがない', async () => {
		const { getByRole } = render(ScrollShadowHarness);
		await customElements.whenDefined('dads-scroll-shadow');
		const shadows = getByRole('region').querySelectorAll(
			'.dads-scroll-shadow__left, .dads-scroll-shadow__right'
		);
		expect(shadows).toHaveLength(2);
		for (const shadow of shadows) {
			expect(shadow).toBeEmptyDOMElement();
			expect(shadow).not.toHaveAttribute('tabindex');
			expect(shadow).not.toHaveAttribute('role');
		}
	});
});
