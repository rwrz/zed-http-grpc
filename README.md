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

httpyac needs to know your gRPC service schema. Two options:

**Option A — server reflection** (easiest if your server supports it):

```http
GRPC grpc://localhost:50051/helloworld.Greeter/SayHello

{
  "name": "world"
}
```

httpyac will query the server's reflection API and serialize the JSON body
into the right protobuf message.

**Option B — explicit `.proto` file** (works without reflection):

```http
# @grpc.proto.file ./protos/session.proto
GRPC grpc://localhost:8052/session.SessionService/CreateSession

{
  "session_id": "abc"
}
```

For TLS use `grpcs://`. To send metadata (gRPC's headers) just write them as
HTTP headers — httpyac forwards them as gRPC metadata.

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
