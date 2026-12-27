#!/usr/bin/env bash
# Print the assertion text behind each failed test. xcodebuild's streamed log reports parallel-bundle
# failures as a bare "Test case ... failed", so the message only survives in the result bundle.
set -uo pipefail

bundle="${1:-}"
if [ -z "$bundle" ]; then
  echo "usage: print-test-failures.sh <path.xcresult>" >&2
  exit 2
fi

# A crashed test host only says "Test crashed with signal trap". macOS writes the reason and the stack to a crash
# report, so print those of this run: the bundle is created when the run starts.
print_crashes() {
  command -v jq >/dev/null 2>&1 || return 0
  # macOS moves a report into Retired once it is submitted.
  find "$HOME/Library/Logs/DiagnosticReports" -maxdepth 2 -newermB "$bundle" \
    \( -name 'supacode*.ips' -o -name 'xctest*.ips' \) 2>/dev/null | sort | tail -n 3 |
    while IFS= read -r report; do
      echo ""
      echo "===== crash: $(basename "$report") ====="
      # The first line is a header of its own.
      tail -n +2 "$report" | jq -r '
        . as $r
        | "\(.exception.type // "?") \(.exception.signal // "")  \(.termination.indicator // "")",
          ((.asi // {}) | to_entries[] | .value[]),
          (.threads[.faultingThread // 0]
            | "thread \(.name // .queue // "?")",
              (.frames[:40][]
                | "  \($r.usedImages[.imageIndex].name // "?")  \(.symbol // "+\(.imageOffset)")"
                  + (if .sourceFile then "  \(.sourceFile):\(.sourceLine)" else "" end)))
      ' || echo "print-test-failures: could not read '$report'."
    done
}

if [ ! -d "$bundle" ]; then
  # No bundle means xcodebuild died before writing it (compile/scheme/launch failure); the build log above is
  # the whole story. Say so instead of exiting silently, since this script exists precisely to add detail.
  echo "print-test-failures: no result bundle at '$bundle'; xcodebuild likely failed before writing it (see the log above)." >&2
  exit 0
fi

# Keep xcresulttool's own stderr: if the subcommand ever churns across an Xcode bump, that error is the only
# signal this extractor went stale, so surface it rather than blackholing it behind a silent exit.
if ! summary="$(xcrun xcresulttool get test-results summary --path "$bundle" 2>&1)"; then
  echo "print-test-failures: could not read '$bundle':" >&2
  echo "$summary" >&2
  print_crashes
  exit 0
fi

echo ""
echo "===== test failures ====="
if command -v jq >/dev/null 2>&1; then
  printf '%s' "$summary" | jq -r '
    (.testFailures // [])
    | if length == 0 then
        "No failure recorded in the result bundle: the failure is outside the test report (build, launch, or crash)."
      else
        .[] | "✘ \(.targetName // "?") / \(.testName // "?")\n\(.failureText // "(no failure text)")\n"
      end
  '
else
  printf '%s\n' "$summary"
fi
echo "========================="
print_crashes
