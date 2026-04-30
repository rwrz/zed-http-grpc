#!/usr/bin/env bash
# grpcrun: extract the gRPC request at $ROW in $FILE and run it via grpcurl.
#
# Usage: grpcrun.sh <file> <row> [worktree_root] [--dry-run]
#
# Block boundaries: lines starting with '###'.
# Within a block:
#   - skip leading comments (# or //) and blank lines
#   - 'proto < ./path.proto' lines collect proto file paths
#   - the first 'GRPC <url>' line is the request line
#   - subsequent non-blank lines until a blank are headers (Name: value)
#   - everything after the blank line is the JSON body
#
# Proto resolution (when no `proto <` directive is present):
#   1. Recursively find all .proto files under <worktree_root> (or under each
#      colon-separated dir in $GRPCRUN_PROTO_DIRS if set), skipping
#      node_modules, .git, dist, build, target, vendor, .next, .zed.
#   2. Pass each found .proto to grpcurl via -proto.
#   3. Pass the worktree_root as the PRIMARY -import-path so that imports
#      written from-the-repo-root (the typical monorepo convention) resolve.
#      Each proto's parent dir is also added as a secondary import path.
set -euo pipefail

if [[ $# -lt 2 ]]; then
  echo "usage: $0 <file> <row> [worktree_root] [--dry-run]" >&2
  exit 64
fi

file="$1"
row="$2"
worktree="${3:-${ZED_WORKTREE_ROOT:-$(pwd)}}"
dry_run="${4:-}"

if [[ ! -f "$file" ]]; then
  echo "grpcrun: file not found: $file" >&2
  exit 66
fi

# Verify grpcurl is on PATH
if ! command -v grpcurl >/dev/null 2>&1; then
  cat >&2 <<EOF
grpcrun: 'grpcurl' is not installed.
  brew install grpcurl                                         # macOS
  go install github.com/fullstorydev/grpcurl/cmd/grpcurl@latest  # any OS with Go
EOF
  exit 127
fi

# Extract the block containing $row.
# Boundaries: nearest '###' line at-or-before row, up to (not including) the next '###'.
block=$(awk -v R="$row" '
  /^###/ {
    if (NR <= R) {
      n = 0
      next
    } else {
      exit
    }
  }
  { lines[n++] = $0 }
  END { for (i = 0; i < n; i++) print lines[i] }
' "$file")

if [[ -z "$block" ]]; then
  echo "grpcrun: no request block found at row $row" >&2
  exit 65
fi

# Parse the block.
url=""
declare -a headers=()
declare -a proto_files=()
body=""
state="pre"  # pre → headers → body

while IFS= read -r line; do
  case "$state" in
    pre)
      # Skip blanks and comments
      if [[ -z "${line//[[:space:]]/}" ]]; then
        continue
      fi
      if [[ "$line" =~ ^[[:space:]]*# ]] || [[ "$line" =~ ^[[:space:]]*// ]]; then
        continue
      fi
      # proto directive
      if [[ "$line" =~ ^[[:space:]]*proto[[:space:]]*\<[[:space:]]*(.+)$ ]]; then
        proto_files+=("${BASH_REMATCH[1]}")
        continue
      fi
      # GRPC request line
      if [[ "$line" =~ ^[[:space:]]*GRPC[[:space:]]+(.+)$ ]]; then
        url="${BASH_REMATCH[1]}"
        state="headers"
        continue
      fi
      # Anything else in the pre-state we ignore (allows e.g. WEBSOCKET, GRAPHQL — not our concern here)
      ;;
    headers)
      if [[ -z "${line//[[:space:]]/}" ]]; then
        state="body"
        continue
      fi
      if [[ "$line" =~ ^[[:space:]]*# ]] || [[ "$line" =~ ^[[:space:]]*// ]]; then
        continue
      fi
      headers+=("$line")
      ;;
    body)
      body+="${line}"$'\n'
      ;;
  esac
done <<< "$block"

if [[ -z "$url" ]]; then
  echo "grpcrun: no 'GRPC <url>' line in the block at row $row" >&2
  exit 65
fi

# Strip scheme; map grpc:// → -plaintext, grpcs:// → TLS (default for grpcurl)
scheme=""
target="$url"
if [[ "$target" =~ ^grpcs:// ]]; then
  scheme="grpcs"
  target="${target#grpcs://}"
elif [[ "$target" =~ ^grpc:// ]]; then
  scheme="grpc"
  target="${target#grpc://}"
fi

# Split host[:port] from /pkg.Service/Method
host="${target%%/*}"
method_path="${target#"$host"}"
method_path="${method_path#/}"  # drop leading slash → pkg.Service/Method

if [[ -z "$method_path" || "$method_path" == "$host" ]]; then
  echo "grpcrun: malformed URL '$url' — expected grpc[s]://host/pkg.Service/Method" >&2
  exit 65
fi

# Default port: gRPC plaintext = 80, gRPC TLS = 443 — but only if user omitted one.
if [[ "$host" != *:* ]]; then
  if [[ "$scheme" == "grpcs" ]]; then
    host="${host}:443"
  else
    host="${host}:80"
  fi
fi

# Build grpcurl args
args=()
[[ "$scheme" == "grpc" ]] && args+=(-plaintext)

# Determine search roots — directories that may contain .proto files.
# Either explicit (GRPCRUN_PROTO_DIRS env var) or auto-detected.
search_roots=()

canonical() {
  # Resolve to absolute, real path. Returns empty if dir doesn't exist.
  ( cd "$1" 2>/dev/null && pwd -P ) || echo ""
}

add_search_root() {
  local p
  p=$(canonical "$1")
  [[ -z "$p" ]] && return
  if [[ "${search_roots_seen:-}" != *"|$p|"* ]]; then
    search_roots_seen="${search_roots_seen:-}|$p|"
    search_roots+=("$p")
  fi
}

if [[ -n "${GRPCRUN_PROTO_DIRS:-}" ]]; then
  IFS=':' read -ra envroots <<< "$GRPCRUN_PROTO_DIRS"
  for r in "${envroots[@]}"; do add_search_root "$r"; done
else
  # Auto-detect common layouts. Most monorepos / sibling-repo conventions
  # live under one of these.
  for p in \
    "$worktree" \
    "$worktree/protos" \
    "$worktree/proto" \
    "$worktree/api/protos" \
    "$worktree/api/proto" \
    "$worktree/schemas" \
    "$worktree/../protos" \
    "$worktree/../protos/src" \
    "$worktree/../proto" \
    "$worktree/../proto/src" \
    "$worktree/../api/proto" \
    "$worktree/../api/protos" \
  ; do
    add_search_root "$p"
  done
fi

# If the .http block had `proto <` directives, those win — explicit > implicit.
# Otherwise extract the service name from the URL and find the .proto that
# declares it. This is the key fix: pass ONLY the relevant proto, not every
# .proto in the worktree (which caused unrelated imports to break the call).
if [[ ${#proto_files[@]} -eq 0 ]]; then
  # method_path is like "pkg.SubPkg.ServiceName/MethodName" or "ServiceName/MethodName"
  service_path="${method_path%%/*}"      # strip "/MethodName"
  service_name="${service_path##*.}"     # last component → bare service name
  if [[ -n "$service_name" ]]; then
    pattern="^[[:space:]]*service[[:space:]]+${service_name}[[:space:]]*\{?"
    for root in "${search_roots[@]}"; do
      while IFS= read -r p; do
        proto_files+=("$p")
      done < <(find "$root" \
        \( -name node_modules -o -name .git -o -name dist -o -name build -o -name target -o -name vendor -o -name .next -o -name .zed \) -prune \
        -o -type f -name '*.proto' -exec grep -lE "$pattern" {} + 2>/dev/null)
      # If we found something in this root, stop looking further (closest match wins).
      [[ ${#proto_files[@]} -gt 0 ]] && break
    done
  fi
fi

# Build -import-path / -proto args.
# (Avoiding `declare -A` because macOS ships bash 3.2.)
seen_dirs=""
import_args=()
proto_args=()

add_import_dir() {
  local d="$1"
  [[ -z "$d" || ! -d "$d" ]] && return
  if [[ "$seen_dirs" != *"|$d|"* ]]; then
    seen_dirs="${seen_dirs}|$d|"
    import_args+=(-import-path "$d")
  fi
}

# All search roots become import paths, in order. This handles the common
# monorepo convention where protos `import "pkg/foo.proto"` relative to a
# proto root.
for r in "${search_roots[@]}"; do add_import_dir "$r"; done

# Then each found proto's parent dir as fallback.
for p in "${proto_files[@]:-}"; do
  [[ -z "$p" ]] && continue
  if [[ "$p" != /* ]]; then
    p="$worktree/$p"
  fi
  [[ ! -f "$p" ]] && continue
  add_import_dir "$(dirname "$p")"
  proto_args+=(-proto "$p")
done

[[ ${#import_args[@]} -gt 0 ]] && args+=("${import_args[@]}")
[[ ${#proto_args[@]} -gt 0 ]] && args+=("${proto_args[@]}")

# Headers → -H "Name: value"
# (bash 3.2 + set -u trips on empty `${arr[@]}` — guard with length check)
if [[ ${#headers[@]} -gt 0 ]]; then
  for h in "${headers[@]}"; do
    args+=(-H "$h")
  done
fi

# Body
[[ -z "$body" ]] && body="{}"
args+=(-d "$body")

# Final positional args
args+=("$host" "$method_path")

if [[ "$dry_run" == "--dry-run" ]]; then
  printf '+ grpcurl'
  for a in "${args[@]}"; do printf ' %q' "$a"; done
  printf '\n'
  exit 0
fi

# --- Colorful output ---------------------------------------------------------
# Disable colors if stdout isn't a tty or the NO_COLOR env var is set
# (https://no-color.org/). Disable JSON pretty-printing via JQ_DISABLE=1.
if [[ ! -t 1 ]] || [[ -n "${NO_COLOR:-}" ]]; then
  C_RESET="" C_BOLD="" C_DIM="" C_CYAN="" C_GREEN="" C_RED="" C_YELLOW="" C_MAGENTA=""
else
  C_RESET=$'\e[0m'
  C_BOLD=$'\e[1m'
  C_DIM=$'\e[2m'
  C_CYAN=$'\e[36m'
  C_GREEN=$'\e[32m'
  C_RED=$'\e[31m'
  C_YELLOW=$'\e[33m'
  C_MAGENTA=$'\e[35m'
fi

have_jq=0
if [[ -z "${JQ_DISABLE:-}" ]] && command -v jq >/dev/null 2>&1; then
  have_jq=1
fi

print_json_or_raw() {
  # If the input parses as JSON and jq is available, colorize it.
  # Otherwise print as-is (preserving ANSI from the source if any).
  local input="$1"
  if [[ $have_jq -eq 1 ]] && printf '%s' "$input" | jq empty >/dev/null 2>&1; then
    if [[ -n "$C_RESET" ]]; then
      printf '%s' "$input" | jq -C .
    else
      printf '%s' "$input" | jq .
    fi
  else
    printf '%s\n' "${input%$'\n'}"
  fi
}

# Request line: bold cyan method, yellow URL.
printf '%s▶ %sGRPC%s %s%s%s\n' "$C_BOLD" "$C_CYAN" "$C_RESET$C_BOLD" "$C_YELLOW" "$url" "$C_RESET"

# Headers: dim, name in magenta.
if [[ ${#headers[@]} -gt 0 ]]; then
  for h in "${headers[@]}"; do
    name="${h%%:*}"
    value="${h#*:}"
    printf '  %s%s%s:%s%s\n' "$C_MAGENTA" "$name" "$C_RESET$C_DIM" "$value" "$C_RESET"
  done
fi
echo

# Request body (pretty + colored if JSON).
if [[ -n "${body//[[:space:]]/}" ]]; then
  printf '%s──── request ────%s\n' "$C_DIM" "$C_RESET"
  print_json_or_raw "$body"
  echo
fi

# Run grpcurl. Capture so we can colorize JSON / decorate exit status.
# `if` form so `set -e` doesn't kill us when grpcurl exits non-zero.
printf '%s──── response ────%s\n' "$C_DIM" "$C_RESET"
if output=$(grpcurl "${args[@]}" 2>&1); then
  ec=0
else
  ec=$?
fi

print_json_or_raw "$output"
echo

if [[ $ec -eq 0 ]]; then
  printf '%s✓ ok%s\n' "$C_GREEN$C_BOLD" "$C_RESET"
else
  printf '%s✗ failed (exit %d)%s\n' "$C_RED$C_BOLD" "$ec" "$C_RESET"
fi
exit $ec
