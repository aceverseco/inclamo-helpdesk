// The gallery of published posts and Reels, and the editor of the product or
// link chosen for one, which opens from a card and from the comments under it.
import { expect } from '@playwright/test';

export const card = (page, publication) => page.locator(`[data-testid="publication-card"][data-publication="${publication.key}"]`);
export const editor = page => page.getByTestId('publication-editor');

export async function save(page) {
  await page.getByTestId('publication-save').click();
}

export async function writeLink(page, url) {
  await editor(page).getByTestId('publication-kind-link').click();
  await editor(page).getByTestId('publication-url').fill(url);
}

// The store's search shows a product it has just made only after a moment:
// the search is made again until it finds the product.
export async function pickProduct(page, product) {
  const query = editor(page).getByTestId('inclamo-product-query');
  const choice = editor(page).locator(`[data-testid="inclamo-product-choice"][data-product-id="${product.id}"]`);
  await expect(async () => {
    const found = page.waitForResponse(response => {
      const url = new URL(response.url());
      return url.pathname.endsWith('/inclamo/meta/products') && url.searchParams.get('query') === product.sku;
    }, { timeout: 30_000 });
    await query.fill('');
    await query.fill(product.sku);
    await found;
    await expect(choice).toBeVisible({ timeout: 2_000 });
  }).toPass({ timeout: 120_000, intervals: [3_000] });
  await choice.click();
}
