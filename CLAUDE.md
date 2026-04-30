# zed-http-grpc — architecture

This folder contains a Zed editor extension that adds first-class support for
JetBrains-style `.http` files, including **gRPC** requests.

It is a fork-of-a-fork-of-a-fork lineage:

```
rest-nvim/tree-sitter-http      ← upstream tree-sitter grammar
        ▲ (forked + patched)
        │
tree-sitter-http-grpc           ← our grammar fork (sibling folder)
        ▲ (referenced via [grammars.http])
        │
zed-http-grpc                   ← THIS extension (this folder)
        ▲ (originally diverged from)
        │
tie304/zed-http                 ← upstream Zed extension (good baseline)
        ▲ (also seen as)
selfhostcloud/zed-httpclient    ← stale, syntax-only fork (ignore)
```

## Why a fork?

Upstream `rest-nvim/tree-sitter-http` is HTTP-only — `method` is hardcoded to
`OPTIONS|GET|HEAD|POST|PUT|DELETE|TRACE|CONNECT|PATCH|LIST` and `scheme` does
not include `grpc`/`grpcs`. JetBrains' HTTP Client format extends this with
`GRPC`, `WEBSOCKET`, and `GRAPHQL` request kinds — and that's exactly what
real-world `.http` files (especially backend test suites) use today.

Without the fork, every `GRPC grpcs://…` line is a parse error: highlighting
breaks, request bodies don't bind to a `(request)` node, and the `runnables.scm`
gutter button never appears.

## Layout

```
http-request-zed/
├── tree-sitter-http-grpc/       ← grammar fork (sibling)
│   ├── grammar.js               ← patched: GRPC/WS/GraphQL methods + schemes
│   └── src/parser.c             ← regenerated via `tree-sitter generate`
└── zed-http-grpc/               ← this extension
    ├── CLAUDE.md                ← you are here
    ├── README.md                ← user-facing docs
    ├── LICENSE                  ← Apache-2.0 (matches upstream)
    ├── extension.toml           ← Zed manifest, points at the grammar fork
    ├── languages/http/
    │   ├── config.toml          ← path_suffixes, comments, indent rules
    │   ├── highlights.scm       ← syntax highlighting
    │   ├── injections.scm       ← embed JSON/XML/GraphQL grammars in bodies
    │   └── runnables.scm        ← gutter "Run" buttons → tagged tasks
    ├── tasks.json               ← default tasks shipped with the extension
    └── test/
        └── grpc.http            ← parsing & runnable smoke test
```

## Grammar fork strategy

We pin the extension to a specific commit of `tree-sitter-http-grpc` via
`extension.toml`'s `[grammars.http]` block. During local development we use a
`file://` URL pointing at the sibling folder. For publishing we'll push the
fork to GitHub and switch to an `https://` URL.

Patches applied (see commit `5388d34` on the `grpc-support` branch):

1. `method` regex extended: `…|LIST|GRPC|WEBSOCKET|GRAPHQL`
2. `scheme` choice extended: `grpc`, `grpcs`, `graphql`, `graphqls`
3. `json_body` accepts empty `{}` / `[]` (very common in gRPC pings)
4. `header` value relaxed from `[a-zA-Z0-9_\-/\s]+` to any non-newline run
   (was rejecting `"`, `=`, `;`, `*` — all valid header value characters)

When upstream lands related fixes we'll rebase onto them.

## Why no Rust?

The original `zed-http` shipped a no-op `src/http.rs` and a `Cargo.toml`. We
dropped both. Pure tree-sitter + queries extensions don't need Rust — the
`zed-extensions/log` extension is the canonical proof
(<https://github.com/zed-extensions/log>).

If we later want to bundle a runner binary (e.g. a single-binary gRPC client)
that would warrant adding Rust + `zed_extension_api`, modeled after how
`zed-extensions/dprint` downloads the `dprint` binary on first use.

## How requests get executed

We ship default tasks in `tasks.json` keyed by tree-sitter `tag`s set in
`runnables.scm`:

```
runnables.scm:    (#set! tag http-request)
tasks.json:       { "tags": ["http-request"], "command": "npx", "args": [...] }
```

The runner is **`npx --yes httpyac`** so users don't need a global install:

- If the user has Node.js (very common), `npx` downloads httpyac on first run
  and caches it. Zero config.
- Users can `npm i -g httpyac` to skip the npx overhead — that's documented in
  the README but not required.
- httpyac speaks gRPC natively (`GRPC` request lines, server reflection, or
  `# @grpc.proto.file ./foo.proto`).

We do NOT auto-install httpyac via the extension because Zed's extension API
has no post-install hook for non-LSP extensions, and httpyac isn't a single
binary we could `download_file` ourselves.

## Reference reading

- Zed extension docs: <https://zed.dev/docs/extensions/developing-extensions>
- Language extensions: <https://zed.dev/docs/extensions/languages>
- Task system: <https://zed.dev/docs/tasks>
- Reference extension we modeled after: `zed-extensions/ruby` — has the
  cleanest `runnables.scm` + tagged `tasks.json` pattern in the org.
- JetBrains HTTP request spec:
  <https://github.com/JetBrains/http-request-in-editor-spec/blob/master/spec.md>
- httpyac CLI: <https://httpyac.github.io/>

## Local dev workflow

1. Open Zed.
2. `cmd-shift-p` → "zed: install dev extension" → pick this folder.
3. Open `test/grpc.http` — verify highlighting + gutter run buttons.
4. Iterate on `grammar.js`: re-run `tree-sitter generate` in the sibling
   folder, then `cmd-shift-p` → "zed: reload extensions" (or quit/reopen).
5. To publish: push the grammar fork to GitHub, switch
   `[grammars.http].repository` from `file://` to the public URL, pin the
   commit, then submit a PR to `zed-industries/extensions`.
