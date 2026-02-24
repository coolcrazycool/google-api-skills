#!/usr/bin/env bash
set -euo pipefail

ENV_FILE="${1:-./.e2e.env}"
if [[ ! -f "$ENV_FILE" ]]; then
  echo "[FAIL] env file not found: $ENV_FILE" >&2
  exit 1
fi

# shellcheck disable=SC1090
source "$ENV_FILE"

: "${GOOGLE_DEFAULT_SPREADSHEET_ID:?GOOGLE_DEFAULT_SPREADSHEET_ID is required}"
: "${GOOGLE_API_TOKEN:?GOOGLE_API_TOKEN is required}"

GOOGLE_SHEETS_API_BASE_URL="${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}"
GOOGLE_DRIVE_API_BASE_URL="${GOOGLE_DRIVE_API_BASE_URL:-https://www.googleapis.com/drive/v3}"
GOOGLE_HTTP_TIMEOUT="${GOOGLE_HTTP_TIMEOUT:-30}"
SPREADSHEET_ID="$GOOGLE_DEFAULT_SPREADSHEET_ID"

TMP_DIR="$(mktemp -d)"
TMP_SHEET_ID=""

cleanup() {
  local rc=$?
  if [[ -n "$TMP_SHEET_ID" ]]; then
    local del
    del="$(mktemp "$TMP_DIR/delete.XXXXXX.json")"
    jq -cn --argjson sid "$TMP_SHEET_ID" '{requests:[{deleteSheet:{sheetId:$sid}}]}' > "$del"
    curl -sS --max-time "$GOOGLE_HTTP_TIMEOUT" \
      -X POST "$GOOGLE_SHEETS_API_BASE_URL/spreadsheets/$SPREADSHEET_ID:batchUpdate" \
      -H "Authorization: Bearer $GOOGLE_API_TOKEN" \
      -H "Content-Type: application/json" \
      --data-binary "@$del" >/dev/null 2>&1 || true
  fi
  rm -rf "$TMP_DIR"
  exit $rc
}
trap cleanup EXIT

api_get() {
  local url="$1"
  curl -sS --max-time "$GOOGLE_HTTP_TIMEOUT" \
    -X GET "$url" \
    -H "Authorization: Bearer $GOOGLE_API_TOKEN"
}

api_json() {
  local method="$1"
  local url="$2"
  local payload_file="$3"
  curl -sS --max-time "$GOOGLE_HTTP_TIMEOUT" \
    -X "$method" "$url" \
    -H "Authorization: Bearer $GOOGLE_API_TOKEN" \
    -H "Content-Type: application/json" \
    --data-binary "@$payload_file"
}

assert_no_error() {
  local step="$1"
  local json="$2"
  if jq -e '.error' >/dev/null 2>&1 <<<"$json"; then
    echo "[FAIL] $step" >&2
    echo "$json" | jq -c '{error}' >&2
    exit 1
  fi
  echo "[OK] $step"
}

encode_uri() {
  jq -rn --arg v "$1" '$v|@uri'
}

