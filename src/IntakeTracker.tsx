import { useEffect, useRef, useState, type ChangeEvent, type DragEvent } from 'react';
import { Badge } from '@leafygreen-ui/badge';
import { Button } from '@leafygreen-ui/button';
import { Body, H2, Overline } from '@leafygreen-ui/typography';
import {
  MAX_UPLOAD_BYTES,
  buildStages,
  detectAssetType,
  jobStatusAfter,
  stageStatuses,
  type IntakeAssetType,
  type PipelineStage,
} from './intakePipeline';

type Run = {
  jobId: string;
  assetId: string;
  createdAt: string;
  stages: PipelineStage[];
  completed: number;
  failedIndex: number | null;
  attempts: number;
  startedAt: number[];
  finishedAt: number[];
  updatedAt: string;
};

type SelectedFile = { name: string; size: number; assetType: IntakeAssetType };

const failureMessage = 'Bedrock throttled the enrichment request (ThrottlingException).';

const randomId = (prefix: string) => `${prefix}_${crypto.randomUUID().replace(/-/g, '').slice(0, 12)}`;

function formatBytes(bytes: number) {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  return `${(bytes / 1024 / 1024).toFixed(1)} MB`;
}

const seconds = (ms: number) => `${(ms / 1000).toFixed(1)}s`;

