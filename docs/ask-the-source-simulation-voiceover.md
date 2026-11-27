# Ask the Source simulation — voice-over

*Approximate timing for the 1:14 video. The responses and upload pipeline shown are simulated; no files are uploaded and no database records are created.*

**0:00–0:07**  
Welcome to Ask the Source, a publisher archive search demo. We’ll try two kinds of search, then follow an asset through the intake pipeline.

**0:07–0:20**  
First, ask a question in everyday language. Here, we’re asking how a flood plan changed the coastline. The demo returns a grounded answer, a request path, and sources to inspect.

**0:20–0:28**  
Now let’s look for an image. The search finds a marsh restoration photo from the North Inlet in the sample archive.

**0:28–0:39**  
Next, we’ll add an image and follow its journey. The tracker shows each stage: S3 upload, intake, Kinesis, enrichment, and the enriched stream.

**0:39–0:51**  
From there, Atlas Stream Processing shapes the record and merges it into the operational data view. Indexing makes the asset searchable. The job document updates as the stages progress.

**0:51–1:05**  
Here’s a simulated PDF failure during text extraction. The job is marked failed, and the tracker identifies where it stopped. Retry resumes from that stage and records a second attempt.

**1:05–1:14**  
The asset reaches the searchable archive. We’ll finish with one more question. This is a UI simulation—the real intake pipeline is not connected.
