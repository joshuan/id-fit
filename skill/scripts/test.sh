#!/bin/sh
# Takes the tool through a folder the way an agent does. Run by `make check`,
# which is also how a change to the app that breaks the tool gets noticed.
set -eu

skill=$(cd "$(dirname "$0")/.." && pwd -P)
idfit="$skill/scripts/idfit"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
folder="$work/Some Scans"
mkdir "$folder"

fail() { echo "error: $1" >&2; exit 1; }
# The command has to fail, saying this.
refuses() {
    said="$1"; shift
    if "$@" >"$work/said" 2>&1; then fail "not refused: $said"; fi
    grep -q -- "$said" "$work/said" || { cat "$work/said" >&2; fail "refused, but without saying: $said"; }
}
sums() { (cd "$folder" && shasum IMG_0412.jpg card.png contract.pdf); }

# The files the example of the format reference speaks of.
icon="$skill/../Sources/IdFit/Resources/AppIcon.icns"
sips -s format jpeg --padToHeightWidth 1448 1024 "$icon" --out "$folder/IMG_0412.jpg" >/dev/null
sips -s format png "$icon" --out "$folder/card.png" >/dev/null
cat > "$folder/contract.pdf" <<'PDF'
%PDF-1.4
1 0 obj <</Type/Catalog/Pages 2 0 R>> endobj
2 0 obj <</Type/Pages/Count 2/Kids[3 0 R 4 0 R]/MediaBox[0 0 595 842]>> endobj
3 0 obj <</Type/Page/Parent 2 0 R>> endobj
4 0 obj <</Type/Page/Parent 2 0 R>> endobj
xref
0 5
0000000000 65535 f 
0000000009 00000 n 
0000000054 00000 n 
0000000133 00000 n 
0000000176 00000 n 
trailer <</Size 5/Root 1 0 R>>
startxref
219
%%EOF
PDF
before=$(sums)

"$idfit" sources "$folder" | grep -q '"documentExists" : false' || fail "a new folder has no document"
"$idfit" view "$folder" --out "$work/scans" >/dev/null
[ "$(ls "$work/scans" | wc -l)" -eq 5 ] || fail "four scans and an overview were expected"
"$idfit" draft "$folder" --out "$work/draft.json" --detect --level >/dev/null 2>&1
"$idfit" check "$folder" "$work/draft.json" --out "$work/check" >/dev/null
refuses "outside the folder" "$idfit" view "$folder" --out "$folder/pictures"

# The example is a document the app takes as it stands.
sed -n '/^## Example/,$p' "$skill/references/format.md" | sed -n '/^```json/,/^```/p' | sed '/^```/d' > "$work/example.json"
"$idfit" check "$folder" "$work/example.json" --out "$work/example" > "$work/said"
if grep '^warning' "$work/said"; then fail "the example of the reference is not consistent"; fi
grep -q "cut contract.pdf#0 out of its PDF" "$work/said" || fail "the deleted page was not announced"

sed 's/"format"/"aspectRatio"/' "$work/example.json" > "$work/misspelt.json"
refuses "aspectRatio is not a field" "$idfit" check "$folder" "$work/misspelt.json"
sed 's/"card.png"/"cart.png"/' "$work/example.json" > "$work/elsewhere.json"
refuses "no such scan" "$idfit" check "$folder" "$work/elsewhere.json"
sed 's/"topLeft": \[0.11, 0.08\]/"topLeft": [0.95, 0.95]/' "$work/example.json" > "$work/crossed.json"
refuses "must go topLeft" "$idfit" check "$folder" "$work/crossed.json"

"$idfit" save "$folder" "$work/example.json" --not-open >/dev/null
[ -f "$folder/Some Scans.idfit" ] || fail "the document was not written"
refuses "pass --replace" "$idfit" save "$folder" "$work/example.json" --not-open
"$idfit" save "$folder" "$work/example.json" --not-open --replace >/dev/null
ls "$work"/example.previous-*.json >/dev/null || fail "the former document was not kept"

[ "$before" = "$(sums)" ] || fail "a scan was changed"
[ "$(ls "$folder" | wc -l)" -eq 4 ] || fail "something else was left in the folder"
echo "skill: ok"
