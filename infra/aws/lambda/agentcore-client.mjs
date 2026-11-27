import { randomUUID } from 'node:crypto';
import { InvokeAgentRuntimeCommand, BedrockAgentCoreClient } from '@aws-sdk/client-bedrock-agentcore';

const clientsByRegion = new Map();

function getAgentCoreClient() {
  const region = process.env.AWS_REGION || process.env.AWS_DEFAULT_REGION || 'us-east-1';
  let client = clientsByRegion.get(region);
  if (!client) {
    client = new BedrockAgentCoreClient({ region });
    clientsByRegion.set(region, client);
  }
  return client;
}

export function parseRuntimeResponse(body) {
  try {
    const parsed = JSON.parse(body);
    if (parsed && typeof parsed === 'object') {
      return parsed.output && typeof parsed.output === 'object' ? parsed.output : parsed;
    }
    return { answer: String(parsed ?? '') };
  } catch {
    const events = body.split(/\r?\n/).filter((line) => line.startsWith('data: ')).map((line) => line.slice(6));
    let answer = '';
    for (const event of events) {
      try {
        const parsed = JSON.parse(event);
        if (parsed && typeof parsed === 'object') {
          if (parsed.type === 'text-delta') answer += parsed.delta ?? '';
          if (parsed.answer) return parsed;
        }
      } catch {
        answer += event;
      }
    }
    return { answer: answer || body };
  }
}

export async function invokeAgentCore({ question, orgId, assetType, topK = 5 }) {
  const agentRuntimeArn = process.env.AGENTCORE_AGENT_ARN;
  if (!agentRuntimeArn) throw new Error('AGENTCORE_AGENT_ARN is not configured.');
  const response = await getAgentCoreClient().send(new InvokeAgentRuntimeCommand({
    agentRuntimeArn,
    runtimeSessionId: randomUUID(),
    payload: Buffer.from(JSON.stringify({
      question,
      trusted_org_id: orgId,
      trusted_asset_type: assetType,
      top_k: topK,
    })),
    contentType: 'application/json',
    accept: 'application/json',
  }));
  if (!response.response) throw new Error('AgentCore returned an empty response stream.');
  const body = await response.response.transformToString();
  return parseRuntimeResponse(body);
}
