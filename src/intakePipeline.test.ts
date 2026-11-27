import assert from 'node:assert/strict';
import test from 'node:test';
import { buildStages, detectAssetType, jobStatusAfter, stageStatuses } from './intakePipeline.ts';

test('detects asset type from MIME type, then file extension', () => {
  assert.equal(detectAssetType({ name: 'scan.bin', type: 'application/pdf' }), 'pdf');
  assert.equal(detectAssetType({ name: 'clip', type: 'video/mp4' }), 'video');
  assert.equal(detectAssetType({ name: 'Interview.M4A', type: '' }), 'audio');
  assert.equal(detectAssetType({ name: 'notes.docx', type: 'application/msword' }), null);
});

test('routes enrichment, enriched stream, and stream processor by asset type', () => {
  const stages = buildStages('audio', 'job-1', 'a.mp3');
  assert.deepEqual(stages.map((stage) => stage.id), ['upload', 'accept', 'publish', 'enrich', 'enriched', 'stream', 'merge', 'index']);
  assert.match(stages[3].detail, /Transcribe/);
  assert.equal(stages[4].resource, 'Kinesis · ats-enriched-audio');
  assert.equal(stages[5].resource, 'Atlas Stream Processing · asp-audio-to-odv');
});

test('marks completed, running, failed, and waiting stages', () => {
  assert.deepEqual(stageStatuses(4, 2, null), ['done', 'done', 'running', 'waiting']);
  assert.deepEqual(stageStatuses(4, 2, 2), ['done', 'done', 'failed', 'waiting']);
  assert.deepEqual(stageStatuses(2, 2, null), ['done', 'done']);
});

test('tracks intake_jobs status through the pipeline', () => {
  const stages = buildStages('pdf', 'job-1', 'a.pdf');
  assert.equal(jobStatusAfter(stages, 1, false), null);
  assert.equal(jobStatusAfter(stages, 2, false), 'accepted');
  assert.equal(jobStatusAfter(stages, 3, false), 'processing');
  assert.equal(jobStatusAfter(stages, 7, false), 'processing');
  assert.equal(jobStatusAfter(stages, 8, false), 'complete');
  assert.equal(jobStatusAfter(stages, 3, true), 'failed');
  assert.equal(jobStatusAfter(stages, 0, true), null);
});