extract_structure() {
  jq -c '[.sheets[].properties | {
    sheetId,
    title,
    index,
    hidden,
    rowCount:(.gridProperties.rowCount // 0),
    columnCount:(.gridProperties.columnCount // 0),
    frozenRowCount:(.gridProperties.frozenRowCount // 0),
    frozenColumnCount:(.gridProperties.frozenColumnCount // 0)
  }] | sort_by(.sheetId)'
}

# 1) Baseline structure
baseline="$(api_get "$GOOGLE_SHEETS_API_BASE_URL/spreadsheets/$SPREADSHEET_ID?includeGridData=false")"
assert_no_error "baseline metadata" "$baseline"
baseline_structure="$(extract_structure <<<"$baseline")"

# 2) Drive list spreadsheet (acceptance)
q="$(encode_uri "mimeType='application/vnd.google-apps.spreadsheet' and trashed=false")"
f="$(encode_uri "files(id,name),nextPageToken")"
drive_list="$(api_get "$GOOGLE_DRIVE_API_BASE_URL/files?q=$q&fields=$f&pageSize=5")"
assert_no_error "drive list files" "$drive_list"

# 3) Create temporary sheet
TMP_TITLE="e2e_live_$(date +%s)_$RANDOM"
add_payload="$TMP_DIR/add_sheet.json"
jq -cn --arg t "$TMP_TITLE" '{requests:[{addSheet:{properties:{title:$t,gridProperties:{rowCount:50,columnCount:8,frozenRowCount:1}}}}]}' > "$add_payload"
add_resp="$(api_json POST "$GOOGLE_SHEETS_API_BASE_URL/spreadsheets/$SPREADSHEET_ID:batchUpdate" "$add_payload")"
assert_no_error "add temporary sheet" "$add_resp"
TMP_SHEET_ID="$(jq -r '.replies[0].addSheet.properties.sheetId // empty' <<<"$add_resp")"
if [[ -z "$TMP_SHEET_ID" ]]; then
  echo "[FAIL] temporary sheet id missing" >&2
  exit 1
fi

# 4) append rows on temp sheet
append_payload="$TMP_DIR/append.json"
cat > "$append_payload" <<JSON
{"majorDimension":"ROWS","values":[["live","append","ok"],["live","append2","ok"]]}
JSON
range_enc="$(encode_uri "$TMP_TITLE!A:C")"
append_resp="$(api_json POST "$GOOGLE_SHEETS_API_BASE_URL/spreadsheets/$SPREADSHEET_ID/values/$range_enc:append?valueInputOption=USER_ENTERED&insertDataOption=INSERT_ROWS" "$append_payload")"
assert_no_error "append rows" "$append_resp"

# 5) update range on temp sheet
update_payload="$TMP_DIR/update.json"
cat > "$update_payload" <<JSON
{"range":"$TMP_TITLE!A1:C1","majorDimension":"ROWS","values":[["live","update","ok"]]}
JSON
u_range_enc="$(encode_uri "$TMP_TITLE!A1:C1")"
update_resp="$(api_json PUT "$GOOGLE_SHEETS_API_BASE_URL/spreadsheets/$SPREADSHEET_ID/values/$u_range_enc?valueInputOption=USER_ENTERED" "$update_payload")"
assert_no_error "update range" "$update_resp"

# 6) read values from temp sheet
r_range_enc="$(encode_uri "$TMP_TITLE!A1:C5")"
read_resp="$(api_get "$GOOGLE_SHEETS_API_BASE_URL/spreadsheets/$SPREADSHEET_ID/values/$r_range_enc?majorDimension=ROWS")"
assert_no_error "read values" "$read_resp"

# 7) insert row via batchUpdate
insert_payload="$TMP_DIR/insert.json"
jq -cn --argjson sid "$TMP_SHEET_ID" '{requests:[{insertDimension:{range:{sheetId:$sid,dimension:"ROWS",startIndex:2,endIndex:3},inheritFromBefore:false}}]}' > "$insert_payload"
insert_resp="$(api_json POST "$GOOGLE_SHEETS_API_BASE_URL/spreadsheets/$SPREADSHEET_ID:batchUpdate" "$insert_payload")"
assert_no_error "insert rows" "$insert_resp"

# 8) move rows via MoveDimensionRequest
move_payload="$TMP_DIR/move.json"
jq -cn --argjson sid "$TMP_SHEET_ID" '{requests:[{moveDimension:{source:{sheetId:$sid,dimension:"ROWS",startIndex:1,endIndex:2},destinationIndex:3}}]}' > "$move_payload"
move_resp="$(api_json POST "$GOOGLE_SHEETS_API_BASE_URL/spreadsheets/$SPREADSHEET_ID:batchUpdate" "$move_payload")"
assert_no_error "move rows" "$move_resp"

# 9) highlight rows via RepeatCellRequest
hl_payload="$TMP_DIR/highlight.json"
jq -cn --argjson sid "$TMP_SHEET_ID" '{requests:[{repeatCell:{range:{sheetId:$sid,startRowIndex:1,endRowIndex:3,startColumnIndex:0,endColumnIndex:5},cell:{userEnteredFormat:{backgroundColorStyle:{rgbColor:{red:1,green:0.95,blue:0.6}}}},fields:"userEnteredFormat.backgroundColorStyle"}}]}' > "$hl_payload"
hl_resp="$(api_json POST "$GOOGLE_SHEETS_API_BASE_URL/spreadsheets/$SPREADSHEET_ID:batchUpdate" "$hl_payload")"
assert_no_error "highlight rows" "$hl_resp"

# 10) delete temp sheet
delete_payload="$TMP_DIR/delete_sheet.json"
jq -cn --argjson sid "$TMP_SHEET_ID" '{requests:[{deleteSheet:{sheetId:$sid}}]}' > "$delete_payload"
del_resp="$(api_json POST "$GOOGLE_SHEETS_API_BASE_URL/spreadsheets/$SPREADSHEET_ID:batchUpdate" "$delete_payload")"
assert_no_error "delete temporary sheet" "$del_resp"
TMP_SHEET_ID=""

# 11) verify structure restored
after="$(api_get "$GOOGLE_SHEETS_API_BASE_URL/spreadsheets/$SPREADSHEET_ID?includeGridData=false")"
assert_no_error "after metadata" "$after"
after_structure="$(extract_structure <<<"$after")"
if [[ "$baseline_structure" != "$after_structure" ]]; then
  echo "[FAIL] structure changed after live integration suite" >&2
  echo "baseline=$baseline_structure" >&2
  echo "after=$after_structure" >&2
  exit 1
fi

echo "[OK] structure restored to baseline"
echo "LIVE_INTEGRATION_SUITE=PASS"
