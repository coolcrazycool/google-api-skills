---
name: google-sheets-api
description: Use Google Sheets and Google Drive APIs via curl-only flow for spreadsheet discovery, metadata reads, value reads/writes, row insert/move/highlight, and full spreadsheets.batchUpdate editing with strict Bearer-token security and structured error handling.
metadata: {"openclaw":{"requires":{"bins":["curl","jq","openssl"],"env":["GOOGLE_ACCESS_JSON_BASE64"]},"primaryEnv":"GOOGLE_ACCESS_JSON_BASE64"}}
---

# Google Sheets API Skill (curl-only)

## Purpose

Use this skill to perform complete Google Sheets operations through direct `curl` requests only:

- read spreadsheet metadata and values;
- update/append/clear values;
- create/rename/delete/resize/freeze sheets;
- insert/delete/move/append dimensions;
- highlight rows and apply formatting;
- execute advanced full-editing workflows through `spreadsheets:batchUpdate`.

## Environment Contract

Required:

- `GOOGLE_ACCESS_JSON_BASE64` (Service Account JSON encoded in base64)

Optional defaults:

- `GOOGLE_SHEETS_API_BASE_URL=https://sheets.googleapis.com/v4`
- `GOOGLE_DRIVE_API_BASE_URL=https://www.googleapis.com/drive/v3`
- `GOOGLE_DEFAULT_SPREADSHEET_ID=<empty>`
- `GOOGLE_HTTP_TIMEOUT=30`
- `GOOGLE_API_TOKEN=<session cache>`
- `GOOGLE_API_TOKEN_EXPIRE_TIME=<session cache unix epoch>`

Recommended helper vars for requests:

- `SPREADSHEET_ID` (explicit id, or use `GOOGLE_DEFAULT_SPREADSHEET_ID`)
- `SHEET_ID` (numeric sheet id)

## Token Source Policy (strict)

1. Use `GOOGLE_ACCESS_JSON_BASE64` as the mandatory credential source.
2. Do not accept credential material from CLI flags, payload JSON, or hardcoded literals.
3. Mint `GOOGLE_API_TOKEN` and `GOOGLE_API_TOKEN_EXPIRE_TIME` from service-account JWT flow for scopes:
   - `https://www.googleapis.com/auth/cloud-platform`
   - `https://www.googleapis.com/auth/spreadsheets`
   - `https://www.googleapis.com/auth/drive.readonly`
4. Refresh token when:
   - `GOOGLE_API_TOKEN` is missing, or
   - `GOOGLE_API_TOKEN_EXPIRE_TIME` is missing, or
   - current time > `GOOGLE_API_TOKEN_EXPIRE_TIME`.
5. Before every API call, check token presence:

```bash
test -n "${GOOGLE_API_TOKEN:-}" || { echo "missing GOOGLE_API_TOKEN"; exit 1; }
```

6. Use header only in this form:

```bash
-H "Authorization: Bearer ${GOOGLE_API_TOKEN}"
```

7. Never print `${GOOGLE_API_TOKEN}` in logs, error traces, or assistant-visible output.

## Requirements

1. Use API calls via `curl` only in this skill.
2. Do not use local `.sh` wrappers for API execution in skill instructions.
3. Never hardcode token or document ids in reusable instructions.
4. Never print Bearer token in logs or user-visible outputs.

## Core Execution Rules

1. Add `Authorization: Bearer $GOOGLE_API_TOKEN` to every request.
2. Add `Content-Type: application/json` to every non-GET request.
3. Validate required env/ids before request execution.
4. For `401` or `403`: stop sequence immediately.
5. For destructive operations (`batchClear`, sheet/dimension delete): require explicit user confirmation.
6. Prefer batch APIs to minimize request count.

## Standard Response Envelope (for assistant output)

Success envelope:

```json
{
  "ok": true,
  "action": "append_rows",
  "message": "success",
  "result": {},
  "error": null
}
```

Error envelope:

```json
{
  "ok": false,
  "action": "move_rows",
  "message": "error",
  "result": {},
  "error": {
    "code": "config_error|unauthorized|forbidden|bad_request|not_found|rate_limited|server_error|timeout",
    "details": "..."
  }
}
```

## Endpoint Registry

### A) Google Sheets API

#### A1. `GET /spreadsheets/{spreadsheetId}`

What it does:

- returns spreadsheet metadata, sheet list, and grid properties.

Use cases:

- discover `sheetId`, sheet names, row/column sizing, freeze settings.

