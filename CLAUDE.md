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

## How requests get executed — two runners, dispatched by method

`runnables.scm` emits **two** different tags based on the request method:

```
HTTP/GraphQL/WebSocket methods  →  tag http-request   →  httpyac
GRPC                            →  tag grpc-request   →  grpcurl
```

`tasks.json` then binds each tag to its runner. The gutter "Run" button picks
the correct one automatically based on what method is on that line.

### Why split?

httpyac is excellent for HTTP/GraphQL/WebSocket but has known gRPC issues:

1. Doesn't recognize `grpcs://` — emits `Failed to parse DNS address dns:grpcs:`.
2. Doesn't auto-discover `.proto` files; opaque "Missing Protodefinitions"
   errors when the server has no reflection.
3. Internally uses `@grpc/grpc-js` which is more painful for runtime gRPC than
   the Go `grpcurl` toolchain.

We patched (1) and (2) via a `templates/httpyac.config.js` that ships as an
opt-in install task, but routing gRPC through grpcurl by default is simpler
and more reliable.

### grpcurl path

The gRPC task embeds a small Bash extraction script (`bin/grpcrun.sh`)
inline in the task command via a `bash -s -- "$1" "$2" <<'EOF' ... EOF`
heredoc. The script:

1. Reads the `.http` file at `$ZED_FILE`.
2. Extracts the request block bracketing `$ZED_ROW` (between `###` markers).
3. Parses `proto <`, `GRPC <url>`, headers, and JSON body.
4. Auto-discovers `.proto` files under `$ZED_WORKTREE_ROOT` (skipping
   `node_modules`, `.git`, etc.) when no explicit `proto <` is given.
5. Maps `grpcs://` → TLS (default), `grpc://` → `-plaintext`. Default ports
   `:443` and `:80` respectively.
6. Builds a `grpcurl` command and `exec`s it.

The script is also kept in `bin/grpcrun.sh` for readability/version control;
`tasks.json` is regenerated from it via the merge node script in commit
history (search for "embed grpcrun.sh into tasks.json").

### httpyac path

`npx --yes httpyac` — no global install needed. First run downloads httpyac
and caches it. Power users can `npm i -g httpyac` to skip the npx overhead.

### Why no `$ZED_EXTENSION_DIR`?

Zed exposes no variable for the extension's installed path, so we can't
just `cp` shipped templates from a known location. Both the
`httpyac.config.js` install task and the grpcurl task work around this by
**embedding** their content inline in the task command. Updates to either
require regenerating `tasks.json` from the source files in `bin/` and
`templates/`.

### Variable substitution gotcha

Zed's task variable substitution is greedy: `$ZED_WORKTREE_ROOT/foo` is
parsed as one variable name (and substitutes empty when not found), while
`${ZED_WORKTREE_ROOT}/foo` works correctly. Always use curly braces when
concatenating.

### The big shell-wrap bug (zed#53046)

This one cost a long debug session. **Do not undo this fix without reading.**

When Zed runs a task in the terminal panel, it goes through
`ShellBuilder::build_no_quote`
([crates/util/src/shell_builder.rs:135–177](https://github.com/zed-industries/zed/blob/main/crates/util/src/shell_builder.rs#L135-L177)),
which **concatenates `command` + `args` with spaces and zero shell quoting**,
then hands the whole string to `zsh -i -c '<that string>'`. The function's
own doc-comment says: *"This should not exist, but our task infra is broken
beyond repair right now."* See open issue
[zed#53046](https://github.com/zed-industries/zed/issues/53046).

What that means for us:

- Any literal `$VAR` in `args[1]` is expanded by zsh before bash sees it.
  `$HOME`, `$1`, `$#`, `${BASH_REMATCH[1]}`, `$(dirname "$S")` — all expanded
  by the wrong shell at the wrong time. Unset → empty string. So `cat > "$S"`
  becomes `cat > ""` → "no such file or directory:".
- Newlines in `args[1]` survive but the multi-statement script gets parsed
  by zsh first, so its `$VAR` references break.
- Heredocs (`<<'EOF' ... EOF`) survive zsh parsing, but the heredoc body's
  `$VAR` references are still expanded by zsh BEFORE the heredoc is written
  to disk — so the file ends up corrupted.

**The fix we use** in `tasks.json`:

1. Take the entire script body and **base64-encode it** as a single line
   (no newlines, no `$`, no quotes — just `[A-Za-z0-9+/=]`).
2. Wrap the WHOLE invocation pipeline in **outer single quotes**:

   ```
   'echo <BASE64> | base64 --decode | bash -s -- "$ZED_FILE" "$ZED_ROW"'
   ```

3. The outer `'...'` is parsed by zsh as a single literal string, then
   passed verbatim as the `-c` arg to bash. Bash then runs the pipeline —
   echo emits the base64, `base64 --decode` produces the real script, and
   `bash -s -- "$1" "$2"` reads it from stdin and runs it with the
   positional args we wanted.
4. The `$ZED_FILE` and `$ZED_ROW` references inside the double-quoted
   sub-strings are still substituted by Zed (Zed's substitution layer is
   correct — it's only the shell wrapping that's broken). So they arrive
   as the actual file path and row number.

Both the gRPC run task and the httpyac config-install task use this
pattern. The script source-of-truth lives in `bin/grpcrun.sh` and
`templates/httpyac.config.js`; `tasks.json` is regenerated from them via
the inline node scripts in commit history (see commit messages for
"Replace … with single-quote-wrapped base64").

When upstream lands the fix for #53046, we can simplify back to plain
multi-line scripts in `args[1]`.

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
