import React, { useEffect, useState } from 'react';
import { createRoot } from 'react-dom/client';
import { Badge } from '@leafygreen-ui/badge';
import { Button } from '@leafygreen-ui/button';
import { Card } from '@leafygreen-ui/card';
import { TextArea } from '@leafygreen-ui/text-area';
import { Body, H1, H2, H3, Link, Overline } from '@leafygreen-ui/typography';
import { IntakePipeline } from './IntakeTracker';
import { cognitoEnabled, getAccessToken, initializeAuth, signOut, startSignIn } from './auth';
import './styles.css';

declare global {
  interface Window {
    askSourceGetAccessToken?: () => Promise<string | null | undefined>;
  }
}

type Organization = { org_id: string; name: string };
type Asset = {
  asset_id: string;
  org_id: string;
  asset_type: string;
  title: string;
  description: string;
  text: string;
  source_url: string;
  published_at?: string | null;
};
type TraceStep = { stage: string; implementation: string };
const suggestions = [
  'How did the flood plan change the coastline?',
  'Who is affected by the home buyout program?',
  'Find a marsh restoration image',
];
const apiBaseUrl = (import.meta.env.VITE_API_BASE_URL ?? '').replace(/\/$/, '');
const syntheticDataset = import.meta.env.VITE_SYNTHETIC_DATA === 'true';

async function request<T>(url: string, init?: RequestInit): Promise<T> {
  const accessToken = await getAccessToken();
  const response = await fetch(`${apiBaseUrl}${url}`, {
    ...init,
    headers: {
      'Content-Type': 'application/json',
      ...(accessToken ? { Authorization: `Bearer ${accessToken}` } : {}),
      ...init?.headers,
    },
  });
  let body: Record<string, unknown> = {};
  try {
    body = (await response.json()) as Record<string, unknown>;
  } catch {
    if (!response.ok) throw new Error(`Request failed with HTTP ${response.status}.`);
  }
  if (!response.ok) throw new Error(String(body.error ?? 'The request could not be completed.'));
  return body as T;
}

