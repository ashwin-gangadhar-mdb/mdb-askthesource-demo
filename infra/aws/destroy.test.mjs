import assert from 'node:assert/strict';
import { chmod, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

async function runDestroy(state) {
  const dir = await mkdtemp(join(tmpdir(), 'atlas-destroy-test-'));
  try {
    const terraform = join(dir, 'terraform');
    const aws = join(dir, 'aws');
    const npm = join(dir, 'npm');
    await writeFile(terraform, `#!/bin/sh
case "$1" in
  init) exit 0 ;;
  state) printf '%s\\n' "$FAKE_STATE"; exit 0 ;;
  plan) echo "reached destroy plan; agentcore=$TF_VAR_enable_agentcore; cognito=$TF_VAR_enable_cognito_auth" >&2; exit 97 ;;
esac
exit 98
`);
    await writeFile(aws, '#!/bin/sh\nprintf "%s\\n" 123456789012\n');
    await writeFile(npm, '#!/bin/sh\nexit 0\n');
    await Promise.all([chmod(terraform, 0o700), chmod(aws, 0o700), chmod(npm, 0o700)]);
    return spawnSync('bash', [fileURLToPath(new URL('./destroy.sh', import.meta.url))], {
      encoding: 'utf8',
      env: {
        ...process.env,
        PATH: `${dir}:${process.env.PATH}`,
        FAKE_STATE: state,
        TF_VAR_aws_region: 'test-region',
        TF_VAR_expected_account_id: '123456789012',
        TF_VAR_owner: 'test.user',
        TF_VAR_keep_until: '2099-01-01',
        TF_VAR_enable_agentcore: 'false',
        TF_VAR_enable_cognito_auth: 'false',
        ATLAS_URI: 'mongodb://unused',
        MONGODB_ATLAS_PUBLIC_API_KEY: 'unused',
        MONGODB_ATLAS_PRIVATE_API_KEY: 'unused',
      },
    });
  } finally {
    await rm(dir, { recursive: true, force: true });
  }
}

test('refuses to destroy while legacy Atlas resources remain in state', async () => {
  for (const resource of [
    'mongodbatlas_project_ip_access_list.agentcore_nat[0]',
    'mongodbatlas_search_index.text_vector[0]',
    'mongodbatlas_search_index.fulltext[0]',
  ]) {
    const result = await runDestroy(resource);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /Legacy Atlas resources.*destroy plan would delete them/);
    assert.doesNotMatch(result.stderr, /reached destroy plan/);
  }
});

test('continues to the destroy plan when no legacy Atlas resources exist', async () => {
  const result = await runDestroy('aws_s3_bucket.ui');
  assert.equal(result.status, 97);
  assert.match(result.stderr, /reached destroy plan/);
});

test('restores Cognito and AgentCore flags from deployed resources before destroy planning', async () => {
  const result = await runDestroy([
    'aws_bedrockagentcore_agent_runtime.search_mcp[0]',
    'aws_cognito_user_pool.ask_source[0]',
    'aws_cognito_user_pool_client.mcp[0]',
  ].join('\n'));
  assert.equal(result.status, 97);
  assert.match(result.stderr, /agentcore=true; cognito=true/);
});

test('preserves external OAuth mode when no Cognito resources are in state', async () => {
  const result = await runDestroy('aws_bedrockagentcore_agent_runtime.search_mcp[0]');
  assert.equal(result.status, 97);
  assert.match(result.stderr, /agentcore=true; cognito=false/);
});
