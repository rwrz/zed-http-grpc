#!/usr/bin/env bash
# grpcrun: extract the gRPC request at $ROW in $FILE and run it via grpcurl.
#
# Usage: grpcrun.sh <file> <row> [--dry-run]
#
# Block boundaries: lines starting with '###'.
# Within a block:
#   - skip leading comments (# or //) and blank lines
#   - 'proto < ./path.proto' lines collect proto file paths
#   - the first 'GRPC <url>' line is the request line
#   - subsequent non-blank lines until a blank are headers (Name: value)
#   - everything after the blank line is the JSON body
set -euo pipefail

if [[ $# -lt 2 ]]; then
  echo "usage: $0 <file> <row> [--dry-run]" >&2
  exit 64
fi

file="$1"
row="$2"
dry_run="${3:-}"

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

# Proto auto-discovery: if no `proto <` directive in the block AND there's no
# .httpyac.json marker either way, scan the worktree for .proto files and
# pass them to grpcurl. Falls back silently if grpcurl can use reflection.
if [[ ${#proto_files[@]} -eq 0 ]]; then
  worktree="${ZED_WORKTREE_ROOT:-$(pwd)}"
  while IFS= read -r p; do
    proto_files+=("$p")
  done < <(find "$worktree" \
    \( -name node_modules -o -name .git -o -name dist -o -name build -o -name target -o -name vendor -o -name .next -o -name .zed \) -prune \
    -o -type f -name '*.proto' -print 2>/dev/null)
fi

# Add proto files + their parent dirs as import paths.
# (Avoiding `declare -A` because macOS ships bash 3.2.)
seen_dirs=""
import_args=()
proto_args=()
for p in "${proto_files[@]:-}"; do
  [[ -z "$p" ]] && continue
  if [[ "$p" != /* ]]; then
    p="${ZED_WORKTREE_ROOT:-$(pwd)}/$p"
  fi
  [[ ! -f "$p" ]] && continue
  d=$(dirname "$p")
  if [[ "$seen_dirs" != *"|$d|"* ]]; then
    seen_dirs="${seen_dirs}|$d|"
    import_args+=(-import-path "$d")
  fi
  proto_args+=(-proto "$p")
done
[[ ${#import_args[@]} -gt 0 ]] && args+=("${import_args[@]}")
[[ ${#proto_args[@]} -gt 0 ]] && args+=("${proto_args[@]}")

# Headers → -H "Name: value"
for h in "${headers[@]}"; do
  args+=(-H "$h")
done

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
for h in "${headers[@]}"; do echo "$h"; done
echo
echo "${body%$'\n'}"
echo
echo "─── grpcurl ───"
exec grpcurl "${args[@]}"