function App() {
  const [organizations, setOrganizations] = useState<Organization[]>([]);
  const [orgId, setOrgId] = useState('');
  const [mode, setMode] = useState<'answer' | 'image'>('answer');
  const [question, setQuestion] = useState('How did the flood plan change the coastline?');
  const [answer, setAnswer] = useState('');
  const [results, setResults] = useState<Asset[]>([]);
  const [runtimeTrace, setRuntimeTrace] = useState<TraceStep[]>([]);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState('');
  const [searched, setSearched] = useState(false);
  const [authStatus, setAuthStatus] = useState<'loading' | 'signed-in' | 'signed-out' | 'external'>(
    cognitoEnabled ? 'loading' : 'external',
  );

  useEffect(() => {
    void initializeAuth()
      .then((signedIn) => setAuthStatus(cognitoEnabled ? (signedIn ? 'signed-in' : 'signed-out') : 'external'))
      .catch((cause: Error) => {
        setAuthStatus(cognitoEnabled ? 'signed-out' : 'external');
        setError(cause.message);
      });
  }, []);

  useEffect(() => {
    if (cognitoEnabled && authStatus !== 'signed-in') return;
    request<Organization[]>('/api/organizations')
      .then((list) => {
        setOrganizations(list);
        setOrgId(list[0]?.org_id ?? '');
      })
      .catch((cause: Error) => setError(cause.message));
  }, [authStatus]);

  const runSearch = async (value = question, selectedMode = mode) => {
    if (!value.trim()) return;
    if (cognitoEnabled && authStatus !== 'signed-in') {
      setError('Sign in before searching this publisher’s archive.');
      return;
    }
    setBusy(true);
    setError('');
    setSearched(true);
    setQuestion(value);
    try {
      if (selectedMode === 'image') {
        const response = await request<{ results: Asset[]; trace: TraceStep[] }>(`/api/assets?q=${encodeURIComponent(value)}&type=image`);
        setResults(response.results);
        setRuntimeTrace(response.trace);
        setAnswer(response.results.length
          ? `Found ${response.results.length} image ${response.results.length === 1 ? 'asset' : 'assets'} in ${organizations.find((org) => org.org_id === orgId)?.name ?? 'this publisher'}’s archive. Open a source to inspect reuse context.`
          : 'No image assets in this publisher’s archive match that description. Try a broader visual phrase.');
      } else {
        const response = await request<{ answer: string; results: Asset[]; trace: TraceStep[] }>('/api/ask', {
          method: 'POST',
          body: JSON.stringify({ question: value }),
        });
        setAnswer(response.answer);
        setResults(response.results);
        setRuntimeTrace(response.trace);
      }
    } catch (cause) {
      setError((cause as Error).message);
      setAnswer('');
      setResults([]);
      setRuntimeTrace([]);
    } finally {
      setBusy(false);
    }
  };

  const activeOrganization = organizations.find((org) => org.org_id === orgId)?.name ?? 'Loading publisher…';

  return (
    <div className="app-shell">
      <header className="topbar">
        <a className="brand" href="#home" aria-label="Ask the Source home">
          <span className="brand-mark" aria-hidden="true"><i /><i /><i /></span>
          <span className="brand-name">ASK THE <b>SOURCE</b></span>
        </a>
        <nav className="topbar-nav" aria-label="Sections">
          <a href="#ask">Ask the archive</a>
          <a href="#add-asset">Add an asset</a>
        </nav>
        <div className="topbar-right">
          <span className="demo-status"><span className="status-dot" />AWS QUICKSTART</span>
          {cognitoEnabled && authStatus === 'signed-out' && <Button size="small" variant="primary" onClick={() => void startSignIn()}>Sign in</Button>}
          {cognitoEnabled && authStatus === 'signed-in' && <Button size="small" onClick={signOut}>Sign out</Button>}
        </div>
      </header>

      <main id="home" className="page-content">
        <section className="intro-row">
          <div className="intro-copy">
            <Overline className="kicker">THE PUBLISHER ARCHIVE, IN CONTEXT</Overline>
            <H1 className="page-title">Ask what the archive <span>knows.</span></H1>
            <Body className="intro-deck">Find the reporting behind a question. Every answer comes with a source you can open, check, and share.</Body>
          </div>
          <div className="publisher-context">
            <Overline className="field-overline">PUBLISHER CONTEXT</Overline>
            <div className="publisher-options" id="publisher-context" aria-label="Authenticated publisher">
              {organizations.map((organization) => <Badge key={organization.org_id} variant="green">{organization.name}</Badge>)}
            </div>
            <Body className="context-note"><span className="lock-mark" aria-hidden="true">▣</span> Results stay within {activeOrganization}</Body>
          </div>
        </section>

        {syntheticDataset && (
          <div className="sample-notice" role="note">
            Synthetic quickstart sample data is active. Source links use reserved example domains and are illustrative only.
          </div>
        )}

        <section id="ask" className="workbench" aria-label="Ask or search publisher archive">
          <div className="query-pane">
            <div className="section-head">
              <Overline>ASK THE ARCHIVE</Overline>
              <Badge variant="green">SOURCE-GROUNDED</Badge>
            </div>
            <H2 className="query-title">What are you looking for?</H2>
            <Body className="query-help">Ask a question or describe an image. We’ll show the reporting that supports the result.</Body>

            <div className="mode-switch" aria-label="Search mode">
              <Button size="small" variant={mode === 'answer' ? 'primary' : 'default'} aria-pressed={mode === 'answer'} onClick={() => setMode('answer')}>
                Ask a question
              </Button>
              <Button size="small" variant={mode === 'image' ? 'primary' : 'default'} aria-pressed={mode === 'image'} onClick={() => setMode('image')}>
                Find an image
              </Button>
            </div>

            <form className="ask-form" onSubmit={(event) => { event.preventDefault(); void runSearch(); }}>
              <TextArea
                id="archive-question"
                label="Question for the archive"
                className="question-input"
                placeholder={mode === 'image' ? 'Describe the image you need…' : 'Ask about a person, place, event, or issue…'}
                value={question}
                onChange={(event) => setQuestion(event.target.value)}
                onKeyDown={(event) => {
                  if (event.key === 'Enter' && (event.metaKey || event.ctrlKey)) {
                    event.preventDefault();
                    void runSearch();
                  }
                }}
                rows={3}
              />
              <div className="ask-actions">
                <Body className="key-hint">Press <kbd>⌘</kbd> + <kbd>↵</kbd> to ask</Body>
                <Button type="submit" variant="primary" isLoading={busy} loadingText="Searching…">{mode === 'image' ? 'Find assets' : 'Ask the source'}</Button>
              </div>
            </form>

            <div className="suggestions">
              <Overline className="field-overline">TRY A QUESTION</Overline>
              <div className="suggestion-list">
                {suggestions.map((suggestion) => (
                  <Button key={suggestion} className="suggestion-button" size="small" onClick={() => {
                    const imageQuery = suggestion.toLowerCase().includes('image');
                    const nextMode = imageQuery ? 'image' : 'answer';
                    setMode(nextMode);
                    void runSearch(suggestion, nextMode);
                  }}>
                    {suggestion}<span aria-hidden="true">↗</span>
                  </Button>
                ))}
              </div>
            </div>
            {error && <div className="inline-error" role="alert">{error}</div>}
          </div>

          <aside className="evidence-pane" aria-live="polite">
            <div className="evidence-heading">
              <div>
                <Overline>THE ANSWER TRAIL</Overline>
                <H3>{searched ? 'Evidence from the archive' : 'A clear path to the source'}</H3>
              </div>
              <span className="trail-stamp">{searched ? `${results.length} ${results.length === 1 ? 'SOURCE' : 'SOURCES'}` : 'LIVE PREVIEW'}</span>
            </div>

            {busy ? (
              <div className="evidence-empty"><span className="loading-mark" />Searching this publisher’s archive…</div>
            ) : searched ? (
              <>
                <Card className="answer-card">
                  <span className="answer-marker" aria-hidden="true">“</span>
                  <Body>{answer || 'No answer is available yet.'}</Body>
                </Card>
                {!!runtimeTrace.length && <div className="runtime-trace" aria-label="Simulated request path">
                  <Overline className="field-overline">REQUEST PATH · CLOUD</Overline>
                  <div className="trace-steps">{runtimeTrace.map((step) => <span className="trace-step" key={step.stage} title={step.implementation}>{step.stage}</span>)}</div>
                </div>}
                {results.length > 0 ? (
                  <div className="source-list">
                    {results.map((asset, index) => <SourceCard key={asset.asset_id} asset={asset} index={index + 1} />)}
                  </div>
                ) : (
                  <div className="no-evidence"><Badge variant="yellow">NO SUPPORTING SOURCE</Badge><Body>Try a narrower question or check another publisher’s archive.</Body></div>
                )}
              </>
            ) : (
              <div className="preview-trail">
                <Card className="preview-answer"><span className="answer-marker" aria-hidden="true">“</span><Body>Answers are assembled from reporting—not invented from a blank page.</Body></Card>
                <div className="preview-steps">
                  <div className="preview-step"><span className="step-node">1</span><div><Overline className="trail-label">RETRIEVE</Overline><Body>Search this publisher’s text and media archive</Body></div></div>
                  <div className="step-rule" />
                  <div className="preview-step"><span className="step-node">2</span><div><Overline className="trail-label">VERIFY</Overline><Body>Inspect the source links behind each result</Body></div></div>
                  <div className="step-rule" />
                  <div className="preview-step"><span className="step-node final-node">↗</span><div><Overline className="trail-label">REUSE</Overline><Body>Open the original story or asset</Body></div></div>
                </div>
                <Card className="tenant-seal"><span className="seal-icon">✓</span><Body><b>{activeOrganization}</b><br />Tenant-scoped retrieval is active</Body></Card>
              </div>
            )}
          </aside>
        </section>

        <IntakePipeline
          orgId={orgId}
          orgName={organizations.find((org) => org.org_id === orgId)?.name ?? 'this publisher'}
          canUpload={!cognitoEnabled || authStatus === 'signed-in'}
        />

        <footer className="page-footer">
          <div className="footer-rule" />
          <Body>Built for reporting that can be traced back to its source.</Body>
          <span>ASK THE SOURCE <span className="footer-dot">·</span> QUICKSTART</span>
        </footer>
      </main>
    </div>
  );
}

function SourceCard({ asset, index }: { asset: Asset; index: number }) {
  return (
    <Card as="article" className="source-card">
      <div className="source-number">0{index}</div>
      <div className="source-content">
        <div className="source-meta"><Badge variant={asset.asset_type === 'image' ? 'purple' : 'green'}>{asset.asset_type.toUpperCase()}</Badge><time>{asset.published_at ? new Date(asset.published_at).toLocaleDateString(undefined, { month: 'short', year: 'numeric' }) : 'Date unavailable'}</time></div>
        <H3>{asset.title}</H3>
        <Body>{asset.description}</Body>
        <Link href={asset.source_url} target="_blank" rel="noreferrer">Open original source <span aria-hidden="true">↗</span></Link>
      </div>
    </Card>
  );
}

createRoot(document.getElementById('root')!).render(<React.StrictMode><App /></React.StrictMode>);
