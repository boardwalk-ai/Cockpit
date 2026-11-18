#!/usr/bin/env bash
# End-to-end check of octoslides-api against the real services on the server:
# the shared DB, the sandbox, Gyrfalcon, the Hirara OCR hub and the models.
# Runs a temporary instance on 127.0.0.1 (dev auth, test owner "dev-e2e"),
# designs a small deck from a prompt and a photo of notes, answers the
# designer's questions, checks the file, the saved row and the lease, then
# deletes the test deck.
#
#   bash e2e.sh /opt/octoslides-api/bin/octoslides-api
set -uo pipefail
BIN=${1:-/opt/octoslides-api/bin/octoslides-api}
PORT=8798
API=http://127.0.0.1:$PORT
H="X-User-Id: e2e"
T=$(mktemp -d)
PASS=0; FAIL=0
ok()   { echo "PASS $*"; PASS=$((PASS+1)); }
bad()  { echo "FAIL $*"; FAIL=$((FAIL+1)); }
jget() { python3 -c "import sys,json; d=json.load(sys.stdin); print(eval(sys.argv[1]))" "$1"; }

set -a; . /opt/octopilot-web/.env.production; set +a
export OCTOPILOT_DATABASE_URL="$DATABASE_URL" FIREBASE_PROJECT_ID= PORT BIND=127.0.0.1 \
       OCTOSLIDES_DEV_USER_ID=00000000-0000-4000-8000-00000000e2e0 RUST_LOG=octoslides_api=info
"$BIN" > "$T/api.log" 2>&1 &
APIPID=$!
trap 'kill $APIPID 2>/dev/null; rm -rf "$T"' EXIT
for i in $(seq 1 30); do curl -fs "$API/health" >/dev/null && break; sleep 1; done
curl -fs "$API/health" | grep -q '"octopilotDb":true' && ok "health, shared DB reachable" || bad "health"

