# Transcripts: one JSONL file per day

**Question.** Where and how to store the text?

**Decision.** `~/Library/Application Support/Earshot/Transcripts/YYYY-MM-DD.jsonl`, one utterance per line:
`{"id","start","end","source":"mic|system","lang","speaker","text"}`. "The last 30 minutes" reads one or two files;
"forget the last 5 minutes" rewrites one file. The retention period (30 days by default) removes old files at launch and
once a day.

**Why not SQLite/SwiftData/Core Data.** The volume is small (a workday of talk is hundreds of KB) and every query is by
time. Files can be read, deleted, backed up or given to another program, and there are no schema migrations.

**Encryption.** None of our own: the data is in the home folder, on a disk with FileVault. If it is ever needed, files
can be encrypted with a key from the Keychain without changing the line format.
