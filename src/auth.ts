type CognitoTokens = {
  id_token: string;
  access_token: string;
  refresh_token?: string;
  expires_at: number;
};

declare global {
  interface Window {
    askSourceGetAccessToken?: () => Promise<string | null | undefined>;
  }
}

const domain = (import.meta.env.VITE_COGNITO_DOMAIN ?? '').replace(/\/$/, '');
const clientId = import.meta.env.VITE_COGNITO_CLIENT_ID ?? '';
const redirectUri = import.meta.env.VITE_COGNITO_REDIRECT_URI || (typeof window !== 'undefined' ? `${window.location.origin}/` : '');
const logoutUri = import.meta.env.VITE_COGNITO_LOGOUT_URI || redirectUri;
const tokenStorageKey = 'ask-source-cognito-tokens';
const verifierStorageKey = 'ask-source-cognito-verifier';
const stateStorageKey = 'ask-source-cognito-state';

export const cognitoEnabled = Boolean(domain && clientId);

function randomUrlSafe(bytes = 32): string {
  const data = crypto.getRandomValues(new Uint8Array(bytes));
  return btoa(String.fromCharCode(...data)).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

async function sha256Base64Url(value: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(value));
  return btoa(String.fromCharCode(...new Uint8Array(digest)))
    .replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

function readTokens(): CognitoTokens | null {
  try {
    const raw = sessionStorage.getItem(tokenStorageKey);
    return raw ? JSON.parse(raw) as CognitoTokens : null;
  } catch {
    return null;
  }
}

function saveTokens(tokens: Record<string, unknown>, previous?: CognitoTokens | null): CognitoTokens {
  const next: CognitoTokens = {
    id_token: String(tokens.id_token ?? previous?.id_token ?? ''),
    access_token: String(tokens.access_token ?? previous?.access_token ?? ''),
    refresh_token: String(tokens.refresh_token ?? previous?.refresh_token ?? ''),
    expires_at: Date.now() + Number(tokens.expires_in ?? 3600) * 1000,
  };
  if (!next.id_token || !next.access_token) throw new Error('Cognito did not return valid tokens.');
  sessionStorage.setItem(tokenStorageKey, JSON.stringify(next));
  return next;
}

async function postTokenForm(params: Record<string, string>): Promise<Record<string, unknown>> {
  const response = await fetch(`${domain}/oauth2/token`, {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ ...params, client_id: clientId }),
  });
  const body = await response.json() as Record<string, unknown>;
  if (!response.ok) throw new Error(String(body.error_description ?? body.error ?? 'Cognito token request failed.'));
  return body;
}

export async function initializeAuth(): Promise<boolean> {
  if (!cognitoEnabled) return false;
  const url = new URL(window.location.href);
  const code = url.searchParams.get('code');
  const returnedState = url.searchParams.get('state');
  if (url.searchParams.has('error')) {
    const description = url.searchParams.get('error_description') ?? url.searchParams.get('error');
    window.history.replaceState({}, document.title, `${url.pathname}${url.hash}`);
    throw new Error(`Cognito sign-in failed: ${description}`);
  }
  if (code) {
    const expectedState = sessionStorage.getItem(stateStorageKey);
    const verifier = sessionStorage.getItem(verifierStorageKey);
    sessionStorage.removeItem(stateStorageKey);
    sessionStorage.removeItem(verifierStorageKey);
    window.history.replaceState({}, document.title, `${url.pathname}${url.hash}`);
    if (!expectedState || returnedState !== expectedState || !verifier) {
      throw new Error('Cognito sign-in state did not match; restart sign-in.');
    }
    const tokens = await postTokenForm({
      grant_type: 'authorization_code',
      code,
      redirect_uri: redirectUri,
      code_verifier: verifier,
    });
    saveTokens(tokens);
  }
  return Boolean(readTokens()?.id_token);
}

export async function getAccessToken(): Promise<string | null> {
  if (!cognitoEnabled) {
    return (await window.askSourceGetAccessToken?.()) ?? null;
  }
  let tokens = readTokens();
  if (!tokens) return null;
  if (tokens.expires_at <= Date.now() + 60_000) {
    if (!tokens.refresh_token) {
      sessionStorage.removeItem(tokenStorageKey);
      return null;
    }
    const refreshed = await postTokenForm({ grant_type: 'refresh_token', refresh_token: tokens.refresh_token });
    tokens = saveTokens(refreshed, tokens);
  }
  // The ID token carries the immutable custom:org_id claim validated by the BFF.
  return tokens.id_token;
}

export async function startSignIn(): Promise<void> {
  if (!cognitoEnabled) throw new Error('Cognito is not configured for this build.');
  const verifier = randomUrlSafe(48);
  const state = randomUrlSafe(32);
  sessionStorage.setItem(verifierStorageKey, verifier);
  sessionStorage.setItem(stateStorageKey, state);
  const authorize = new URL(`${domain}/oauth2/authorize`);
  authorize.search = new URLSearchParams({
    response_type: 'code',
    client_id: clientId,
    redirect_uri: redirectUri,
    scope: 'openid email',
    state,
    code_challenge: await sha256Base64Url(verifier),
    code_challenge_method: 'S256',
  }).toString();
  window.location.assign(authorize.toString());
}

export function signOut(): void {
  sessionStorage.removeItem(tokenStorageKey);
  sessionStorage.removeItem(verifierStorageKey);
  sessionStorage.removeItem(stateStorageKey);
  if (!cognitoEnabled) return;
  const logout = new URL(`${domain}/logout`);
  logout.search = new URLSearchParams({ client_id: clientId, logout_uri: logoutUri }).toString();
  window.location.assign(logout.toString());
}
