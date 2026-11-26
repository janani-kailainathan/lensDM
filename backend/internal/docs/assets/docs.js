// Scalar API reference for the local OpenAPI spec.
// Everything that would contact Scalar's servers is switched off; the page's
// Content-Security-Policy also blocks any non-local host as a backstop.
window.Scalar.createApiReference('#app', {
  url: '/openapi.yaml',
  theme: 'purple',
  darkMode: true,
  defaultHttpClient: { targetKey: 'swift', clientKey: 'nsurlsession' },

  // Local-only: no telemetry, web fonts, AI agent, MCP or request proxy.
  telemetry: false,
  withDefaultFonts: false,
  agent: { disabled: true },
  mcp: { disabled: true },
  proxyUrl: '',
  showDeveloperTools: 'never',

  customCss: `
    :root {
      --scalar-font: system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
      --scalar-font-code: ui-monospace, SFMono-Regular, Menlo, Consolas, monospace;
    }
  `,
});