export function IntakePipeline({ orgId, orgName, canUpload }: { orgId: string; orgName: string; canUpload: boolean }) {
  const [file, setFile] = useState<SelectedFile | null>(null);
  const [fileError, setFileError] = useState('');
  const [dragging, setDragging] = useState(false);
  const [failEnrichment, setFailEnrichment] = useState(false);
  const [run, setRun] = useState<Run | null>(null);
  const [now, setNow] = useState(() => Date.now());
  const inputRef = useRef<HTMLInputElement>(null);

  const running = !!run && run.failedIndex === null && run.completed < run.stages.length;

  useEffect(() => {
    if (!run || !running) return;
    const stage = run.stages[run.completed];
    const timer = window.setTimeout(() => {
      setRun((current) => {
        if (!current || current.jobId !== run.jobId || current.completed !== run.completed) return current;
        const finished = Date.now();
        const updatedAt = new Date(finished).toISOString();
        if (failEnrichment && stage.id === 'enrich' && current.attempts === 1) {
          return { ...current, failedIndex: current.completed, finishedAt: [...current.finishedAt, finished], updatedAt };
        }
        const completed = current.completed + 1;
        const startedAt = completed < current.stages.length ? [...current.startedAt, finished] : current.startedAt;
        return { ...current, completed, startedAt, finishedAt: [...current.finishedAt.slice(0, current.completed), finished], updatedAt };
      });
    }, stage.durationMs);
    return () => window.clearTimeout(timer);
  }, [run, running, failEnrichment]);

  useEffect(() => {
    if (!running) return;
    const interval = window.setInterval(() => setNow(Date.now()), 100);
    return () => window.clearInterval(interval);
  }, [running]);

  const chooseFile = (chosen: File | undefined) => {
    if (!chosen) return;
    const assetType = detectAssetType(chosen);
    setRun(null);
    if (!assetType) {
      setFile(null);
      setFileError(`${chosen.name} isn’t a supported file. Choose an image, video, audio file, or PDF.`);
      return;
    }
    if (chosen.size > MAX_UPLOAD_BYTES) {
      setFile(null);
      setFileError(`${chosen.name} is ${formatBytes(chosen.size)}. Choose a file under ${formatBytes(MAX_UPLOAD_BYTES)}.`);
      return;
    }
    setFileError('');
    setFile({ name: chosen.name, size: chosen.size, assetType });
  };

  const startIntake = () => {
    if (!file) return;
    const jobId = randomId('job');
    const started = Date.now();
    const createdAt = new Date(started).toISOString();
    setNow(started);
    setRun({
      jobId,
      assetId: randomId('asset'),
      createdAt,
      updatedAt: createdAt,
      stages: buildStages(file.assetType, jobId, file.name),
      completed: 0,
      failedIndex: null,
      attempts: 1,
      startedAt: [started],
      finishedAt: [],
    });
  };

  const retry = () => {
    if (!run || run.failedIndex === null) return;
    const restarted = Date.now();
    setNow(restarted);
    setRun({
      ...run,
      failedIndex: null,
      attempts: run.attempts + 1,
      startedAt: [...run.startedAt.slice(0, run.completed), restarted],
      finishedAt: run.finishedAt.slice(0, run.completed),
      updatedAt: new Date(restarted).toISOString(),
    });
  };

  const reset = () => {
    setRun(null);
    setFile(null);
    if (inputRef.current) inputRef.current.value = '';
  };

  const onDrop = (event: DragEvent<HTMLLabelElement>) => {
    event.preventDefault();
    setDragging(false);
    if (!canUpload || running) return;
    chooseFile(event.dataTransfer.files[0]);
  };

  const statuses = run ? stageStatuses(run.stages.length, run.completed, run.failedIndex) : [];
  const failed = run?.failedIndex != null;
  const complete = !!run && run.completed === run.stages.length;
  const jobStatus = run ? jobStatusAfter(run.stages, run.completed, failed) : null;
  const totalMs = run ? (complete || failed ? run.finishedAt[run.finishedAt.length - 1] : now) - run.startedAt[0] : 0;
  const currentIndex = run ? Math.min(run.failedIndex ?? run.completed, run.stages.length - 1) : 0;

  const jobDocument = run && jobStatus && file ? {
    job_id: run.jobId,
    org_id: orgId || 'resolved from the sign-in token',
    asset_id: run.assetId,
    asset_type: file.assetType,
    filename: file.name,
    status: jobStatus,
    attempts: run.attempts,
    ...(failed ? { error: failureMessage } : {}),
    created_at: run.createdAt,
    updated_at: run.updatedAt,
  } : null;

  let summary = 'Choose a file to see each stage it passes through.';
  if (run && complete) summary = `Searchable in ${orgName} after ${seconds(totalMs)}.`;
  else if (run && failed) summary = `Stopped at stage ${currentIndex + 1} of ${run.stages.length}: ${run.stages[currentIndex].label}.`;
  else if (run) summary = `Stage ${currentIndex + 1} of ${run.stages.length}: ${run.stages[currentIndex].label}.`;
  else if (file) summary = 'Ready. Start the intake to follow the job.';

  return (
    <section id="add-asset" className="intake" aria-labelledby="intake-title">
      <div className="intake-head">
        <div>
          <div className="section-head">
            <Overline>ADD TO THE ARCHIVE</Overline>
            <Badge variant="yellow">SIMULATED PIPELINE</Badge>
          </div>
          <H2 id="intake-title" className="query-title">Follow an asset into the archive</H2>
          <Body className="query-help intake-help">
            See every stage between upload and search: intake, enrichment, the Kinesis streams, Atlas Stream Processing, and indexing.
            This preview runs in your browser. The file isn’t uploaded and nothing is written to Atlas.
          </Body>
        </div>
      </div>

      <div className="intake-grid">
        <div className="intake-pane">
          <label
            className={`drop-zone${dragging ? ' dragging' : ''}${!canUpload || running ? ' disabled' : ''}`}
            onDragOver={(event) => { event.preventDefault(); if (canUpload && !running) setDragging(true); }}
            onDragLeave={() => setDragging(false)}
            onDrop={onDrop}
          >
            <input
              ref={inputRef}
              type="file"
              className="visually-hidden"
              accept="image/*,video/*,audio/*,application/pdf,.pdf"
              disabled={!canUpload || running}
              onChange={(event: ChangeEvent<HTMLInputElement>) => chooseFile(event.target.files?.[0])}
            />
            <span className="drop-icon" aria-hidden="true">↑</span>
            <span className="drop-title">{file ? 'Choose a different file' : 'Drop a file or browse'}</span>
            <span className="drop-hint">Image, video, audio, or PDF · up to {formatBytes(MAX_UPLOAD_BYTES)}</span>
          </label>
          {!canUpload && <Body className="intake-note">Sign in to add assets to this publisher’s archive.</Body>}
          {fileError && <div className="inline-error" role="alert">{fileError}</div>}

          {file && (
            <div className="file-summary">
              <Badge variant={file.assetType === 'image' ? 'purple' : 'green'}>{file.assetType.toUpperCase()}</Badge>
              <span className="file-name" title={file.name}>{file.name}</span>
              <span className="file-size">{formatBytes(file.size)}</span>
            </div>
          )}

          <label className="failure-toggle">
            <input type="checkbox" checked={failEnrichment} disabled={running} onChange={(event) => setFailEnrichment(event.target.checked)} />
            <span>Simulate an enrichment failure</span>
          </label>

          <div className="intake-actions">
            {failed ? (
              <Button variant="primary" onClick={retry}>Retry from stage {currentIndex + 1}</Button>
            ) : complete ? (
              <Button variant="primary" onClick={reset}>Add another asset</Button>
            ) : (
              <Button variant="primary" disabled={!file || !canUpload || running} isLoading={running} loadingText="Processing…" onClick={startIntake}>
                Start intake
              </Button>
            )}
            {(failed || complete) && <Button onClick={reset}>Clear</Button>}
          </div>

          <div className="job-doc" aria-label="intake_jobs document">
            <div className="job-doc-head">
              <span>intake_jobs</span>
              {jobStatus && <span className={`job-pill job-${jobStatus}`}>{jobStatus}</span>}
            </div>
            {jobDocument ? (
              <pre><code>{'{\n'}{Object.entries(jobDocument).map(([key, value], index, entries) => (
                <span key={`${key}:${String(value)}`} className="doc-line">
                  {'  '}<span className="doc-key">{key}</span>: <span className={typeof value === 'number' ? 'doc-number' : 'doc-string'}>{JSON.stringify(value)}</span>{index < entries.length - 1 ? ',' : ''}{'\n'}
                </span>
              ))}{'}'}</code></pre>
            ) : (
              <Body className="job-doc-empty">The Intake Lambda creates this document when it accepts the upload.</Body>
            )}
          </div>
        </div>

        <div className="track-pane">
          <div className="track-head">
            <div>
              <Overline className="field-overline">PIPELINE TRACKING</Overline>
              <Body className="track-summary" aria-live="polite">{summary}</Body>
            </div>
            <span className="trail-stamp">{run ? seconds(totalMs) : '8 STAGES'}</span>
          </div>
          <div className="track-meter" aria-hidden="true">
            {(run ? statuses : Array.from({ length: 8 }, () => 'waiting')).map((status, index) => <span key={index} className={`meter-${status}`} />)}
          </div>

          {run ? (
            <ol className="stage-list">
              {run.stages.map((stage, index) => {
                const status = statuses[index];
                const elapsed = status === 'running' ? now - run.startedAt[index]
                  : status === 'done' || status === 'failed' ? run.finishedAt[index] - run.startedAt[index] : null;
                return (
                  <li key={stage.id} className={`stage stage-${status}`} aria-current={status === 'running' ? 'step' : undefined}>
                    <span className="stage-node" aria-hidden="true">{status === 'done' ? '✓' : status === 'failed' ? '!' : index + 1}</span>
                    <div className="stage-body">
                      <div className="stage-title">
                        <span>{stage.label}</span>
                        <span className="stage-time">
                          {status !== 'waiting' && <span className="visually-hidden">{status}</span>}
                          {elapsed !== null ? seconds(elapsed) : status === 'waiting' ? 'Waiting' : ''}
                        </span>
                      </div>
                      <span className="stage-resource">{stage.resource}</span>
                      {(status !== 'waiting') && <span className="stage-detail">{status === 'failed' ? failureMessage : stage.detail}</span>}
                    </div>
                  </li>
                );
              })}
            </ol>
          ) : (
            <ol className="stage-list stage-preview">
              {buildStages('image', 'job', 'file').map((stage, index) => (
                <li key={stage.id} className="stage stage-waiting">
                  <span className="stage-node" aria-hidden="true">{index + 1}</span>
                  <div className="stage-body">
                    <div className="stage-title"><span>{stage.id === 'enrich' ? 'Enrich by asset type' : stage.label}</span></div>
                    <span className="stage-resource">{stage.id === 'enrich' ? 'Step Functions · image, video, audio, or PDF workflow' : stage.resource.replace(/-image(-|$)/, '-{type}$1')}</span>
                  </div>
                </li>
              ))}
            </ol>
          )}
        </div>
      </div>
    </section>
  );
}