Input:

- path: `spreadsheetId`
- query: `includeGridData` (default `false`)

Output:

- `Spreadsheet` resource.

curl:

```bash
curl -sS --max-time "${GOOGLE_HTTP_TIMEOUT:-30}" \
  -X GET "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}?includeGridData=false" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}"
```

#### A2. `GET /spreadsheets/{spreadsheetId}/values/{range}`

What it does:

- reads values from an A1 range.

Use cases:

- fetch rows/cells for reporting, validation, or downstream logic.

Input:

- path: `spreadsheetId`, `range`
- optional query: `majorDimension`, `valueRenderOption`

Output:

- `ValueRange`.

curl:

```bash
curl -sS --max-time "${GOOGLE_HTTP_TIMEOUT:-30}" \
  -X GET "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}/values/Sheet1!A1:C10?majorDimension=ROWS&valueRenderOption=UNFORMATTED_VALUE" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}"
```

#### A3. `GET /spreadsheets/{spreadsheetId}/values:batchGet`

What it does:

- reads multiple ranges in one request.

Use cases:

- fast multi-block reads for dashboards and summaries.

Input:

- path: `spreadsheetId`
- query: repeated `ranges`, optional render options.

Output:

- `valueRanges[]`.

curl:

```bash
curl -sS --max-time "${GOOGLE_HTTP_TIMEOUT:-30}" \
  -X GET "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}/values:batchGet?ranges=Sheet1!A1:A10&ranges=Sheet1!C1:C10" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}"
```

#### A4. `PUT /spreadsheets/{spreadsheetId}/values/{range}`

What it does:

- overwrites the target range values.

Use cases:

- update fixed data block or header.

Input:

- path: `spreadsheetId`, `range`
- query: `valueInputOption`
- body: `ValueRange` (`range`, `majorDimension`, `values`)

Output:

- `UpdateValuesResponse`.

curl:

```bash
curl -sS --max-time "${GOOGLE_HTTP_TIMEOUT:-30}" \
  -X PUT "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}/values/Sheet1!A1:C2?valueInputOption=USER_ENTERED" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" \
  -H "Content-Type: application/json" \
  --data '{"range":"Sheet1!A1:C2","majorDimension":"ROWS","values":[["id","name","status"],["1","Alice","active"]]}'
```

#### A5. `POST /spreadsheets/{spreadsheetId}/values/{range}:append`

What it does:

- appends rows to table tail.

Use cases:

- event logs, append-only records.

Input:

- path: `spreadsheetId`, `range`
- query: `valueInputOption`, optional `insertDataOption`
- body: `ValueRange`.

Output:

- `AppendValuesResponse`.

curl:

```bash
curl -sS --max-time "${GOOGLE_HTTP_TIMEOUT:-30}" \
  -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}/values/Sheet1!A:C:append?valueInputOption=USER_ENTERED&insertDataOption=INSERT_ROWS" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" \
  -H "Content-Type: application/json" \
  --data '{"majorDimension":"ROWS","values":[["2","Bob","pending"],["3","Carol","active"]]}'
```

#### A6. `POST /spreadsheets/{spreadsheetId}/values:batchUpdate`

What it does:

- updates multiple ranges in one values request.

Use cases:

- coordinated multi-block writes.

Input:

- body: `valueInputOption`, `data[]`.

Output:

- `BatchUpdateValuesResponse`.

curl:

```bash
curl -sS --max-time "${GOOGLE_HTTP_TIMEOUT:-30}" \
  -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}/values:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" \
  -H "Content-Type: application/json" \
  --data '{"valueInputOption":"USER_ENTERED","data":[{"range":"Sheet1!A2:C2","majorDimension":"ROWS","values":[["10","Delta","active"]]},{"range":"Sheet1!A3:C3","majorDimension":"ROWS","values":[["11","Echo","paused"]]}]}'
```

#### A7. `POST /spreadsheets/{spreadsheetId}/values:batchClear`

What it does:

- clears values in ranges while preserving formatting.

Use cases:

- reset staging ranges without deleting styles.

Input:

- body: `ranges[]`.

Output:

- `clearedRanges`.

curl (requires explicit confirmation by operator):

```bash
curl -sS --max-time "${GOOGLE_HTTP_TIMEOUT:-30}" \
  -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}/values:batchClear" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" \
  -H "Content-Type: application/json" \
  --data '{"ranges":["Sheet1!A2:C100","Sheet1!E2:E100"]}'
```