# a photo of class notes (rendered with sharp in the sandbox image)
cat > "$T/notes.js" <<'EOF'
const sharp = require("sharp");
const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="1400" height="700"><rect width="100%" height="100%" fill="#fdfcf7"/>
<text x="60" y="110" font-family="DejaVu Sans" font-size="56" fill="#222">Composting at school - notes</text>
<text x="60" y="230" font-family="DejaVu Sans" font-size="42" fill="#333">1. Our canteen throws away 40 kg of food a week</text>
<text x="60" y="320" font-family="DejaVu Sans" font-size="42" fill="#333">2. Compost is ready in about 8 weeks</text>
<text x="60" y="410" font-family="DejaVu Sans" font-size="42" fill="#333">3. Two bins cost 120 dollars in total</text></svg>`;
sharp(Buffer.from(svg)).png().toFile("/work/notes.png").then(() => console.log("ok"));
EOF
chmod 777 "$T"
docker run --rm --network none --user 10001:10001 -v "$T":/work -w /work octoslides-sandbox:2 node notes.js >/dev/null && ok "notes photo made" || bad "notes photo"

RES=$(curl -s -H "$H" -F "prompt=A short deck for my class about starting composting at our school. Use the facts in my notes photo." -F "files=@$T/notes.png;filename=notes.png" "$API/v1/decks")
ID=$(echo "$RES" | jget "d['id']" 2>/dev/null)
[ -n "$ID" ] && ok "deck created $ID" || { bad "create: $RES"; tail -20 "$T/api.log"; exit 1; }
DIR=/var/lib/octoslides/$ID
grep -qi "40 kg" "$DIR/uploads/source-1.txt" 2>/dev/null && ok "OCR read the notes photo" || bad "OCR text: $(head -c 300 "$DIR/uploads/source-1.txt" 2>/dev/null)"

curl -sN -H "$H" "$API/v1/decks/$ID/events" > "$T/events.log" &
SSEPID=$!
answered=0
for i in $(seq 1 900); do
  sleep 2
  if grep -q '"type":"complete"\|"type":"error"\|"type":"stopped"' "$T/events.log"; then break; fi
  asks=$(grep -c '"type":"ask_user"' "$T/events.log")
  if [ "$asks" -gt "$answered" ]; then
    kind=$(grep '"type":"ask_user"' "$T/events.log" | tail -1 | sed 's/^data: //' | jget "d.get('kind','other')")
    case "$kind" in slide_count) A="4 slides";; color_theme) A="Moss Ledger";; *) A="Go ahead with your best judgement.";; esac
    curl -s -H "$H" -H "Content-Type: application/json" -d "{\"answer\":\"$A\"}" "$API/v1/decks/$ID/answer" >/dev/null && echo "  answered $kind: $A"
    answered=$asks
  fi
done
kill $SSEPID 2>/dev/null
grep -q '"type":"complete"' "$T/events.log" && ok "the designer finished" || { bad "did not finish: $(grep -o '"type":"error"[^}]*' "$T/events.log" | tail -1)"; }
echo "  steps: $(grep -c '"type":"tool_started"' "$T/events.log") tools, $(grep -o '"costUsd":[0-9.]*' "$T/events.log" | tail -1)"
grep -q '"type":"outline"' "$T/events.log" && ok "outline announced" || bad "no outline"
grep -q '"type":"slides_rendered"' "$T/events.log" && ok "slides rendered" || bad "no render"
grep -q 'read_uploaded_file\|search_uploaded_files' "$T/events.log" && ok "the designer read the upload" || bad "upload not used"

curl -s -H "$H" -o "$T/deck.pptx" -w "%{http_code} %{content_type}\n" "$API/v1/decks/$ID/file" | grep -q "^200 application/vnd.openxmlformats" && ok "file downloads" || bad "file"
python3 - "$T/deck.pptx" <<'EOF' && ok "file has the badge and the deep mark" || bad "marks"
import sys, zipfile
z = zipfile.ZipFile(sys.argv[1]); n = z.namelist()
assert "ppt/media/octopilot-ai-badge.png" in n and "docProps/custom.xml" in n
s = z.read("ppt/slides/slide1.xml").decode()
assert s.count("Octopilot AI Watermark") == 1
EOF
grep -q 'Moss Ledger\|234D3C' "$DIR/build.js" && ok "the picked theme is in build.js" || echo "  note: theme colours not found literally in build.js"
curl -s -H "$H" -o /dev/null -w "%{http_code}" "$API/v1/decks/$ID/slides/1" | grep -q 200 && ok "slide image served" || bad "slide image"

LIST=$(curl -s -H "$H" "$API/v1/decks")
echo "$LIST" | grep -q "$ID" && ok "deck in the list" || bad "list"
ROW=$(psql "$DATABASE_URL" -At -c "select owner_id, status, deck_version, coalesce(runner,''), lease_until is null, jsonb_array_length(messages) from octoslides_decks where run_id = '$ID'")
echo "  row: $ROW"
echo "$ROW" | grep -q "^dev-e2e|idle|[1-9]" && ok "saved in octoslides_decks like the web" || bad "row"
echo "$ROW" | grep -q "|app|t|" && ok "lease released" || bad "lease"

# the web holds the lease: a change from the app is refused
psql "$DATABASE_URL" -qAt -c "update octoslides_decks set runner='web', lease_until=now()+interval '60 seconds' where run_id='$ID'"
CODE=$(curl -s -o "$T/r.json" -w "%{http_code}" -H "$H" -H "Content-Type: application/json" -d '{"text":"make it shorter"}' "$API/v1/decks/$ID/messages")
[ "$CODE" = 409 ] && grep -q octopilotai.app "$T/r.json" && ok "web lease respected (409)" || bad "lease not respected: $CODE $(cat "$T/r.json")"
psql "$DATABASE_URL" -qAt -c "update octoslides_decks set lease_until=null where run_id='$ID'"

curl -s -X DELETE -H "$H" "$API/v1/decks/$ID" | grep -q '"ok":true' && ok "deleted" || bad "delete"
[ ! -d "$DIR" ] && ok "folder removed" || bad "folder left"
psql "$DATABASE_URL" -qAt -c "delete from octoslides_memory where user_id = '$OCTOSLIDES_DEV_USER_ID'"
echo "== $PASS passed, $FAIL failed"
[ "$FAIL" = 0 ]
