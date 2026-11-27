export type IntakeAssetType = 'image' | 'video' | 'audio' | 'pdf';
export type StageStatus = 'waiting' | 'running' | 'done' | 'failed';
export type JobStatus = 'accepted' | 'processing' | 'complete' | 'failed';

export type PipelineStage = {
  id: string;
  label: string;
  resource: string;
  detail: string;
  durationMs: number;
  // intake_jobs.status changes applied when the stage starts or finishes.
  statusOnStart?: JobStatus;
  statusOnDone?: JobStatus;
};

export const MAX_UPLOAD_BYTES = 200 * 1024 * 1024;

const extensionTypes: Record<string, IntakeAssetType> = {
  jpg: 'image', jpeg: 'image', png: 'image', gif: 'image', webp: 'image', heic: 'image',
  mp4: 'video', mov: 'video', webm: 'video', m4v: 'video',
  mp3: 'audio', wav: 'audio', m4a: 'audio', aac: 'audio', flac: 'audio', ogg: 'audio',
  pdf: 'pdf',
};

export function detectAssetType(file: { name: string; type: string }): IntakeAssetType | null {
  const mime = file.type.toLowerCase();
  if (mime === 'application/pdf') return 'pdf';
  const family = mime.split('/')[0];
  if (family === 'image' || family === 'video' || family === 'audio') return family;
  const extension = file.name.toLowerCase().split('.').pop() ?? '';
  return extensionTypes[extension] ?? null;
}

const enrichment: Record<IntakeAssetType, { label: string; detail: string }> = {
  image: { label: 'Describe and embed the image', detail: 'Bedrock writes a caption · Titan embed-image-v1 creates the image vector' },
  video: { label: 'Transcribe and embed frames', detail: 'Amazon Transcribe speech-to-text · Titan frame embeddings' },
  audio: { label: 'Transcribe the audio', detail: 'Amazon Transcribe speech-to-text' },
  pdf: { label: 'Extract text from pages', detail: 'Amazon Textract extraction · optional Titan page embeddings' },
};

const indexes: Record<IntakeAssetType, string> = {
  image: 'Image vector index (Titan) + Atlas Search full-text',
  video: 'autoEmbed voyage-4-lite text vectors + Atlas Search full-text',
  audio: 'autoEmbed voyage-4-lite text vectors + Atlas Search full-text',
  pdf: 'autoEmbed voyage-4-lite text vectors + Atlas Search full-text',
};

export function buildStages(assetType: IntakeAssetType, jobId: string, filename: string): PipelineStage[] {
  return [
    { id: 'upload', label: 'Upload to S3', resource: 'Amazon S3 · presigned PUT', detail: `uploads/${jobId}/${filename}`, durationMs: 1400 },
    { id: 'accept', label: 'Accept the intake job', resource: 'Intake Lambda · POST /intake', detail: `HTTP 202 · job_id ${jobId} saved to intake_jobs`, durationMs: 900, statusOnDone: 'accepted' },
    { id: 'publish', label: 'Publish to the intake stream', resource: 'Kinesis · ats-intake-jobs', detail: `Partition key ${jobId} · routed by asset_type=${assetType}`, durationMs: 1000 },
    { id: 'enrich', label: enrichment[assetType].label, resource: `Step Functions · ${assetType} workflow`, detail: enrichment[assetType].detail, durationMs: 3200, statusOnStart: 'processing' },
    { id: 'enriched', label: 'Write the enriched record', resource: `Kinesis · ats-enriched-${assetType}`, detail: 'Enhanced fan-out delivers the record to Atlas', durationMs: 1000 },
    { id: 'stream', label: 'Run the stream processor', resource: `Atlas Stream Processing · asp-${assetType}-to-odv`, detail: 'Validates the record and shapes it to the ODV schema', durationMs: 1500 },
    { id: 'merge', label: 'Merge into the archive', resource: 'MongoDB Atlas · digital_asset_odv', detail: '$merge on asset_id · whenMatched: merge', durationMs: 1100 },
    { id: 'index', label: 'Make it searchable', resource: 'Atlas Vector Search + Atlas Search', detail: indexes[assetType], durationMs: 2000, statusOnDone: 'complete' },
  ];
}

export function stageStatuses(stageCount: number, completed: number, failedIndex: number | null): StageStatus[] {
  return Array.from({ length: stageCount }, (_, index) => {
    if (index < completed) return 'done';
    if (failedIndex === index) return 'failed';
    if (index === completed && failedIndex === null) return 'running';
    return 'waiting';
  });
}

// Returns null until the intake job document exists.
export function jobStatusAfter(stages: PipelineStage[], completed: number, failed: boolean): JobStatus | null {
  let status: JobStatus | null = null;
  for (const [index, stage] of stages.entries()) {
    if (index > completed) break;
    if (status && stage.statusOnStart) status = stage.statusOnStart;
    if (index < completed && stage.statusOnDone) status = stage.statusOnDone;
  }
  return status && failed ? 'failed' : status;
}