#### A8. `POST /spreadsheets/{spreadsheetId}:batchUpdate`

What it does:

- universal editing endpoint for structure, formatting, filters, sorting, and more.

Use cases:

- create/delete sheets, row operations, style changes, conditional formats.

Input:

- body: `requests[]` with one or many request types.

Output:

- `replies[]`, optional `updatedSpreadsheet`.

curl template:

```bash
curl -sS --max-time "${GOOGLE_HTTP_TIMEOUT:-30}" \
  -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" \
  -H "Content-Type: application/json" \
  --data '{"requests":[{...}]}'
```

### B) `batchUpdate.requests` (required request types)

#### B1. `AddSheetRequest`

What it does: creates a new sheet.

Use cases: isolated staging/data-entry tabs.

Input: `properties.title`, optional `gridProperties`.

Output: `replies[].addSheet.properties.sheetId`.

curl:

```bash
curl -sS -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" -H "Content-Type: application/json" \
  --data '{"requests":[{"addSheet":{"properties":{"title":"NewSheet","gridProperties":{"rowCount":1000,"columnCount":26,"frozenRowCount":1}}}}]}'
```

#### B2. `DeleteSheetRequest` (destructive)

What it does: deletes an entire sheet.

Use cases: remove temporary/test sheet after validation.

Input: `sheetId`.

Output: empty reply object.

curl:

```bash
curl -sS -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" -H "Content-Type: application/json" \
  --data '{"requests":[{"deleteSheet":{"sheetId":123456789}}]}'
```

#### B3. `UpdateSheetPropertiesRequest`

What it does: renames/resizes/freezes/hides sheet properties.

Use cases: standardize tab layout.

Input: `properties` + `fields` mask.

Output: empty reply object.

curl:

```bash
curl -sS -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" -H "Content-Type: application/json" \
  --data '{"requests":[{"updateSheetProperties":{"properties":{"sheetId":0,"title":"RenamedSheet","gridProperties":{"frozenRowCount":1,"columnCount":30},"hidden":false},"fields":"title,gridProperties.frozenRowCount,gridProperties.columnCount,hidden"}}]}'
```

#### B4. `InsertDimensionRequest`

What it does: inserts rows/columns.

Use cases: reserve space for new records.

Input: `range.sheetId`, `dimension`, `startIndex`, `endIndex`, optional `inheritFromBefore`.

Output: empty reply object.

curl:

```bash
curl -sS -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" -H "Content-Type: application/json" \
  --data '{"requests":[{"insertDimension":{"range":{"sheetId":0,"dimension":"ROWS","startIndex":5,"endIndex":10},"inheritFromBefore":false}}]}'
```

#### B5. `DeleteDimensionRequest` (destructive)

What it does: deletes rows/columns.

Use cases: remove obsolete blocks.

Input: `range` with sheetId/dimension/start/end.

Output: empty reply object.

curl:

```bash
curl -sS -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" -H "Content-Type: application/json" \
  --data '{"requests":[{"deleteDimension":{"range":{"sheetId":0,"dimension":"ROWS","startIndex":20,"endIndex":25}}}]}'
```

#### B6. `MoveDimensionRequest` (explicit row move requirement)

What it does: moves rows/columns.

Use cases: reorder queue/backlog rows.

Input:

- `source.sheetId`
- `source.dimension=ROWS`
- `source.startIndex`, `source.endIndex`
- `destinationIndex`

Output: empty reply object.

curl:

```bash
curl -sS -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" -H "Content-Type: application/json" \
  --data '{"requests":[{"moveDimension":{"source":{"sheetId":0,"dimension":"ROWS","startIndex":2,"endIndex":4},"destinationIndex":10}}]}'
```

#### B7. `AppendDimensionRequest`

What it does: appends N rows/columns at sheet end.

Use cases: expand sheet capacity.

Input: `sheetId`, `dimension`, `length`.

Output: empty reply object.

curl:

```bash
curl -sS -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" -H "Content-Type: application/json" \
  --data '{"requests":[{"appendDimension":{"sheetId":0,"dimension":"ROWS","length":100}}]}'
```

#### B8. `RepeatCellRequest` (explicit highlight requirement)

What it does: formats a range (including row highlighting).

Use cases: status highlighting and visual cues.

Input:

- `range.startRowIndex/endRowIndex`
- `cell.userEnteredFormat.backgroundColorStyle` or `backgroundColor`
- `fields` set accordingly.

Output: empty reply object.

curl (`backgroundColorStyle`):

