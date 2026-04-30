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

Requests are executed by [**httpyac**](https://httpyac.github.io/), a CLI
that speaks the JetBrains `.http` format including gRPC.

**You don't need to install anything globally** — the shipped tasks invoke
`npx --yes httpyac`, which downloads httpyac on first run (~10s) and caches it.

If you'd rather skip the npx overhead:

```bash
npm install -g httpyac
```

…then either edit `~/.config/zed/tasks.json` to swap `npx --yes httpyac` for
plain `httpyac`, or just leave it — npx will use your global install when
available.

### gRPC specifics

httpyac needs to know your gRPC service schema. Three options, in order of
preference:

**Option A — auto-discovery via `httpyac.config.js`** (recommended for projects
with local `.proto` files): from a `.http` file in your project, run the
**`HTTP — install gRPC proto auto-discovery (httpyac.config.js)`** task. It
drops a config file in your project root that recursively finds every
`.proto` file under your project (skipping `node_modules`/`.git`/`dist`/etc.)
and registers them with httpyac on every gRPC request. After that, you can
just write:

```http
GRPC grpcs://staging.example.com/session.SessionService/CreateSession

{ "session_id": "abc" }
```

…and it Just Works. The same config file also handles two httpyac quirks
transparently:

- **TLS**: httpyac's underlying `grpc-js` library doesn't recognize `grpcs://`
  and would fail with `Failed to parse DNS address dns:grpcs:`. The config
  detects `grpcs://`, rewrites the URL to `grpc://`, and injects the
  `channelcredentials: ssl` header.
- **Empty `.proto` discovery**: if your project has no `.proto` files, the
  hook is a no-op — server reflection (option B) still works.

To override or scope the search: set `HTTPYAC_PROTO_DIRS=./protos` (or any
colon-separated list) before running, or edit the config file.

**Option B — server reflection** (easiest if the server has it enabled):

```http
GRPC grpc://localhost:50051/helloworld.Greeter/SayHello

{ "name": "world" }
```

httpyac queries the server's reflection API for the schema. Many local dev
servers enable this; staging/prod often disable it.

**Option C — explicit `proto <` directive** (works alongside A or B; takes
precedence over A within a single file):

```http
proto < ./protos/session.proto

GRPC grpc://localhost:8052/session.SessionService/CreateSession
{ "session_id": "abc" }
```

### gRPC TLS without auto-discovery

If you're not using `httpyac.config.js`, you have to enable TLS manually
because httpyac doesn't infer it from `grpcs://`. Either:

```http
GRPC grpc://staging.example.com/Foo/Bar
channelcredentials: ssl

{}
```

…or with a request hook script:

```http
{{@request
const grpc = require('@grpc/grpc-js');
request.channelCredentials = grpc.ChannelCredentials.createSsl();
}}
GRPC grpc://staging.example.com/Foo/Bar
{}
```

To send gRPC **metadata** (gRPC's equivalent of HTTP headers), write normal
headers — httpyac forwards them as metadata.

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
