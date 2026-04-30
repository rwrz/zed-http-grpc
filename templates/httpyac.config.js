// httpyac.config.js — auto-discover .proto files for gRPC requests.
//
// Drop this file in your project root (next to package.json or .git).
// httpyac picks it up automatically. After this, gRPC requests in any .http
// file under this project will resolve their schemas without you having to
// write `proto < ./foo.proto` directives.
//
// Configure the search via env vars:
//   HTTPYAC_PROTO_DIRS  — colon-separated dirs to scan (default: project root)
//   HTTPYAC_PROTO_IGNORE — colon-separated dir names to skip (default: node_modules:.git:dist:build:target:vendor)
//
// You can still write `proto < ./specific.proto` in a .http file when you
// want to override or scope; this hook detects that and steps aside.

const fs = require('node:fs');
const path = require('node:path');

const DEFAULT_IGNORE = ['node_modules', '.git', 'dist', 'build', 'target', 'vendor', '.next', '.zed'];
const IGNORE = new Set((process.env.HTTPYAC_PROTO_IGNORE || DEFAULT_IGNORE.join(':')).split(':').filter(Boolean));

function findProtoFiles(rootDir) {
  const out = [];
  const stack = [rootDir];
  while (stack.length) {
    const dir = stack.pop();
    let entries;
    try {
      entries = fs.readdirSync(dir, { withFileTypes: true });
    } catch {
      continue;
    }
    for (const entry of entries) {
      if (IGNORE.has(entry.name)) continue;
      const full = path.join(dir, entry.name);
      if (entry.isDirectory()) {
        stack.push(full);
      } else if (entry.isFile() && entry.name.endsWith('.proto')) {
        out.push(full);
      }
    }
  }
  return out;
}

function searchRoots() {
  const env = process.env.HTTPYAC_PROTO_DIRS;
  if (env) return env.split(':').filter(Boolean).map((p) => path.resolve(p));
  return [process.cwd()];
}

let CACHE = null;
function discoverProtos() {
  if (CACHE) return CACHE;
  const roots = searchRoots();
  const files = new Set();
  for (const root of roots) {
    for (const f of findProtoFiles(root)) files.add(f);
  }
  const list = [...files];
  const includeDirs = [...new Set(list.map((f) => path.dirname(f)))];
  CACHE = { files: list, includeDirs };
  return CACHE;
}

module.exports = {
  configureHooks(api) {
    // Hook 1: rewrite grpcs:// → grpc:// and inject SSL credentials.
    //
    // grpc-js (which httpyac uses) does not understand "grpcs://" as a scheme
    // and will fail with "Failed to parse DNS address dns:grpcs:". TLS is
    // controlled separately via channelCredentials. We make `grpcs://` a
    // first-class scheme: detect it, strip the trailing 's', and add the
    // ssl credentials header that httpyac's channelCredentialsRequestHook
    // converts into real SSL credentials.
    api.hooks.onRequest.addHook('autoEnableGrpcTLS', async (request) => {
      const url = request?.url || '';
      if (!/^grpcs:\/\//i.test(url)) return;
      request.url = url.replace(/^grpcs:\/\//i, 'grpc://');
      request.headers = request.headers || {};
      // Don't override an explicit user setting
      const hasExplicit = Object.keys(request.headers).some(
        (k) => k.toLowerCase() === 'channelcredentials',
      );
      if (!hasExplicit) request.headers.channelcredentials = 'ssl';
    });

    // Hook 2: auto-discover .proto files in the project and register them
    // so gRPC requests resolve their schemas without explicit `proto <`
    // directives.
    api.hooks.onRequest.addHook('autoLoadProtos', async (request, context) => {
      // Only act on gRPC requests (after the TLS hook has rewritten the URL,
      // grpcs:// is now grpc://)
      const url = request?.url || '';
      if (!/^grpc:\/\//i.test(url)) return;

      // Respect manual `proto <` directives — if any are declared, step aside
      const existing = context.options?.protoDefinitions;
      if (existing && Object.keys(existing).length > 0) return;

      const { files, includeDirs } = discoverProtos();
      if (files.length === 0) return;

      const loaderOptions = {
        keepCase: true,
        longs: String,
        enums: String,
        defaults: true,
        oneofs: true,
        includeDirs,
      };

      context.options = context.options || {};
      context.options.protoDefinitions = context.options.protoDefinitions || {};
      for (const fileName of files) {
        context.options.protoDefinitions[fileName] = { fileName, loaderOptions };
      }
    });
  },
};
