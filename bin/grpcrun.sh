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

# Proto auto-discovery: if no `proto <` directive in the block, scan the
# search roots (GRPCRUN_PROTO_DIRS or worktree) for .proto files.
# Falls back silently if grpcurl can use reflection.
if [[ ${#proto_files[@]} -eq 0 ]]; then
  IFS=':' read -ra search_roots <<< "${GRPCRUN_PROTO_DIRS:-$worktree}"
  for root in "${search_roots[@]}"; do
    [[ -d "$root" ]] || continue
    while IFS= read -r p; do
      proto_files+=("$p")
    done < <(find "$root" \
      \( -name node_modules -o -name .git -o -name dist -o -name build -o -name target -o -name vendor -o -name .next -o -name .zed \) -prune \
      -o -type f -name '*.proto' -print 2>/dev/null)
  done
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

# Primary import path: the worktree root. This handles the common monorepo
# convention where protos `import "pkg/foo.proto"` relative to the repo root.
add_import_dir "$worktree"
# Plus any explicit search roots from GRPCRUN_PROTO_DIRS.
if [[ -n "${GRPCRUN_PROTO_DIRS:-}" ]]; then
  IFS=':' read -ra extra_roots <<< "$GRPCRUN_PROTO_DIRS"
  for r in "${extra_roots[@]}"; do add_import_dir "$r"; done
fi

# Then the parent dir of each .proto file as fallback (handles "imports
# relative to the proto's own directory" cases too).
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

# Pretty-print the request first, like httpyac does
echo "GRPC ${url}"
if [[ ${#headers[@]} -gt 0 ]]; then
  for h in "${headers[@]}"; do echo "$h"; done
fi
echo
echo "${body%$'\n'}"
echo
echo "─── grpcurl ───"
exec grpcurl "${args[@]}"
