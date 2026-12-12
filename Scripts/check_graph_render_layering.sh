#!/usr/bin/env bash
set -euo pipefail

repo_root="$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)"
cd "$repo_root"

fail() {
  printf '[check_graph_render_layering] %s\n' "$1" >&2
  exit 1
}

# Static deny-list scan over SwiftTUIGraph, the reconciliation engine. No file
# of the target may name a render-engine, phase-product or engine-context type
# as code. The compiler holds the same boundary: SwiftTUIGraph depends on
# SwiftTUIPrimitives only, so a render type is not in scope there. This scan
# runs without a toolchain, and it names the boundary in its message. See
# docs/RULES.md, "The graph names no render type".

graph_root=Sources/SwiftTUIGraph
render_root=Sources/SwiftTUICore

for directory in "$graph_root" "$render_root"; do
  [ -d "$directory" ] || fail "$directory does not exist; this check would scan nothing."
done

# ---- deny set ---------------------------------------------------------------
# Render engine / algorithm / phase-product / context / cache / index names
# that are never legitimate in graph code.  Matched as WHOLE WORDS, so
# `PlacedNode` does not match `PlacedNodeResolvedMetadata`.
deny_types=(
  MeasuredNode
  PlacedNode
  DrawNode
  RasterSurface
  RasterSurfaceFragment
  RasterPaintLayer
  CommitEffects
  CommitEffectsBuilder
  SemanticSnapshot
  SemanticExtractor
  DrawExtractor
  LayoutEngine
  Rasterizer
  RasterizationResult
  ArtifactTextPrinter
  FocusTracker
  FrameArtifacts
  LayoutPassContext
  MeasurementCache
  TextLayoutCache
  OffscreenFrameElision
  StructuralFrameIndex
  RetainedFrameIndex
  LayoutReuseSession
)

# ---- allowlist --------------------------------------------------------------
# The list is empty, and it must stay empty: no graph code names a render type.
# DO NOT add an entry to widen the boundary. Give the graph a value type of its
# own instead, as `ViewportVisibilitySummary` does for the viewport lifecycle.
# An entry is a `file|type` pair, so a shift of line numbers does not break it.
allowlist=()

is_allowlisted() {
  file=$1
  type=$2
  [ "${#allowlist[@]}" -eq 0 ] && return 1
  for entry in "${allowlist[@]}"; do
    if [ "$entry" = "$file|$type" ]; then
      return 0
    fi
  done
  return 1
}

# ---- scan -------------------------------------------------------------------
violations=()
for type in "${deny_types[@]}"; do
  # A name that no render type has any more guards nothing.
  if ! rg --quiet --glob '*.swift' \
    "\\b(struct|class|enum|actor|protocol|typealias) ${type}\\b" "$render_root"; then
    fail "$render_root declares no type named $type; correct the deny list in this script."
  fi

  while IFS= read -r hit; do
    [ -n "$hit" ] || continue
    # rg --no-heading --line-number output: path:lineno:content
    path=${hit%%:*}
    rest=${hit#*:}
    lineno=${rest%%:*}
    content=${rest#*:}

    # Left-trim so we can inspect the first non-whitespace character.
    lstripped="${content#"${content%%[![:space:]]*}"}"

    # Pure-comment lines (first non-space char is '/', i.e. // or ///) are not
    # code references — ignore them.  The repo uses only // line comments.
    case "$lstripped" in
    /*) continue ;;
    esac

    # Right-trim for a tidy report line.
    trimmed="${lstripped%"${lstripped##*[![:space:]]}"}"

    if is_allowlisted "$path" "$type"; then
      continue
    fi

    violations+=("$path:$lineno: references render-engine type '$type' — $trimmed")
  done < <(
    rg --no-heading --line-number --word-regexp --fixed-strings --glob '*.swift' \
      "$type" "$graph_root" || true
  )
done

if [ "${#violations[@]}" -gt 0 ]; then
  for v in "${violations[@]}"; do
    printf '%s\n' "$v" >&2
  done
  printf '\n' >&2
  fail "code in $graph_root must not name render-engine types.
These names belong to the render layer (SwiftTUICore) that graph code (SwiftTUIGraph) must not depend on.
Give the graph a value type of its own instead; see docs/RULES.md, 'The graph names no render type'."
fi

printf '[check_graph_render_layering] ok — %s names no render-engine types.\n' "$graph_root"
