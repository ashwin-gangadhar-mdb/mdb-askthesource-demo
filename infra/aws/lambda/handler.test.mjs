import assert from 'node:assert/strict';
import test from 'node:test';
import { handler } from './handler.mjs';

const event = (routeKey, claims, extra = {}) => ({
  routeKey,
  requestContext: { authorizer: { jwt: { claims } } },
  ...extra,
});

test('rejects a request without a verified organization claim', async () => {
  const result = await handler(event('POST /api/ask', {}, { body: JSON.stringify({ question: 'test', org_id: 'attacker' }) }));
  assert.equal(result.statusCode, 403);
});

test('returns only the organization from the validated JWT', async () => {
  const result = await handler(event('GET /api/organizations', { 'custom:org_id': 'coastline-daily', email: 'reader@example.com' }));
  assert.equal(result.statusCode, 200);
  assert.deepEqual(JSON.parse(result.body), [{ org_id: 'coastline-daily', name: 'coastline-daily' }]);
});

test('rejects malformed JSON as a client error', async () => {
  const result = await handler(event('POST /api/ask', { org_id: 'coastline-daily' }, { body: '{invalid' }));
  assert.equal(result.statusCode, 400);
});

test('validates media type before invoking the agent', async () => {
  const result = await handler(event('GET /api/assets', { org_id: 'coastline-daily' }, {
    queryStringParameters: { q: 'flood', type: 'not-a-media-type' },
  }));
  assert.equal(result.statusCode, 400);
});
