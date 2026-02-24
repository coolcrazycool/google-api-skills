#!/usr/bin/env bash
set -euo pipefail

ENV_FILE="${1:-./.e2e.env}"
if [[ ! -f "$ENV_FILE" ]]; then
  echo "[FAIL] env file not found: $ENV_FILE" >&2
  exit 1
fi

# shellcheck disable=SC1090
source "$ENV_FILE"

: "${GOOGLE_ACCESS_JSON_BASE64:?GOOGLE_ACCESS_JSON_BASE64 is required}"
: "${GOOGLE_DEFAULT_SPREADSHEET_ID:?GOOGLE_DEFAULT_SPREADSHEET_ID is required}"

GOOGLE_SHEETS_API_BASE_URL="${GOOGLE_SHEETS_API_BASE_URL:-https://sheets.googleapis.com/v4}"
GOOGLE_DRIVE_API_BASE_URL="${GOOGLE_DRIVE_API_BASE_URL:-https://www.googleapis.com/drive/v3}"
GOOGLE_HTTP_TIMEOUT="${GOOGLE_HTTP_TIMEOUT:-30}"
SPREADSHEET_ID="$GOOGLE_DEFAULT_SPREADSHEET_ID"

TMP_DIR="$(mktemp -d)"
TMP_SHEET_ID=""

decode_b64_to_file() {
  local encoded="$1"
  local output_file="$2"
  if printf '%s' "$encoded" | base64 --decode >"$output_file" 2>/dev/null; then
    return 0
  fi
  if printf '%s' "$encoded" | base64 -d >"$output_file" 2>/dev/null; then
    return 0
  fi
  if printf '%s' "$encoded" | openssl base64 -d -A >"$output_file" 2>/dev/null; then
    return 0
  fi
  return 1
}

b64url() {
  openssl base64 -A | tr '+/' '-_' | tr -d '='
}

current_epoch_for_jwt() {
  local http_date parsed
  http_date="$(curl -sSI --max-time "${GOOGLE_HTTP_TIMEOUT:-30}" https://oauth2.googleapis.com/token | awk 'BEGIN{IGNORECASE=1} /^date:/{sub(/^date:[[:space:]]*/,""); print; exit}')"
  if [[ -n "$http_date" ]]; then
    parsed="$(perl -MTime::Piece -e 'my $d=$ARGV[0]; my $t=eval { Time::Piece->strptime($d, "%a, %d %b %Y %H:%M:%S %Z") }; if ($t) { print $t->epoch }' "$http_date" 2>/dev/null || true)"
    if [[ "$parsed" =~ ^[0-9]+$ ]]; then
      printf '%s\n' "$parsed"
      return 0
    fi
  fi
  date +%s
}

mint_access_token_from_sa() {
  local now iat exp header payload header_b64 payload_b64 unsigned key_file signature assertion
  local client_email token_uri private_key scopes token_response token expires_in ttl
  local sa_file

  sa_file="$(mktemp "$TMP_DIR/sa.XXXXXX.json")"
  if ! decode_b64_to_file "$GOOGLE_ACCESS_JSON_BASE64" "$sa_file"; then
    echo "[FAIL] cannot decode GOOGLE_ACCESS_JSON_BASE64" >&2
    exit 1
  fi

  client_email="$(jq -r '.client_email // empty' "$sa_file")"
  token_uri="$(jq -r '.token_uri // "https://oauth2.googleapis.com/token"' "$sa_file")"
  private_key="$(jq -r '.private_key // empty' "$sa_file")"
  if [[ -z "$client_email" || -z "$private_key" ]]; then
    echo "[FAIL] invalid service account json in GOOGLE_ACCESS_JSON_BASE64" >&2
    exit 1
  fi

  scopes="https://www.googleapis.com/auth/cloud-platform https://www.googleapis.com/auth/spreadsheets https://www.googleapis.com/auth/drive.readonly"
  now="$(current_epoch_for_jwt)"
  iat="$((now - 60))"
  exp="$((iat + 3600))"
  header='{"alg":"RS256","typ":"JWT"}'
  payload="$(jq -cn --arg iss "$client_email" --arg scope "$scopes" --arg aud "$token_uri" --argjson iat "$iat" --argjson exp "$exp" '{iss:$iss,scope:$scope,aud:$aud,iat:$iat,exp:$exp}')"
  header_b64="$(printf '%s' "$header" | b64url)"
  payload_b64="$(printf '%s' "$payload" | b64url)"
  unsigned="${header_b64}.${payload_b64}"

  key_file="$(mktemp "$TMP_DIR/key.XXXXXX.pem")"
  printf '%s\n' "$private_key" > "$key_file"
  signature="$(printf '%s' "$unsigned" | openssl dgst -sha256 -sign "$key_file" | b64url)"
  assertion="${unsigned}.${signature}"

  token_response="$(
    curl -sS --max-time "${GOOGLE_HTTP_TIMEOUT:-30}" \
      -X POST "$token_uri" \
      -H "Content-Type: application/x-www-form-urlencoded" \
      --data-urlencode "grant_type=urn:ietf:params:oauth:grant-type:jwt-bearer" \
      --data-urlencode "assertion=$assertion"
  )"

  token="$(jq -r '.access_token // empty' <<<"$token_response")"
  expires_in="$(jq -r '.expires_in // 3600' <<<"$token_response")"
  if [[ -z "$token" || "$token" == "null" ]]; then
    echo "[FAIL] cannot mint access token from service account credentials" >&2
    echo "$token_response" | jq -c '.' >&2
    exit 1
  fi

  if [[ ! "$expires_in" =~ ^[0-9]+$ ]]; then
    expires_in=3600
  fi
  ttl="$((expires_in - 60))"
  if (( ttl < 60 )); then
    ttl=60
  fi

  export GOOGLE_API_TOKEN="$token"
  export GOOGLE_API_TOKEN_EXPIRE_TIME="$((now + ttl))"
}

now_epoch="$(date +%s)"
need_refresh="false"
if [[ -z "${GOOGLE_API_TOKEN:-}" || -z "${GOOGLE_API_TOKEN_EXPIRE_TIME:-}" ]]; then
  need_refresh="true"
elif [[ ! "${GOOGLE_API_TOKEN_EXPIRE_TIME}" =~ ^[0-9]+$ ]]; then
  need_refresh="true"
elif (( now_epoch > GOOGLE_API_TOKEN_EXPIRE_TIME )); then
  need_refresh="true"
fi

if [[ "$need_refresh" == "true" ]]; then
  mint_access_token_from_sa
fi

: "${GOOGLE_API_TOKEN:?GOOGLE_API_TOKEN is required}"
: "${GOOGLE_API_TOKEN_EXPIRE_TIME:?GOOGLE_API_TOKEN_EXPIRE_TIME is required}"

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
