import { defineConfig } from '@playwright/test';
import { join } from 'node:path';

const output = process.env.E2E_OUTPUT || '../build/marketplaces';

// The tests of the shops connected on marketplaces, against the stack of
// e2e/marketplaces, which has no store. Its stand-ins are told by each test how
// to answer, so the tests run one at a time.
export default defineConfig({
  testDir: './tests',
  testMatch: ['epicentr-order-comments.spec.mjs', 'marketplace-connection.spec.mjs', 'marketplace-inbound.spec.mjs', 'marketplace-replies.spec.mjs', 'monomarket-support.spec.mjs', 'olx-chat.spec.mjs', 'olx-connection.spec.mjs', 'prom-bigl-chat.spec.mjs', 'rozetka-chat.spec.mjs'],
  fullyParallel: false,
  workers: 1,
  retries: 0,
  timeout: 120_000,
  expect: { timeout: 20_000 },
  reporter: [['list'], ['json', { outputFile: join(output, 'results.json') }]],
  outputDir: join(output, 'test-results'),
  use: {
    baseURL: process.env.HELPDESK_URL || 'http://helpdesk:3000',
    viewport: { width: 1440, height: 900 },
    locale: 'en-US',
    timezoneId: 'UTC',
    actionTimeout: 20_000,
    navigationTimeout: 30_000,
    // Nothing typed or shown here is real, so both may be kept.
    screenshot: 'only-on-failure',
    trace: 'retain-on-failure',
  },
});
