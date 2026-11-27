import { setTimeout as sleep } from 'node:timers/promises';
import { pathToFileURL } from 'node:url';
import { MongoClient } from 'mongodb';

function containsDefinition(actual, expected) {
  if (Array.isArray(expected)) {
    return Array.isArray(actual) && expected.every(item => actual.some(value => containsDefinition(value, item)));
  }
  if (expected !== null && typeof expected === 'object') {
    return actual !== null && typeof actual === 'object' && !Array.isArray(actual)
      && Object.entries(expected).every(([key, value]) => containsDefinition(actual[key], value));
  }
  return actual === expected;
}

function checkIndex(index, expected) {
  if (['FAILED', 'STALE', 'DELETING'].includes(index.status)) {
    throw new Error(`Atlas index "${expected.name}" has status ${index.status}; inspect it in Atlas before retrying.`);
  }
  if (index.latestDefinition) {
    const definition = expected.type === 'search' && index.latestDefinition.mappings?.dynamic === undefined
      ? { ...index.latestDefinition, mappings: { ...index.latestDefinition.mappings, dynamic: false } }
      : index.latestDefinition;
    if (!containsDefinition(definition, expected.definition)) {
      throw new Error(`Atlas index "${expected.name}" has an incompatible definition; use another name or update it manually.`);
    }
  }
  return index.status === 'READY' && index.queryable === true && Boolean(index.latestDefinition);
}

export async function ensureSearchIndexes(
  collection,
  { vectorIndexName, searchIndexName, textKey, embeddingModel },
  { pollIntervalMs = 5000, timeoutMs = 30 * 60 * 1000 } = {},
) {
  if (vectorIndexName === searchIndexName) {
    throw new Error('The vector and full-text search indexes must have different names.');
  }

  const expected = [
    {
      name: vectorIndexName,
      type: 'vectorSearch',
      definition: {
        fields: [
          { type: 'autoEmbed', path: textKey, model: embeddingModel, modality: 'text' },
          { type: 'filter', path: 'org_id' },
          { type: 'filter', path: 'asset_type' },
        ],
      },
    },
    {
      name: searchIndexName,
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
    },
  ];

  const existing = new Map((await collection.listSearchIndexes().toArray()).map(index => [index.name, index]));
  for (const definition of expected) {
    const index = existing.get(definition.name);
    if (index) checkIndex(index, definition);
  }
  for (const definition of expected) {
    if (!existing.has(definition.name)) {
      console.log(`Creating Atlas ${definition.type} index "${definition.name}".`);
      await collection.createSearchIndex(definition);
    }
  }

  const deadline = Date.now() + timeoutMs;
  let lastPending = '';
  while (true) {
    const indexes = new Map((await collection.listSearchIndexes().toArray()).map(index => [index.name, index]));
    const pending = [];
    for (const definition of expected) {
      const index = indexes.get(definition.name);
      if (!index || !checkIndex(index, definition)) {
        pending.push(`${definition.name}: ${index?.status || 'not yet visible'}`);
      }
    }
    if (!pending.length) {
      console.log('Both Atlas Search indexes are ready.');
      return;
    }
    const summary = pending.join(', ');
    if (Date.now() >= deadline) {
      throw new Error(`Timed out waiting for Atlas Search indexes (${summary}); check their status in Atlas and retry.`);
    }
    if (summary !== lastPending) {
      console.log(`Waiting for Atlas Search indexes: ${summary}.`);
      lastPending = summary;
    }
    await sleep(Math.min(pollIntervalMs, Math.max(0, deadline - Date.now())));
  }
}

async function main() {
  const uri = process.env.ATLAS_URI;
  if (!uri?.startsWith('mongodb://') && !uri?.startsWith('mongodb+srv://')) {
    throw new Error('Set ATLAS_URI to a MongoDB connection string.');
  }

  const database = process.env.TF_VAR_atlas_database || 'publisher';
  const collection = process.env.TF_VAR_atlas_collection || 'digital_asset_odv';
  const client = new MongoClient(uri, { serverSelectionTimeoutMS: 15000 });
  try {
    await client.connect();
    console.log(`Preparing Atlas Search indexes for ${database}.${collection}.`);
    await ensureSearchIndexes(client.db(database).collection(collection), {
      vectorIndexName: process.env.TF_VAR_atlas_vector_index || 'ask_source_text_autoembed_quickstart',
      searchIndexName: process.env.TF_VAR_atlas_search_index || 'ask_source_fulltext_quickstart',
      textKey: process.env.TF_VAR_atlas_text_key || 'text',
      embeddingModel: process.env.TF_VAR_embedding_model || 'voyage-4-lite',
    });
  } finally {
    await client.close();
  }
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  await main();
}