```bash
curl -sS -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" -H "Content-Type: application/json" \
  --data '{"requests":[{"repeatCell":{"range":{"sheetId":0,"startRowIndex":1,"endRowIndex":4,"startColumnIndex":0,"endColumnIndex":26},"cell":{"userEnteredFormat":{"backgroundColorStyle":{"rgbColor":{"red":1,"green":0.95,"blue":0.6}}}},"fields":"userEnteredFormat.backgroundColorStyle"}}]}'
```

#### B9. `UpdateCellsRequest`

What it does: granular cell-level value + format updates.

Use cases: precise cell patches with format control.

Input: `start`, `rows[].values[]`, `fields` mask.

Output: empty reply object.

curl:

```bash
curl -sS -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" -H "Content-Type: application/json" \
  --data '{"requests":[{"updateCells":{"start":{"sheetId":0,"rowIndex":1,"columnIndex":0},"rows":[{"values":[{"userEnteredValue":{"stringValue":"Hello"},"userEnteredFormat":{"textFormat":{"bold":true}}}]}],"fields":"userEnteredValue,userEnteredFormat.textFormat.bold"}}]}'
```

#### B10. `AutoResizeDimensionsRequest`

What it does: auto-sizes columns/rows.

Use cases: normalize width after content refresh.

Input: `dimensions.sheetId`, `dimension`, `startIndex`, `endIndex`.

Output: empty reply object.

curl:

```bash
curl -sS -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" -H "Content-Type: application/json" \
  --data '{"requests":[{"autoResizeDimensions":{"dimensions":{"sheetId":0,"dimension":"COLUMNS","startIndex":0,"endIndex":10}}}]}'
```

#### B11. `SortRangeRequest`

What it does: sorts rows within range.

Use cases: ordering by id/date/priority.

Input: `range`, `sortSpecs[]`.

Output: empty reply object.

curl:

```bash
curl -sS -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" -H "Content-Type: application/json" \
  --data '{"requests":[{"sortRange":{"range":{"sheetId":0,"startRowIndex":1,"endRowIndex":100,"startColumnIndex":0,"endColumnIndex":5},"sortSpecs":[{"dimensionIndex":0,"sortOrder":"ASCENDING"}]}}]}'
```

#### B12. `SetBasicFilterRequest` / `ClearBasicFilterRequest`

What it does: applies or removes basic filter.

Use cases: temporary views for manual triage.

Input: filter range or target sheetId.

Output: empty reply object.

curl:

```bash
curl -sS -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" -H "Content-Type: application/json" \
  --data '{"requests":[{"setBasicFilter":{"filter":{"range":{"sheetId":0,"startRowIndex":0,"startColumnIndex":0,"endColumnIndex":5}}}},{"clearBasicFilter":{"sheetId":0}}]}'
```

#### B13. Conditional format requests (`AddConditionalFormatRuleRequest` / `UpdateConditionalFormatRuleRequest` / `DeleteConditionalFormatRuleRequest`)

What it does: creates, edits, removes conditional formatting rules.

Use cases: visual state indicators for SLA/status columns.

Input: rule range, condition, format, index management.

Output: empty reply objects.

curl:

```bash
curl -sS -X POST "${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}/spreadsheets/${SPREADSHEET_ID}:batchUpdate" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}" -H "Content-Type: application/json" \
  --data '{"requests":[{"addConditionalFormatRule":{"rule":{"ranges":[{"sheetId":0,"startRowIndex":1,"endRowIndex":100,"startColumnIndex":2,"endColumnIndex":3}],"booleanRule":{"condition":{"type":"TEXT_EQ","values":[{"userEnteredValue":"active"}]},"format":{"backgroundColor":{"red":0.8,"green":1,"blue":0.8}}}},"index":0}},{"updateConditionalFormatRule":{"index":0,"rule":{"ranges":[{"sheetId":0,"startRowIndex":1,"endRowIndex":100,"startColumnIndex":2,"endColumnIndex":3}],"booleanRule":{"condition":{"type":"TEXT_EQ","values":[{"userEnteredValue":"paused"}]},"format":{"backgroundColor":{"red":1,"green":0.9,"blue":0.7}}}},"newIndex":0}},{"deleteConditionalFormatRule":{"index":0}}]}'
```

### C) Google Drive API

#### C1. `GET /files`

What it does:

- returns files list, including Google Sheets docs.

Use cases:

- find spreadsheets by name/folder/time.

Input:

- query `q`, `fields`, `pageSize`.

Output:

