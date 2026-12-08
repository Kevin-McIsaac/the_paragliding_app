#!/usr/bin/env bash
#
# Run tests faster than a plain `flutter test`.
#
#   bin/test.sh                     # every test file, slowest first
#   bin/test.sh changed             # only tests related to the working-tree changes
#   bin/test.sh test/foo_test.dart  # pass any arguments straight to `flutter test`
#
# Why this exists: `flutter test` starts files in alphabetical order and gives
# each its own process that recompiles the app. The slowest files then start last
# and set the wall clock. Ordering them first, and oversubscribing the workers,
# cut a full run from ~105s to ~65-70s on an 8-core box.
#
# Options:
#   TEST_JOBS=8        workers to use. Default is twice the core count: the
#                      compiler and the test processes leave cores idle.
#   TEST_FULL_RUN=0    with `changed`, do not fall back to the full suite when
#                      no test maps to the changes.
#
# The per-file order is learned from the previous run and cached in
# the_paragliding_app/.dart_tool/test-timings.txt. Delete that file to reset it.
#
# Run from anywhere. Paths you pass are relative to the_paragliding_app/, the
# directory `flutter test` normally runs from.

set -euo pipefail

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_DIR="$REPO_ROOT/the_paragliding_app"
TIMINGS="$APP_DIR/.dart_tool/test-timings.txt"
RESULTS="$APP_DIR/build/test-results.json"
JOBS="${TEST_JOBS:-$(( $(nproc 2>/dev/null || echo 4) * 2 ))}"

if ! command -v flutter >/dev/null 2>&1; then
  echo "flutter is not on PATH. Add it, or load the flutter-dev skill." >&2
  exit 1
fi

# Only pay for a pub resolution when the manifest moved. `--no-pub` on every
# run below would otherwise hide a new dependency until the build failed.
ensure_dependencies() {
  local config="$APP_DIR/.dart_tool/package_config.json"
  if [[ ! -f "$config" ]] \
    || [[ "$APP_DIR/pubspec.yaml" -nt "$config" ]] \
    || [[ "$APP_DIR/pubspec.lock" -nt "$config" ]]; then
    ( cd "$APP_DIR" && flutter pub get )
  fi
}

