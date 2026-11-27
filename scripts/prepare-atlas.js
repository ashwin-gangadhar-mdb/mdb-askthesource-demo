import { readFile } from 'node:fs/promises';
import { MongoClient } from 'mongodb';

const uri = process.env.ATLAS_URI;
const databaseName = process.env.TF_VAR_atlas_database || 'ask_source_quickstart';
const collectionName = process.env.TF_VAR_atlas_collection || 'digital_asset_odv';
const seedSamples = process.env.QUICKSTART_SEED_SAMPLE !== 'false';

if (!uri?.startsWith('mongodb')) throw new Error('Set ATLAS_URI in the ignored root .env file.');

const client = new MongoClient(uri, { serverSelectionTimeoutMS: 15000 });
try {
  await client.connect();
  const database = client.db(databaseName);
  const collectionExists = await database.listCollections({ name: collectionName }, { nameOnly: true }).hasNext();

  if (!collectionExists && !seedSamples) {
    throw new Error(`Atlas collection ${databaseName}.${collectionName} does not exist. Create/populate the publisher ODV first or enable QUICKSTART_SEED_SAMPLE.`);
  }
  if (!collectionExists) {
    await database.createCollection(collectionName);
    console.log(`Created dedicated quickstart collection ${databaseName}.${collectionName}.`);
  }

  const collection = database.collection(collectionName);
  const initialCount = await collection.countDocuments();
  if (seedSamples && initialCount === 0) {
    const indexes = await collection.listIndexes().toArray();
    const hasTenantAssetIndex = indexes.some((index) => index.key?.org_id === 1 && index.key?.asset_id === 1);
    if (!hasTenantAssetIndex) {
      await collection.createIndex({ org_id: 1, asset_id: 1 }, { unique: true, name: 'org_asset_unique' });
    }
    const samplePath = new URL('../quickstart/sample-assets.json', import.meta.url);
    const samples = JSON.parse(await readFile(samplePath, 'utf8'));
    for (const sample of samples) {
      await collection.updateOne(
        { org_id: sample.org_id, asset_id: sample.asset_id },
        { $set: sample },
        { upsert: true },
      );
    }
    console.log(`Upserted ${samples.length} clearly marked synthetic quickstart records into ${databaseName}.${collectionName}.`);
  } else if (seedSamples && initialCount > 0) {
    console.log(`Found ${initialCount} existing ODV documents; did not mix in synthetic quickstart records.`);
  }

  const count = await collection.countDocuments();
  if (!count) throw new Error(`Atlas ODV ${databaseName}.${collectionName} is empty. Load publisher records or enable QUICKSTART_SEED_SAMPLE.`);
  const doc = await collection.findOne({}, { projection: { org_id: 1, asset_id: 1, asset_type: 1, text: 1, title: 1, source_url: 1 } });
  const required = ['org_id', 'asset_id', 'asset_type', 'text', 'title', 'source_url'];
  const missing = required.filter((field) => doc?.[field] === undefined || doc[field] === null || doc[field] === '');
  if (missing.length) throw new Error(`Sample ODV document is missing required fields: ${missing.join(', ')}.`);
  console.log(`Atlas ODV check passed: ${count} documents in ${databaseName}.${collectionName}.`);
} finally {
  await client.close();
}
