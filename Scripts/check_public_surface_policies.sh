#!/usr/bin/env sh

set -eu

repo_root=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
cd "$repo_root"

failures=0

fail() {
  >&2 echo "$1"
  failures=1
}

if ! rg -U -n -P --quiet -- 'nonisolated\s+init\(from decoder: any Decoder\) throws' \
  Platforms/Arguments/Sources/SwiftTUIArguments/SwiftTUICommand.swift; then
  fail "SwiftTUICommand must restate Decodable.init(from:) as a nonisolated requirement so a @MainActor conformer's synthesized Decodable conformance stays nonisolated under InferIsolatedConformances (swift-tui#6)."
fi

# Detect stored type-erasure members (AnyView and AnyScene) so each carries an
# `AnyView policy:` justification comment. The alternation covers
# `[AnyView]`/`[AnyScene]`, bare `AnyView`/`AnyScene`, and closures returning
# either; the trailing `$` anchor keeps `AnyView` from matching as a prefix of
# longer identifiers such as `AnyViewStorage`/`AnyViewModifier`.
# Known limitation: this is a single-line detector. A stored member whose type
# wraps onto the line after the colon is not matched.
stored_anyview_matches=$(
  rg -n -P \
    --glob '*.swift' \
    -- '^\s*(public|internal|package|private|fileprivate)?\s*(var|let)\s+[A-Za-z_][A-Za-z0-9_]*\s*:\s*(\[\s*Any(View|Scene)\s*\]|Any(View|Scene)\??|\([^)]*\)\s*->\s*Any(View|Scene))\s*(=\s*.+)?$' \
    Sources Platforms || true
)

if [ -n "$stored_anyview_matches" ]; then
  matched_files=$(
    printf '%s\n' "$stored_anyview_matches" |
      cut -d: -f1 |
      LC_ALL=C sort -u
  )
  OLD_IFS=$IFS
  IFS='
'
  for file in $matched_files; do
    if ! rg -n --fixed-strings --quiet -- 'AnyView policy:' "$file"; then
      fail "$file retains stored AnyView erasure but lacks an 'AnyView policy:' comment."
    fi
  done
  IFS=$OLD_IFS
fi

while IFS= read -r declaration; do
  [ -z "$declaration" ] && continue
  if rg -n --fixed-strings --quiet -- "$declaration" Sources Platforms; then
    fail "Unexpected public API seam declaration found: $declaration."
  fi
done <<'EOF'
public enum Package
public final class TaskRegistration
public final class ActionRegistry
public enum LocalKeyEvent
public final class KeyHandlerRegistry
public struct LifecycleHandlerSnapshot
public final class LifecycleRegistry
public final class TaskRegistry
public struct IDView
public struct PaddingView
public struct FrameView
public struct OverlayView
public struct BackgroundView
public struct TagValueView
EOF

while IFS= read -r symbol; do
  [ -z "$symbol" ] && continue
  if rg -n --glob '*.swift' --fixed-strings --quiet -- "$symbol" Sources Platforms; then
    fail "Retired modifier-wrapper seam reappeared in source: $symbol."
  fi
done <<'EOF'
resolveWrapperContent
withTabChildInnerContent
TabChildMetadataContributing
TransitionEffectContributing
transitionChildForProbe
EOF
while IFS= read -r doc_file; do
  [ -z "$doc_file" ] && continue
  if rg -n -P --quiet -- '(?<!`)``(?!`)' "$doc_file"; then
    fail "$doc_file still contains an empty inline-code runtime placeholder."
  fi
done <<'EOF'
README.md
docs/ARCHITECTURE.md
docs/PUBLIC-API.md
docs/HOSTS-AND-PLATFORMS.md
EOF

if ! rg -n --fixed-strings --quiet -- '`SwiftTUI`' README.md; then
  fail "README.md should name SwiftTUI explicitly."
fi

if ! rg -n --fixed-strings --quiet -- '`SwiftTUICLI`' README.md; then
  fail "README.md should name the SwiftTUICLI runner product explicitly."
fi

if ! rg -n --fixed-strings --quiet -- '`SwiftTUIWASI`' README.md; then
  fail "README.md should name the SwiftTUIWASI runner product explicitly."
fi

if [ "$failures" -ne 0 ]; then
  exit 1
fi
