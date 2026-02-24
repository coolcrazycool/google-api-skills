# Live Integration Suite

Run:

```bash
./tests/live_integration_suite.sh ./.e2e.env
```

Requirements:

- `.e2e.env` must export exactly these required variables:
  - `GOOGLE_API_TOKEN`
  - `GOOGLE_DEFAULT_SPREADSHEET_ID`
- Network access to Google APIs
- `curl` and `jq`

Safety guarantees:

- snapshots spreadsheet structure before test
- runs mutations only on temporary sheet
- deletes temporary sheet in cleanup
- verifies post-test structure equals baseline
