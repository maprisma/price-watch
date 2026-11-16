#!/usr/bin/env bash
# Screenshots for the manual: flutter_app/test/manual_shots_test.dart (a widget test with demo data,
# real fonts, no network, temp folders) in every language, into docs/manual/images/<lang>/*.png.
#   docs/manual/shots.sh [lang ...]
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$here/../.." && pwd)
langs=("$@"); [ ${#langs[@]} -gt 0 ] || langs=(en de es fr it nl pl pt)
for lang in "${langs[@]}"; do
  out="$here/images/$lang"; rm -rf "$out"; mkdir -p "$out"
  (cd "$repo/flutter_app" && MAPRISMA_SHOTS="$out" MAPRISMA_SHOT_LANG="$lang" timeout 600 flutter test test/manual_shots_test.dart >/dev/null)
  echo "$lang: $(ls "$out" | wc -l) pictures"
done
