# Live Integration Suite

Run:

```bash
./tests/live_integration_suite.sh ./.e2e.env
```

Requirements:

- `.e2e.env` must export exactly these required variables:
  - `GOOGLE_ACCESS_JSON_BASE64`
  - `GOOGLE_DEFAULT_SPREADSHEET_ID`
- Network access to Google APIs
- `curl` and `jq`
- `openssl`

Token lifecycle:

- suite mints `GOOGLE_API_TOKEN` for scopes:
  - `https://www.googleapis.com/auth/cloud-platform`
  - `https://www.googleapis.com/auth/spreadsheets`
  - `https://www.googleapis.com/auth/drive.readonly`
- if `GOOGLE_API_TOKEN` / `GOOGLE_API_TOKEN_EXPIRE_TIME` are missing, or current time is greater than `GOOGLE_API_TOKEN_EXPIRE_TIME`, suite refreshes token and exports new values in process env.

Safety guarantees:

- snapshots spreadsheet structure before test
- runs mutations only on temporary sheet
- deletes temporary sheet in cleanup
- verifies post-test structure equals baseline
