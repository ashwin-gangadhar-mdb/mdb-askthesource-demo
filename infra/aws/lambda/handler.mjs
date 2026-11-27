import { invokeAgentCore } from './agentcore-client.mjs';

const claimName = process.env.ORG_CLAIM_NAME || 'org_id';
const uiOrigin = process.env.UI_ORIGIN || '';
const supportedAssetTypes = new Set(['article', 'image', 'video', 'audio', 'pdf']);

function response(statusCode, body) {
  return {
    statusCode,
    headers: {
      'content-type': 'application/json',
      ...(uiOrigin ? { 'access-control-allow-origin': uiOrigin } : {}),
      'vary': 'origin',
    },
    body: JSON.stringify(body),
  };
}

function verifiedClaims(event) {
  // API Gateway validates the JWT before invoking this function.
  return event.requestContext?.authorizer?.jwt?.claims ?? {};
}

function getTrustedOrgId(claims) {
  return String(claims[claimName] ?? claims[`custom:${claimName}`] ?? '').trim();
}

function parseBody(event) {
  if (!event.body) return {};
  const raw = event.isBase64Encoded ? Buffer.from(event.body, 'base64').toString('utf8') : event.body;
  try {
    const parsed = JSON.parse(raw);
    return parsed && typeof parsed === 'object' ? parsed : {};
  } catch {
    const error = new Error('Request body must be valid JSON.');
    error.statusCode = 400;
    throw error;
  }
}

export async function handler(event) {
  const claims = verifiedClaims(event);
  const orgId = getTrustedOrgId(claims);
  if (!orgId) return response(403, { error: 'Authenticated identity has no publisher organization claim.' });

  try {
    const route = event.routeKey ?? `${event.requestContext?.http?.method} ${event.rawPath}`;
    if (route === 'GET /api/organizations') {
      return response(200, [{ org_id: orgId, name: String(claims.org_name ?? claims.name ?? orgId) }]);
    }

    if (route === 'POST /api/ask') {
      const body = parseBody(event);
      const question = String(body.question ?? '').trim();
      if (!question) return response(400, { error: 'Enter a question to search the archive.' });
      const result = await invokeAgentCore({ question, orgId, topK: 5 });
      const results = (result.results ?? []).filter((asset) => asset.org_id === orgId);
      const citations = (result.citations ?? results.map(({ asset_id, title, source_url }) => ({ asset_id, title, source_url })))
        .filter(({ source_url }) => typeof source_url === 'string' && /^https?:\/\//.test(source_url));
      return response(200, {
        ...result,
        results,
        citations,
        trace: [
          { stage: 'API Gateway JWT authorizer', implementation: 'verified org claim' },
          { stage: 'BFF Lambda', implementation: 'bound trusted org_id; ignored browser org_id' },
          { stage: 'AgentCore Strands + SearchaaS MCP', implementation: 'remote agent and retrieval runtimes' },
        ],
      });
    }

    if (route === 'GET /api/assets') {
      const query = String(event.queryStringParameters?.q ?? '').trim();
      const type = String(event.queryStringParameters?.type ?? '').trim().toLowerCase();
      if (!query) return response(400, { error: 'Describe the asset you want to find.' });
      if (type && !supportedAssetTypes.has(type)) {
        return response(400, { error: 'Choose a supported asset type.' });
      }
      const result = await invokeAgentCore({ question: query, orgId, assetType: type || undefined, topK: 10 });
      const results = (result.results ?? []).filter((asset) => asset.org_id === orgId && (!type || asset.asset_type === type));
      return response(200, {
        results,
        total: results.length,
        trace: [{ stage: 'AgentCore + MongoDB AI Search MCP', implementation: 'upstream SearchaaS asset retrieval' }],
      });
    }

    return response(404, { error: 'Route not found.' });
  } catch (error) {
    if (error?.statusCode === 400) {
      return response(400, { error: error.message });
    }
    console.error('Ask the Source BFF failed:', error);
    return response(502, { error: 'The search agent could not complete this request.' });
  }
}
