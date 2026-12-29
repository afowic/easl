#!/usr/bin/env bash
# A core test file that uses the hardware codecs must have the .hardwareCodec trait on every suite.
set -euo pipefail
cd "${1:-$(dirname "$0")/..}"
status=0
while IFS= read -r file; do
  if grep -B2 -E '^(final )?(struct|class|actor) [A-Za-z]+Tests\b' "$file" | awk '
      /@Suite\(.*\.hardwareCodec/ { trait = 1 }
      /^(final )?(struct|class|actor) [A-Za-z]+Tests/ { seen = 1; if (!trait) bad = 1; trait = 0 }
      END { exit !(bad || !seen) }'; then
    echo "$file uses VideoToolbox, which can panic a Mac's kernel: put @Suite(.hardwareCodec) on its suites (HardwareCodecTrait.swift)." >&2
    status=1
  fi
done < <(grep -lE 'VTCompressionSession|VTDecompressionSession|SurfaceVideoEncoder\(|SurfaceVideoDecoder\(|SurfaceImageEncoder\(|SurfaceImageDecoder\(' Tests/CanvasCoreTests/*.swift || true)
exit $status
