# HTTP & gRPC Client — Zed extension

Run JetBrains-style `.http` request files directly from Zed, with first-class
support for **gRPC**, plus the standard HTTP verbs, WebSocket, and GraphQL.

This extension forks [`tie304/zed-http`](https://github.com/tie304/zed-http) and
its underlying [tree-sitter grammar](https://github.com/rest-nvim/tree-sitter-http)
to add the `GRPC`, `WEBSOCKET`, `GRAPHQL` request kinds and `grpc://` /
`grpcs://` schemes that JetBrains' HTTP Client supports but the upstream
grammar does not.

## Features

- ✅ Syntax highlighting for HTTP, gRPC, WebSocket, GraphQL request lines
- ✅ Highlighting works inside JSON/XML/GraphQL bodies (language injection)
- ✅ Empty `{}` / `[]` bodies parse cleanly (common in gRPC pings)
- ✅ Quoted/equals-containing header values like `x-experiments: "k=v"` parse
  cleanly (upstream rejected them)
- ✅ Gutter "Run" button on every request, including gRPC
- ✅ "Run all" task for whole-file batches
- ✅ Variable interpolation: `@var = …` then `{{var}}`

## Installation

1. In Zed, run **`zed: install dev extension`** from the command palette.
2. Pick this folder.
3. Open a `.http` or `.rest` file — you should see syntax highlighting and a
   "▶ Run" affordance in the gutter on every request line.

## Running requests

The extension dispatches requests to the right runner based on the request
method, via two runnable tags:

| Method | Runner | Tag |
|---|---|---|
| `GET`, `POST`, `PUT`, `DELETE`, `PATCH`, `HEAD`, `OPTIONS`, `TRACE`, `CONNECT`, `LIST`, `GRAPHQL`, `WEBSOCKET` | [`httpyac`](https://httpyac.github.io/) (via `npx`) | `http-request` |
| `GRPC` | [`grpcurl`](https://github.com/fullstorydev/grpcurl) | `grpc-request` |

Click the gutter "Run" button on any request — the right tool is invoked
automatically.

### Why two runners?

Because httpyac's gRPC support has rough edges (it doesn't recognize
`grpcs://` and produces opaque errors when proto files are missing), we use
the gRPC-native [`grpcurl`](https://github.com/fullstorydev/grpcurl) for
gRPC requests. httpyac remains the runner for everything else where it
shines (rich variable interpolation, HTTP, GraphQL, response handlers).

### Installing the runners

**httpyac** — nothing to do. The shipped tasks invoke `npx --yes httpyac`,
which downloads httpyac on first run and caches it. If you'd rather skip
the npx overhead: `npm install -g httpyac`.

**grpcurl** — install once on your machine:

```bash
brew install grpcurl                                            # macOS
go install github.com/fullstorydev/grpcurl/cmd/grpcurl@latest   # any OS with Go
```

**Then run the gRPC runner installer** (one-time, per machine):

`Cmd-Shift-P` → `task: spawn` → **`gRPC — install runner (one-time setup)`**

This writes `~/.cache/zed-http-grpc/grpcrun.sh` — the small bash script that
extracts gRPC requests from `.http` files and shells out to grpcurl. After
this, the gutter "Run" button on `GRPC` lines just works. (Re-running the
installer is safe — it overwrites the cache and is how you pick up updates.)

### gRPC specifics

grpcurl needs to know your gRPC service schema. Three ways, in order of
preference:

**Option A — auto-discovery (default)**: the gRPC task automatically scans
your worktree for `.proto` files (skipping `node_modules`, `.git`, `dist`,
`build`, `target`, `vendor`, `.next`, `.zed`) and passes them to grpcurl
with the right `-proto` and `-import-path` flags. Just write:

```http
GRPC grpcs://staging.example.com/session.SessionService/CreateSession

{ "session_id": "abc" }
```

…and it Just Works, as long as your `.proto` files live somewhere under
the project root. Symlink them in if your protos are in a sibling backend
repo:

```bash
ln -s /path/to/backend/protos ./protos
```

**Option B — server reflection** (if the server supports it):

```http
GRPC grpc://localhost:50051/helloworld.Greeter/SayHello

{ "name": "world" }
```

If no `.proto` files are found and the server has reflection, grpcurl uses
that automatically.

**Option C — explicit `proto <` directive** (overrides auto-discovery):

```http
proto < ./protos/session.proto

GRPC grpc://localhost:8052/session.SessionService/CreateSession
{ "session_id": "abc" }
```

Any header in the block is forwarded as gRPC **metadata**.

### TLS

`grpcs://` → TLS, default port `:443`. `grpc://` → plaintext (`-plaintext`),
default port `:80`. You can override the port with the usual `host:port`
syntax in the URL.

### httpyac with gRPC (legacy / opt-in)

The `HTTP — install gRPC proto auto-discovery (httpyac.config.js)` task is
still available if you want httpyac to handle gRPC for some reason (e.g.,
to use httpyac's request scripting on gRPC requests). It drops a
`httpyac.config.js` and `.httpyac.json` sentinel into your project root.
The config patches httpyac's two gRPC bugs (no `grpcs://` detection, no
proto auto-load). With it installed, gRPC requests routed through httpyac
behave like the grpcurl path. By default, gRPC requests use grpcurl —
this is opt-in.

## Project-level overrides

You can override the shipped tasks by adding `.zed/tasks.json` in your project:

```json
[
  {
    "label": "Run HTTP request",
    "command": "httpyac",
    "args": ["send", "--line", "$ZED_ROW", "$ZED_FILE"],
    "tags": ["http-request"],
    "reveal": "always"
  }
]
```

Project-level tasks take precedence over the extension defaults.

## Why a fork?

See [`CLAUDE.md`](./CLAUDE.md) for the full architecture rationale.

## License

Apache-2.0, matching upstream.
