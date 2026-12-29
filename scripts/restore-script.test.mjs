// What deploy/restore.sh says at its end, however it ends, and which switches
// it finds in the environment file. Docker, age, flock and the root user are
// stand-ins here: a restore as a whole is tried by e2e/install-run.sh.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { chmodSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { after, test } from 'node:test';
import { fileURLToPath } from 'node:url';

const root = mkdtempSync(join(tmpdir(), 'restore-script-'));
after(() => rmSync(root, { recursive: true, force: true }));

const script = (path, lines) => {
  writeFileSync(path, `#!/usr/bin/env bash\n${lines}\n`);
  chmodSync(path, 0o755);
};

const bin = join(root, 'bin');
mkdirSync(bin);
script(
  join(bin, 'docker'),
  `case "$*" in
  *" lsf "*) echo 20270101T000000Z/manifest.txt ;;
  *" copy "*)
    cp "$BACKUP_ENV" "$INSTALL_TEST_ROOT/work/restore/helpdesk.env.age"
    echo dump > "$INSTALL_TEST_ROOT/work/restore/database.dump.age"
    printf '%s - - helpdesk.env.age\\n' "$(sha256sum < "$BACKUP_ENV" | cut -d ' ' -f 1)" > "$INSTALL_TEST_ROOT/work/restore/manifest.txt" ;;
  *after_restore*) [ "$FAILS" != after_restore ] || { echo 'no database' >&2; exit 1; } ;;
  *pg_restore*) cat > /dev/null ;;
  *" up -d") [ "$FAILS" != start ] || { echo 'the port is taken' >&2; exit 1; } ;;
esac`
);
script(
  join(bin, 'age'),
  `to=''
while [ $# -gt 1 ]; do [ "$1" != --output ] || to=$2; shift; done
if [ -n "$to" ]; then cat "$1" > "$to"; else cat "$1"; fi`
);
script(join(bin, 'flock'), 'exit 0');
script(join(bin, 'id'), 'echo 0');

const deploy = join(root, 'deploy');
cpSync(fileURLToPath(new URL('../deploy', import.meta.url)), deploy, { recursive: true });
script(join(deploy, 'backup.sh'), '[ "$FAILS" != backup ]');
script(join(deploy, 'restore-test.sh'), '[ "$FAILS" != restore-test ]');

const PLAIN = ['POSTGRES_DATABASE=helpdesk', 'HELPDESK_DOMAIN=help.example.test'];
const STORE = [...PLAIN, 'INCLAMO_APP_PROVISIONING_SECRET=a-secret', 'INCLAMO_ERASURE_JOURNAL_PATH=/journal'];

function restore(settings, fails = '') {
  const place = mkdtempSync(join(root, 'machine-'));
  const [backupEnv, key] = [join(place, 'backup.env'), join(place, 'key')];
  writeFileSync(backupEnv, `${settings.join('\n')}\n`);
  writeFileSync(key, 'key\n');
  const target = Object.fromEntries(['ENDPOINT', 'BUCKET', 'ACCESS_KEY_ID', 'SECRET_ACCESS_KEY'].map(name => [`BACKUP_S3_${name}`, `of-the-target-${name}`]));
  const { status, stdout, stderr } = spawnSync('bash', [join(deploy, 'restore.sh'), '--identity', key], {
    encoding: 'utf8',
    env: { PATH: `${bin}:${process.env.PATH}`, INSTALL_TEST_ROOT: place, BACKUP_ENV: backupEnv, FAILS: fails, ...target },
  });
  const file = join(place, 'etc/helpdesk.env');
  return { status, said: stdout + stderr, settings: existsSync(file) ? readFileSync(file, 'utf8').trim().split('\n') : null };
}

const TAKE_THE_KEY = 'take the restore key off this machine now';
const closed = names => `until then the sign-up page is closed. Afterwards set ${names} to true in `;

test('a restore that ends well says which switches it closed and what is left', () => {
  const { status, said, settings } = restore([...STORE, 'INCLAMO_SIGNUP_GOOGLE=true', 'INCLAMO_SIGNUP_EMAIL=false']);

  assert.equal(status, 0, said);
  assert.match(said, /backup 20270101T000000Z is restored/);
  assert.ok(said.includes(TAKE_THE_KEY), said);
  assert.match(said, /Before anybody signs up, run inclamo:erasure:reapply:/);
  assert.ok(said.includes(closed('INCLAMO_SIGNUP_GOOGLE')), said);
  assert.ok(settings.includes('INCLAMO_SIGNUP_GOOGLE=false'), settings.join('\n'));
});

for (const fails of ['backup', 'restore-test']) {
  test(`a restore whose last step fails (${fails}) says the same`, () => {
    const { status, said, settings } = restore([...STORE, 'INCLAMO_SIGNUP_GOOGLE=true', 'INCLAMO_SIGNUP_EMAIL=true'], fails);

    assert.equal(status, 1, said);
    assert.match(said, /restore failed while finishing the first start/);
    assert.ok(said.includes(TAKE_THE_KEY), said);
    assert.match(said, /Before anybody signs up, run inclamo:erasure:reapply:/);
    assert.ok(said.includes(closed('INCLAMO_SIGNUP_GOOGLE and INCLAMO_SIGNUP_EMAIL')), said);
    assert.deepEqual(settings.filter(line => line.startsWith('INCLAMO_SIGNUP_')), ['INCLAMO_SIGNUP_GOOGLE=false', 'INCLAMO_SIGNUP_EMAIL=false']);
  });
}

test('a restore that could not number the new accounts leaves that command as well', () => {
  const { status, said } = restore([...STORE, 'INCLAMO_SIGNUP_EMAIL=true'], 'after_restore');

  assert.equal(status, 0, said);
  assert.match(said, /numbering new accounts past those the store app may hold failed: no database/);
  assert.match(said, /run inclamo:website_accounts:after_restore and inclamo:erasure:reapply:/);
  assert.ok(said.includes(closed('INCLAMO_SIGNUP_EMAIL')), said);
});

test('a restore that removes what it made says so, and nothing of what it would have left', () => {
  const { status, said, settings } = restore([...STORE, 'INCLAMO_SIGNUP_EMAIL=true'], 'start');

  assert.equal(status, 1, said);
  assert.match(said, /restore failed while starting the stack: the port is taken/);
  assert.match(said, /removing what this run made/);
  assert.doesNotMatch(said, /sign-up page|Before anybody signs up|restore key off/);
  assert.equal(settings, null);
});

test('a restore without a store app leaves only the key, also when its last step fails', () => {
  for (const fails of ['', 'backup']) {
    const { said } = restore(PLAIN, fails);
    assert.ok(said.includes(TAKE_THE_KEY), said);
    assert.doesNotMatch(said, /store app/);
  }
});

test('a switch counts as Compose reads it, in quotes of either kind and with a comment after it', () => {
  for (const value of ["'true'", '"true"', 'true # opened in May', '"true"  # opened in May']) {
    const { said, settings } = restore([...STORE, `INCLAMO_SIGNUP_EMAIL=${value}`]);
    assert.ok(said.includes(closed('INCLAMO_SIGNUP_EMAIL')), `${value}\n${said}`);
    assert.ok(settings.includes('INCLAMO_SIGNUP_EMAIL=false'), settings.join('\n'));
  }
  const { said } = restore([...STORE, 'INCLAMO_SIGNUP_EMAIL="false"']);
  assert.doesNotMatch(said, /sign-up page/);
});