# Slowest first. Files from the previous run keep their measured time. New files
# follow, largest source file first, which is only a guess: the import graph,
# not the line count, decides compile cost.
order_files() {
  local -A seen=()
  local ms path

  if [[ -f "$TIMINGS" ]]; then
    while read -r ms path; do
      [[ -n "${path:-}" && -f "$APP_DIR/$path" ]] || continue
      printf '%s\n' "$path"
      seen["$path"]=1
    done < <(sort -rn "$TIMINGS")
  fi

  while read -r ms path; do
    [[ -z "${path:-}" || -n "${seen[$path]:-}" ]] && continue
    printf '%s\n' "$path"
  done < <(
    cd "$APP_DIR"
    for f in test/*_test.dart; do
      [[ -f "$f" ]] || continue
      printf '%s %s\n' "$(stat -c%s "$f")" "$f"
    done | sort -rn
  )
}

# Store what each file cost, so the next run starts the expensive ones first.
record_timings() {
  [[ -f "$RESULTS" ]] || return 0
  command -v python3 >/dev/null 2>&1 || return 0
  mkdir -p "$(dirname "$TIMINGS")"
  python3 - "$RESULTS" "$TIMINGS" <<'PY'
import json, sys

results, out = sys.argv[1], sys.argv[2]
suite_path, test_suite, started, total = {}, {}, {}, {}

for line in open(results):
    try:
        event = json.loads(line)
    except ValueError:
        continue
    kind = event.get("type")
    if kind == "suite":
        suite_path[event["suite"]["id"]] = event["suite"]["path"]
    elif kind == "testStart":
        test = event["test"]
        started[test["id"]] = event.get("time", 0)
        test_suite[test["id"]] = test["suiteID"]
    elif kind == "testDone":
        test_id = event["testID"]
        if test_id not in started:
            continue
        suite_id = test_suite.get(test_id)
        total[suite_id] = total.get(suite_id, 0) + event.get("time", 0) - started[test_id]

rows = []
for suite_id, millis in total.items():
    path = suite_path.get(suite_id, "")
    if "/test/" not in path:
        continue
    rows.append((millis, "test/" + path.split("/test/", 1)[1]))

rows.sort(reverse=True)
with open(out, "w") as handle:
    for millis, path in rows:
        handle.write(f"{millis} {path}\n")
PY
}

# Print the test files a change touches, or explain why there are none.
# Exit 0: printed a selection. Exit 1: nothing changed. Exit 2: no test maps to
# the change. Exit 3: a manifest or asset changed, so only the full suite proves
# anything.
changed_tests() {
  local changed=() path tail base
  local -A selected=()
  local full=0

  while IFS= read -r path; do
    [[ -n "$path" ]] && changed+=("$path")
  done < <({
    git -C "$REPO_ROOT" status --porcelain=v1 --untracked-files=all -- the_paragliding_app
    if git -C "$REPO_ROOT" rev-parse --verify --quiet origin/main >/dev/null; then
      git -C "$REPO_ROOT" diff --name-only origin/main...HEAD -- the_paragliding_app
    fi
  } | sed -e 's/^...//' -e 's/^.* -> //' -e 's|^the_paragliding_app/||')

  if [[ ${#changed[@]} -eq 0 ]]; then
    return 1
  fi

  for path in "${changed[@]}"; do
    case "$path" in
      test/*_test.dart)
        selected["$path"]=1
        ;;
      lib/*.dart)
        tail="${path#lib/}"
        while IFS= read -r base; do
          [[ -n "$base" ]] && selected["${base#"$APP_DIR/"}"]=1
        done < <(grep -rlF "$tail" "$APP_DIR/test" 2>/dev/null || true)
        ;;
      pubspec.yaml | pubspec.lock | assets/*)
        full=1
        ;;
    esac
  done

  if [[ $full -eq 1 ]]; then
    return 3
  fi
  if [[ ${#selected[@]} -eq 0 ]]; then
    return 2
  fi
  printf '%s\n' "${!selected[@]}" | sort
}

ensure_dependencies

if [[ "${1:-}" == "changed" ]]; then
  shift
  if selection=$(changed_tests); then
    rc=0
  else
    rc=$?
  fi
  mapfile -t FILES <<< "$selection"

  case "$rc" in
    0) : ;;
    1)
      echo "No working-tree changes under the_paragliding_app/ - nothing to run." >&2
      exit 0
      ;;
    2)
      if [[ "${TEST_FULL_RUN:-1}" != "1" ]]; then
        echo "No test imports the changed files. Run: bin/test.sh" >&2
        exit 0
      fi
      echo "No test imports the changed files - running the full suite." >&2
      mapfile -t FILES < <(order_files)
      ;;
    3)
      echo "A manifest or asset changed - running the full suite." >&2
      mapfile -t FILES < <(order_files)
      ;;
  esac

  echo "Running ${#FILES[@]} test file(s):" >&2
  printf '  %s\n' "${FILES[@]}" >&2
  ( cd "$APP_DIR" && flutter test --no-pub -j "$JOBS" "${FILES[@]}" "$@" )
  exit 0
fi

if [[ $# -gt 0 ]]; then
  ( cd "$APP_DIR" && flutter test --no-pub -j "$JOBS" "$@" )
  exit 0
fi

mkdir -p "$APP_DIR/build"
mapfile -t FILES < <(order_files)
echo "Running ${#FILES[@]} test files, -j $JOBS, slowest first." >&2
( cd "$APP_DIR" && flutter test --no-pub -j "$JOBS" \
    --file-reporter="json:$RESULTS" "${FILES[@]}" )
record_timings