- file metadata list.

curl:

```bash
curl -sS --max-time "${GOOGLE_HTTP_TIMEOUT:-30}" \
  -X GET "${GOOGLE_DRIVE_API_BASE_URL:-https://www.googleapis.com/drive/v3}/files?q=mimeType='application/vnd.google-apps.spreadsheet' and trashed=false&fields=files(id,name,mimeType,modifiedTime),nextPageToken&pageSize=20" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}"
```

#### C2. `GET /files/{fileId}`

What it does:

- returns file metadata for one file.

Use cases:

- show document context before values read/edit.

Input:

- path `fileId`, optional `fields`.

Output:

- `File` resource.

curl:

```bash
curl -sS --max-time "${GOOGLE_HTTP_TIMEOUT:-30}" \
  -X GET "${GOOGLE_DRIVE_API_BASE_URL:-https://www.googleapis.com/drive/v3}/files/${FILE_ID}?fields=id,name,mimeType,owners,modifiedTime" \
  -H "Authorization: Bearer ${GOOGLE_API_TOKEN}"
```

## Error Handling Policy

- `400` -> `bad_request` (return invalid field details).
- `401` -> `unauthorized` (stop immediately).
- `403` -> `forbidden` (stop immediately).
- `404` -> `not_found`.
- `429` -> backoff + 1 retry.
- `5xx` -> 1 retry for idempotent operations.
- timeout/network failure -> `timeout`.

## Guardrails

1. Never print full headers or bearer token.
2. Require explicit confirmation before destructive requests.
3. Validate JSON payload before sending.
4. Prefer `batchGet`/`batchUpdate` to reduce API calls.
5. Keep user-facing output structured via standard envelope.

## Fallback Policy

1. If one endpoint fails with `bad_request`, reduce payload to minimal valid request and retry once.
2. If `batchUpdate` fails, isolate failing request by sending one request per call for diagnosis.
3. If rate-limited repeatedly, reduce request burst and combine operations.
4. Do not switch to Python/Node for request execution in this skill path.

## When Not To Use This Skill

1. No OAuth2 Bearer token is available.
2. Task requires interactive UI workflows instead of API operations.
3. Task targets non-Drive/non-Sheets Google APIs.

## Troubleshooting

1. `unauthorized`: token invalid/expired or not OAuth2 access token.
2. `forbidden`: missing scopes or missing file permissions.
3. `not_found`: wrong spreadsheetId/fileId/sheetId/range.
4. `bad_request`: malformed JSON body or inconsistent range.
5. `rate_limited`: reduce frequency and batch calls.
6. `timeout`: increase timeout and verify network path.

## Best Practices

1. Read metadata first, then capture `sheetId` before structural edits.
2. Group value writes with `values:batchUpdate`.
3. Group structural edits in one `spreadsheets:batchUpdate` transaction.
4. Use temporary sheet for E2E write tests and remove it after verification.
5. Keep destructive operations explicit and reversible.

## Smoke-test Checklist (10+)

1. List spreadsheets via Drive (`GET /files`).
2. Get file metadata (`GET /files/{fileId}`).
3. Get spreadsheet metadata (`GET /spreadsheets/{spreadsheetId}`).
4. Read one range (`GET values/{range}`).
5. Read many ranges (`GET values:batchGet`).
6. Update one range (`PUT values/{range}`).
7. Append rows (`POST values/{range}:append`).
8. Update many ranges (`POST values:batchUpdate`).
9. Insert rows (`InsertDimensionRequest`).
10. Move rows (`MoveDimensionRequest`).
11. Highlight rows (`RepeatCellRequest`).
12. Clear values with explicit confirmation (`values:batchClear`).
13. Validate mapping of `400/401/403/404/429/5xx/timeout`.

## Live Integration Suite

Use this repository script for full live regression against a real spreadsheet while preserving structure:

```bash
./tests/live_integration_suite.sh ./.e2e.env
```

`.e2e.env` must define:

- `GOOGLE_ACCESS_JSON_BASE64`
- `GOOGLE_DEFAULT_SPREADSHEET_ID`

Session cache (managed by suite when token is minted/refreshed):

- `GOOGLE_API_TOKEN`
- `GOOGLE_API_TOKEN_EXPIRE_TIME`

Suite behavior:

1. Snapshot baseline structure.
2. Create temporary sheet.
3. Execute read/write/insert/move/highlight checks on temporary sheet.
4. Delete temporary sheet.
5. Verify structure is restored to baseline.
