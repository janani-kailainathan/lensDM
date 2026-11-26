# Vendored: @scalar/api-reference

| | |
| --- | --- |
| Package | `@scalar/api-reference` |
| Version | `1.76.4` (published 2026-10-30) |
| File | `dist/browser/standalone.js` → `standalone.js` |
| Source | https://registry.npmjs.org/@scalar/api-reference/-/api-reference-1.76.4.tgz |
| Tarball integrity | verified against the registry's `dist.integrity` (sha512) |
| `standalone.js` SHA-256 | `93951f1794b0463b87ab58d0557a6610075af79a9f94c2a3f261c993bc7f3913` |
| License | MIT (© Scalar) |

Served locally by `internal/docs` (dev builds only, `-tags devdocs`) so the docs
work offline and load nothing from a CDN. The page disables telemetry, default
web fonts, the AI agent, MCP and the request proxy, and a Content-Security-Policy
blocks every non-local host.

To upgrade: download the new tarball from the npm registry, verify its
`dist.integrity`, copy `package/dist/browser/standalone.js` here, update this
file, and re-check that `docs.js` options still exist in the new version.
