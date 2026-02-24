# Google Sheets API Skill

OpenClaw skill for Google Sheets/Drive API using curl-only execution.

Core capabilities:
- spreadsheet metadata and values read;
- values update/append/batch update/batch clear;
- full `spreadsheets:batchUpdate` editing (sheet operations, row operations, formatting);
- safe live integration suite with baseline snapshot and structure restore check.

Current upstream API bases:
- `https://sheets.googleapis.com/v4`
- `https://www.googleapis.com/drive/v3`

## Project Layout
- `skills/google-sheets-api/SKILL.md` — main skill documentation and endpoint registry.
- `skills/google-sheets-api/agents/openai.yaml` — skill UI metadata.
- `tests/live_integration_suite.sh` — live e2e suite.
- `tests/README.md` — test execution notes.

## Requirements
- `curl`
- `jq`
- OAuth2 Bearer token for Google APIs

Required env variables in `.e2e.env`:
- `GOOGLE_API_TOKEN`
- `GOOGLE_DEFAULT_SPREADSHEET_ID`

Optional env variables:
- `GOOGLE_SHEETS_API_BASE_URL` (default: `https://sheets.googleapis.com/v4`)
- `GOOGLE_DRIVE_API_BASE_URL` (default: `https://www.googleapis.com/drive/v3`)
- `GOOGLE_HTTP_TIMEOUT` (default: `30`)

## Run Live Integration Suite
```bash
./tests/live_integration_suite.sh ./.e2e.env
```

Safety behavior:
- captures baseline spreadsheet structure;
- creates temporary sheet for mutations;
- runs append/update/read/insert/move/highlight checks;
- deletes temporary sheet;
- validates post-test structure equals baseline.

## Endpoint Coverage
Full endpoint/request registry is documented in:
- `skills/google-sheets-api/SKILL.md`

Coverage includes:
- Google Sheets A1–A8 endpoints;
- `batchUpdate.requests` B1–B13 request types;
- Google Drive C1–C2 endpoints.

## curl Examples
Examples are embedded directly in:
- `skills/google-sheets-api/SKILL.md`

This project intentionally keeps execution in curl-only format for assistant usage.

## Security
- token source is strictly `GOOGLE_API_TOKEN` env;
- no token hardcoding;
- no token logging in outputs;
- destructive operations must be explicitly confirmed by operator policy.

## Troubleshooting
- `401 UNAUTHENTICATED`: refresh OAuth access token (`ya29...`) in `.e2e.env`.
- `403 PERMISSION_DENIED`: missing scopes or no access to spreadsheet.
- `404 NOT_FOUND`: invalid spreadsheetId/sheetId/range.
- rate limits/timeouts: reduce request burst or increase timeout.

## References
- OpenClaw Skills docs: [https://docs.openclaw.ai/tools/skills](https://docs.openclaw.ai/tools/skills)
- Skill implementation doc: `skills/google-sheets-api/SKILL.md`
