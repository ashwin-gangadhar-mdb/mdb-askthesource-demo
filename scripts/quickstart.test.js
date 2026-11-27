import assert from 'node:assert/strict';
import { chmod, copyFile, mkdir, mkdtemp, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import test from 'node:test';

async function runQuickstart(approval) {
  const root = await mkdtemp(join(tmpdir(), 'atlas-quickstart-test-'));
  try {
    const scripts = join(root, 'scripts');
    const infra = join(root, 'infra', 'aws');
    const bin = join(root, 'bin');
    await Promise.all([mkdir(scripts), mkdir(infra, { recursive: true }), mkdir(bin)]);
    await Promise.all([
      copyFile(fileURLToPath(new URL('./quickstart.sh', import.meta.url)), join(scripts, 'quickstart.sh')),
      copyFile(fileURLToPath(new URL('./env.sh', import.meta.url)), join(scripts, 'env.sh')),
      copyFile(fileURLToPath(new URL('../infra/aws/image-tags.sh', import.meta.url)), join(infra, 'image-tags.sh')),
      writeFile(join(root, '.env'), `TF_VAR_aws_region=us-east-1
TF_VAR_expected_account_id=111111111111
TF_VAR_owner=test.user
TF_VAR_keep_until=2099-01-01
TF_VAR_search_planner_model_id=model
TF_VAR_agent_model_id=model
TF_VAR_bedrock_model_arns=["arn:aws:bedrock:us-east-1::foundation-model/model"]
TF_VAR_cognito_domain_prefix=test-prefix
TF_VAR_search_mcp_image_tag=test
TF_VAR_agent_image_tag=test
ATLAS_URI=mongodb://unused
`),
    ]);

    const commands = {
      aws: '#!/bin/sh\nprintf "%s\\n" 111111111111\n',
      docker: '#!/bin/sh\nexit 0\n',
      npm: '#!/bin/sh\nexit 0\n',
      python3: '#!/bin/sh\nexit 0\n',
      terraform: `#!/bin/sh
case "$1" in
  version) printf '%s\\n' '{"terraform_version":"1.11.4"}' ;;
  state) printf '%s\\n' aws_ecr_repository.search_mcp aws_ecr_repository.agent ;;
  apply) echo "unexpected Terraform apply" >&2; exit 99 ;;
esac
`,
      node: `#!/bin/sh
if [ "$1" = "-e" ]; then exec ${JSON.stringify(process.execPath)} "$@"; fi
case "$1" in
  scripts/prepare-atlas.js) exit 0 ;;
  */scripts/prepare-atlas-indexes.js)
    if [ -n "\${MONGODB_ATLAS_PUBLIC_API_KEY:-}" ] || [ -n "\${MONGODB_ATLAS_PRIVATE_API_KEY:-}" ]; then exit 96; fi
    printf 'INDEX_HELPER:%s\\n' "$TF_VAR_atlas_database"
    exit 42 ;;
esac
exit 98
`,
    };
    await Promise.all(Object.entries(commands).map(async ([name, contents]) => {
      const path = join(bin, name);
      await writeFile(path, contents);
      await chmod(path, 0o700);
    }));
    const buildImages = join(infra, 'build-agentcore-images.sh');
    await writeFile(buildImages, '#!/bin/sh\nexit 0\n');
    await chmod(buildImages, 0o700);

    const env = { ...process.env, PATH: `${bin}:${process.env.PATH}` };
    for (const key of Object.keys(env)) {
      if (key.startsWith('TF_VAR_') || key.startsWith('MONGODB_ATLAS_') || key === 'ATLAS_URI') delete env[key];
    }
    return spawnSync('bash', [join(scripts, 'quickstart.sh')], {
      cwd: root,
      encoding: 'utf8',
      env,
      input: `${approval}\n`,
      timeout: 10000,
    });
  } finally {
    await rm(root, { recursive: true, force: true });
  }
}

test('quickstart prepares indexes after approval without Atlas API keys', async () => {
  const result = await runQuickstart('DEPLOY_QUICKSTART');
  assert.equal(result.status, 42, result.stderr);
  assert.match(result.stdout, /INDEX_HELPER:ask_source_quickstart/);
  assert.doesNotMatch(result.stderr, /unexpected Terraform apply/);
});

test('quickstart does not prepare indexes when deployment is declined', async () => {
  const result = await runQuickstart('NO');
  assert.equal(result.status, 1, result.stderr);
  assert.doesNotMatch(result.stdout, /INDEX_HELPER/);
  assert.match(result.stderr, /Application resources were not applied/);
});
