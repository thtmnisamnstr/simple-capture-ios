#!/bin/bash
# Third-party licences shown in Settings > About > Licenses (docs/PLAN.md M8.5), written to
# app/Resources/Licenses/licenses.json, which is committed. Run it after an engine bump or any
# change to rust/Cargo.lock, then commit the result.
#
# - Rust crates linked into the app (sc-mobile for aarch64-apple-ios, UniFFI included under
#   MPL-2.0) from cargo-about 0.9.3 offline (`--frozen`: nothing is downloaded), with the same
#   allow list as rust/deny.toml (scripts/licenses/about.toml, template licenses.json.hbs).
# - The bundled fonts' licences from engine/assets/fonts/LICENSE-<Family>-<Licence>.txt.
# - Text to speech (ADR-116) from engine/third_party/native/all, listed in voice-NOTICE.txt.
# The phone app has no FFmpeg and no gifski; the script fails if either shows up.
#
# Output: {"components": [{name, version, kind: "crate"|"font"|"voice", license, text}], "texts":
# [{license, name, text}]}; `text` indexes `texts`. Components are sorted by kind, then name.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
OUT=app/Resources/Licenses/licenses.json
command -v cargo-about >/dev/null || { echo "licenses.sh: cargo-about missing (cargo install --locked cargo-about@0.9.3 --features cli)" >&2; exit 1; }
command -v jq >/dev/null || { echo "licenses.sh: jq missing" >&2; exit 1; }
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

(cd rust && cargo about generate --frozen --fail -c ../scripts/licenses/about.toml \
    -m sc-mobile/Cargo.toml --target aarch64-apple-ios \
    -o "$TMP/rust.json" ../scripts/licenses/licenses.json.hbs)

echo '[]' >"$TMP/fonts.json"
for f in engine/assets/fonts/LICENSE-*.txt; do
    base=$(basename "$f" .txt)
    rest=${base#LICENSE-}
    family=${rest%%-*}
    lic=${rest#*-}
    case "$lic" in
        OFL) spdx=OFL-1.1; lname="SIL Open Font License 1.1" ;;
        Apache-2.0) spdx=Apache-2.0; lname="Apache License 2.0" ;;
        *) echo "licenses.sh: unknown font licence in $f" >&2; exit 1 ;;
    esac
    name=$(printf '%s' "$family" | sed -E 's/([a-z])([A-Z])/\1 \2/g')
    jq --arg name "$name" --arg spdx "$spdx" --arg lname "$lname" --rawfile text "$f" \
        '. + [{name: $name, license: $spdx, license_name: $lname, text: $text}]' \
        "$TMP/fonts.json" >"$TMP/fonts.next" && mv "$TMP/fonts.next" "$TMP/fonts.json"
done

NATIVE=engine/third_party/native/all
ORT=$(sed -nE 's/^ *ONNX Runtime ([0-9.]+),.*/\1/p' "$NATIVE/voice-NOTICE.txt")
[ -n "$ORT" ] || { echo "licenses.sh: no ONNX Runtime version in voice-NOTICE.txt" >&2; exit 1; }
echo '[]' >"$TMP/voice.json"
voice() {
    jq --arg name "$1" --arg version "$2" --arg spdx "$3" --rawfile text "$NATIVE/$4" \
        '. + [{name: $name, version: $version, license: $spdx, license_name: "\($name) (\($spdx))", text: $text}]' \
        "$TMP/voice.json" >"$TMP/voice.next" && mv "$TMP/voice.next" "$TMP/voice.json"
}
voice "What is in it" "" "Notice" voice-NOTICE.txt
voice "Kokoro-82M and misaki" "" Apache-2.0 kokoro-and-misaki-LICENSE
voice "ONNX Runtime" "$ORT" MIT onnxruntime-LICENSE
voice "ONNX Runtime third-party notices" "$ORT" "Notice" onnxruntime-ThirdPartyNotices.txt
voice Abseil "" Apache-2.0 abseil-LICENSE
voice cpuinfo "" BSD-2-Clause cpuinfo-LICENSE
voice date "" MIT date-LICENSE.txt
voice Eigen "" MPL-2.0 eigen-COPYING.MPL2
voice FlatBuffers "" Apache-2.0 flatbuffers-LICENSE
voice GSL "" MIT gsl-LICENSE
voice "JSON for Modern C++" "" MIT nlohmann-json-LICENSE.MIT
voice KleidiAI "" Apache-2.0 kleidiai-LICENSE-Apache-2.0
voice KleidiAI "" BSD-3-Clause kleidiai-LICENSE-BSD-3-Clause
voice ONNX "" Apache-2.0 onnx-LICENSE
voice "Protocol Buffers" "" BSD-3-Clause protobuf-LICENSE
voice RE2 "" BSD-3-Clause re2-LICENSE
voice SafeInt "" MIT safeint-LICENSE

mkdir -p "$(dirname "$OUT")"
jq -n --slurpfile rust "$TMP/rust.json" --slurpfile fonts "$TMP/fonts.json" --slurpfile voice "$TMP/voice.json" '
  ([$rust[0].licenses[] | {license: .id, name: .name, text: .text}]
    + [$fonts[0][], $voice[0][] | {license: .license, name: .license_name, text: .text}]
    | unique_by(.text)) as $texts
  | ($texts | to_entries | map({key: .value.text, value: .key}) | from_entries) as $index
  | {
      components: (
        ([$rust[0].licenses[] | . as $l | .crates[]
            | {name: .name, version: .version, kind: "crate", license: $l.id, text: $index[$l.text]}]
          | unique_by([.name, .version, .license])
          | sort_by(.name | ascii_downcase))
        + ([$fonts[0][] | {name: .name, version: "", kind: "font", license: .license, text: $index[.text]}]
          | sort_by(.name | ascii_downcase))
        + [$voice[0][] | {name: .name, version: .version, kind: "voice", license: .license, text: $index[.text]}]
      ),
      texts: $texts
    }' >"$OUT"

if jq -e '[.components[].name | ascii_downcase | select(test("ffmpeg|gifski"))] | length > 0' "$OUT" >/dev/null; then
    echo "licenses.sh: FFmpeg or gifski in $OUT; the phone app has neither" >&2
    exit 1
fi
jq -e '[.components[] | select(.name == "uniffi" and .license == "MPL-2.0")] | length == 1' "$OUT" >/dev/null \
    || { echo "licenses.sh: UniFFI (MPL-2.0) missing from $OUT" >&2; exit 1; }
echo "licenses.sh: wrote $OUT ($(jq '[.components[] | select(.kind == "crate")] | length' "$OUT") crates, $(jq '[.components[] | select(.kind == "font")] | length' "$OUT") fonts, $(jq '[.components[] | select(.kind == "voice")] | length' "$OUT") parts of text to speech, $(jq '.texts | length' "$OUT") licence texts)"
