import assert from 'node:assert/strict';
import test from 'node:test';
import { ensureSearchIndexes } from './prepare-atlas-indexes.js';

const settings = {
  vectorIndexName: 'semantic',
  searchIndexName: 'fulltext',
  textKey: 'body',
  embeddingModel: 'voyage-4-lite',
};

const vectorIndex = {
  name: 'semantic',
  type: 'vectorSearch',
  definition: {
    fields: [
      { type: 'autoEmbed', path: 'body', model: 'voyage-4-lite', modality: 'text' },
      { type: 'filter', path: 'org_id' },
      { type: 'filter', path: 'asset_type' },
    ],
  },
};

const searchIndex = {
  name: 'fulltext',
  type: 'search',
  definition: {
    mappings: {
      dynamic: false,
      fields: {
        text: { type: 'string' },
        title: { type: 'string' },
        description: { type: 'string' },
        org_id: { type: 'token' },
        asset_type: { type: 'token' },
        source_url: { type: 'string' },
        published_at: { type: 'date' },
      },
    },
  },
};

function indexStatus(index, status = 'READY') {
  return {
    name: index.name,
    status,
    queryable: status === 'READY',
    latestDefinition: index.definition,
  };
}

test('creates both indexes with the configured definitions and waits for readiness', async () => {
  const created = [];
  let reads = 0;
  const collection = {
    listSearchIndexes() {
      reads += 1;
      const indexes = reads === 1 ? [] : created.map(index => indexStatus(index, reads === 2 ? 'BUILDING' : 'READY'));
      return { toArray: async () => indexes };
    },
    async createSearchIndex(index) {
      created.push(index);
      return index.name;
    },
  };

  await ensureSearchIndexes(collection, settings, { pollIntervalMs: 0, timeoutMs: 1000 });

  assert.deepEqual(created, [vectorIndex, searchIndex]);
  assert.equal(reads, 3);
});

test('reuses compatible existing indexes without modifying them', async () => {
  const vector = indexStatus(vectorIndex);
  vector.latestDefinition = { fields: [...vector.latestDefinition.fields].reverse() };
  const search = indexStatus(searchIndex);
  search.latestDefinition = {
    mappings: { fields: { ...search.latestDefinition.mappings.fields, extra: { type: 'string' } } },
  };
  let created = 0;
  const collection = {
    listSearchIndexes: () => ({ toArray: async () => [vector, search] }),
    createSearchIndex: async () => { created += 1; },
  };

  await ensureSearchIndexes(collection, settings, { pollIntervalMs: 0, timeoutMs: 1000 });

  assert.equal(created, 0);
});

test('rejects incompatible existing indexes before creating any missing index', async () => {
  const existing = indexStatus(vectorIndex);
  existing.latestDefinition = { fields: [{ type: 'autoEmbed', path: 'wrong', model: 'voyage-4-lite', modality: 'text' }] };
  let created = 0;
  const collection = {
    listSearchIndexes: () => ({ toArray: async () => [existing] }),
    createSearchIndex: async () => { created += 1; },
  };

  await assert.rejects(
    ensureSearchIndexes(collection, settings, { pollIntervalMs: 0, timeoutMs: 1000 }),
    /semantic.*incompatible/i,
  );
  assert.equal(created, 0);
});

test('reports failed or timed-out index builds', async () => {
  const failed = {
    listSearchIndexes: () => ({ toArray: async () => [indexStatus(vectorIndex, 'FAILED'), indexStatus(searchIndex)] }),
    createSearchIndex: async () => { throw new Error('unexpected creation'); },
  };
  await assert.rejects(
    ensureSearchIndexes(failed, settings, { pollIntervalMs: 0, timeoutMs: 1000 }),
    /semantic.*FAILED/,
  );

  const pending = {
    listSearchIndexes: () => ({ toArray: async () => [indexStatus(vectorIndex, 'BUILDING'), indexStatus(searchIndex)] }),
    createSearchIndex: async () => { throw new Error('unexpected creation'); },
  };
  await assert.rejects(
    ensureSearchIndexes(pending, settings, { pollIntervalMs: 0, timeoutMs: 0 }),
    /timed out.*semantic.*BUILDING/i,
  );
});

test('rejects identical vector and full-text index names', async () => {
  await assert.rejects(
    ensureSearchIndexes({}, { ...settings, searchIndexName: settings.vectorIndexName }),
    /different names/i,
  );
});
