import { defineConfig } from "@playwright/test";

// Its own build dir and port: other work in this worktree builds into dist/ and serves on 1420.
const outDir = "node_modules/.cache/ghn-e2e-dist";
const port = 4179;

export default defineConfig({
  testDir: "e2e",
  outputDir: "e2e/out-trace",
  fullyParallel: true,
  reporter: [["list"]],
  projects: [{ name: "chromium", use: { browserName: "chromium" } }],
  webServer: {
    command: `pnpm exec vite build --outDir ${outDir} --emptyOutDir && pnpm exec vite preview --outDir ${outDir} --port ${port} --strictPort`,
    url: `http://localhost:${port}`,
    reuseExistingServer: false,
    timeout: 120_000,
  },
  use: { baseURL: `http://localhost:${port}` },
});
