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

That's it. The gRPC task carries its own runner script base64-embedded in
the task definition (we can't ship a separate file — Zed gives extensions
no way to expose their install path to tasks, and Zed's task shell
wrapping has [a bug](https://github.com/zed-industries/zed/issues/53046)
that breaks scripts shipped any other way).

### gRPC specifics

The runner extracts the **service name** from the request URL and passes
**only the proto file that declares that service** to grpcurl. grpcurl
resolves transitive imports via `-import-path`. This means an unrelated
proto with broken imports won't poison your call.

Three ways to point grpcurl at the right schema, in order of precedence:

**Option A — explicit `proto <` directive** (most precise; bypasses
auto-discovery):

```http
proto < ./protos/mission.proto

GRPC grpc://localhost:8052/mission.MissionService/GetOrCreateTodayMission
{ "timezone": "UTC" }
```

**Option B — auto-discovery** (default, no config): the runner searches
these locations for a `.proto` file declaring `service <ServiceName>`:

- `<worktree>/{protos,proto,api/protos,api/proto,schemas}`
- `<worktree>/../{protos,protos/src,proto,proto/src,api/proto,api/protos}`
- `<worktree>` itself (recursively, skipping `node_modules`/`.git`/`dist`/etc.)

The first location with a match wins. So if your protos live in a sibling
repo at `../protos/src` (a common monorepo split), it Just Works.

**Option C — explicit search dirs via env var**: override Option B by
setting `GRPCRUN_PROTO_DIRS` (colon-separated). Add to your `~/.zshrc`:

```bash
export GRPCRUN_PROTO_DIRS=/Users/me/protos/src:/Users/me/other-repo/api
```

…and restart Zed so it inherits the var.

**Option D — server reflection**: if no proto found and the server has
reflection enabled, grpcurl uses that automatically. Localhost dev servers
usually do; staging/prod usually don't.

Any header in the request block is forwarded as gRPC **metadata**.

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
