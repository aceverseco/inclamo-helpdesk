import { test } from 'node:test';
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { cpSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');

// The check over a copy of deploy/ with `changes` made: { file: [from, to] }.
function check(t, changes = {}) {
  const deploy = mkdtempSync(join(tmpdir(), 'helpdesk-deploy-'));
  t.after(() => rmSync(deploy, { recursive: true, force: true }));
  cpSync(join(root, 'deploy'), deploy, { recursive: true });
  for (const [file, [from, to]] of Object.entries(changes)) {
    const source = readFileSync(join(deploy, file), 'utf8');
    assert.ok(source.includes(from), `${file} holds ${from}`);
    writeFileSync(join(deploy, file), source.replace(from, to));
  }
  return spawnSync(process.execPath, [join(root, 'scripts', 'check-deploy-env.mjs'), deploy], { encoding: 'utf8' });
}

test('the deploy directory of this revision passes', t => {
  const { status, stderr } = check(t);
  assert.equal(stderr, '');
  assert.equal(status, 0);
});

test('a secret the scripts would not mask is named, an optional one too', t => {
  for (const name of ['TIKTOK_SHOP_APP_SECRET', 'TIKTOK_BUSINESS_APP_SECRET', 'STORAGE_SECRET_ACCESS_KEY', 'REDIS_PASSWORD']) {
    const { status, stderr } = check(t, { 'lib.sh': [` ${name} `, ' '] });
    assert.equal(status, 1);
    assert.equal(stderr.trim(), `lib.sh: the secret ${name} is not in SECRET_NAMES, so the scripts would not mask it`);
  }
});

test('an optional secret is not required of an instance, and is never filled in', t => {
  const filled = check(t, { 'env.template': ['# TIKTOK_SHOP_APP_SECRET=', '# TIKTOK_SHOP_APP_SECRET=filled-in'] });
  assert.equal(filled.stderr.trim(), 'env.template: the secret TIKTOK_SHOP_APP_SECRET must be left empty');
});

test('a new secret of the template has to be masked as well', t => {
  const byName = check(t, { 'env.template': ['# TIKTOK_SHOP_SERVICE_ID=', '# TIKTOK_SHOP_SERVICE_ID=\n# Another one.\n# ANOTHER_APP_SECRET='] });
  assert.match(byName.stderr, /^env\.template: ANOTHER_APP_SECRET says it is a secret/);
  const byComment = check(t, { 'env.template': ['# TIKTOK_SHOP_SERVICE_ID=', '# TIKTOK_SHOP_SERVICE_ID=\n# A hook (secret) of\n# another service.\n# ANOTHER_HOOK='] });
  assert.match(byComment.stderr, /^env\.template: ANOTHER_HOOK says it is a secret/);
});
