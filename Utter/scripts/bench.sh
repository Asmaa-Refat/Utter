#!/bin/zsh
# Runs utter-bench for every engine on the clips in bench-audio/ and writes ../docs/benchmarks-raw.md.
# Usage: scripts/bench.sh [engine…]   (default: all engines)
set -euo pipefail

cd "$(dirname "$0")/.."
ROOT=$PWD
OUT="$ROOT/../docs/benchmarks-raw.md"
if (( $# )); then
  ENGINES=("$@")
else
  ENGINES=(whisper-large-v3-turbo whisper-small apple-speech)
fi

swift build -c release --package-path Packages/UtterKit --product utter-bench
BENCH="$(swift build -c release --package-path Packages/UtterKit --show-bin-path)/utter-bench"

EN_CLIPS=(bench-audio/en_*.wav(N))
AR_CLIPS=(bench-audio/ar_*.(wav|m4a)(N))

{
  echo "# Raw benchmark output"
  echo
  echo "Generated $(date '+%Y-%m-%d %H:%M') on $(sysctl -n machdep.cpu.brand_string), $(($(sysctl -n hw.memsize)/1073741824)) GB RAM, macOS $(sw_vers -productVersion)."
  echo
} > "$OUT"

for engine in $ENGINES; do
  if (( ${#EN_CLIPS} )); then
    echo "== $engine / English"
    "$BENCH" --engine "$engine" --lang en --markdown "$OUT" $EN_CLIPS
    if [[ $engine == whisper-* ]]; then
      echo "== $engine / English, auto-detect language"
      "$BENCH" --engine "$engine" --lang auto --runs 1 --markdown "$OUT" $EN_CLIPS
    fi
  fi
  if (( ${#AR_CLIPS} )); then
    echo "== $engine / Arabic"
    "$BENCH" --engine "$engine" --lang ar --markdown "$OUT" $AR_CLIPS || true
  fi
done

echo "Wrote $OUT"
