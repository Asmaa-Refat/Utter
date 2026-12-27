#!/bin/zsh
# Generates English benchmark clips with macOS text-to-speech, plus reference transcripts.
# Output: Utter/bench-audio/en_{05,10,30}s.wav (16 kHz mono) and matching .txt files.
#
# Arabic clips: no Arabic TTS voice ships by default, so record your own instead —
# save e.g. bench-audio/ar_10s.wav with a matching ar_10s.txt containing what you said.
set -euo pipefail

cd "$(dirname "$0")/.."
OUT=bench-audio
mkdir -p "$OUT"

# Prefer a natural English voice if installed, otherwise the system default.
VOICE_ARGS=()
for v in "Samantha" "Daniel" "Flo (English (US))"; do
  if say -v '?' | grep -q "^${v} "; then VOICE_ARGS=(-v "$v"); break; fi
done

# make_clip NAME SPOKEN_TEXT [REFERENCE_TEXT]
# The reference is what a good dictation app should type (e.g. "2.4", "30%"), which can
# differ from the words fed to text-to-speech.
make_clip() {
  local name=$1 text=$2 reference=${3:-$2}
  print -r -- "$reference" > "$OUT/$name.txt"
  say "${VOICE_ARGS[@]}" --file-format=WAVE --data-format=LEI16@16000 -o "$OUT/$name.wav" -- "$text"
  printf '%-8s %5.1fs  %s\n' "$name" "$(afinfo "$OUT/$name.wav" | awk '/estimated duration/ {print $3}')" "$OUT/$name.wav"
}

make_clip en_05s "Can you send me the quarterly report before Friday afternoon?"

make_clip en_10s "Hi Sarah, I just reviewed the design for the new checkout page. \
The layout looks great, but the payment button should be bigger and the total price needs to be easier to see."

make_clip en_30s "Here is my update for this week. We shipped version two point four of the mobile app on Tuesday, \
and the crash rate dropped from one point two percent to under half a percent. Next, the team will focus on \
the onboarding flow, because about thirty percent of new users leave before they finish creating an account. \
I also met with the marketing team about the launch in Dubai and Riyadh, and they need final screenshots by \
the end of next week. Please let me know if you have questions or if anything is blocked." \
"Here is my update for this week. We shipped version 2.4 of the mobile app on Tuesday, \
and the crash rate dropped from 1.2% to under half a percent. Next, the team will focus on \
the onboarding flow, because about 30% of new users leave before they finish creating an account. \
I also met with the marketing team about the launch in Dubai and Riyadh, and they need final screenshots by \
the end of next week. Please let me know if you have questions or if anything is blocked."
