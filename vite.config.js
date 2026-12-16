import { defineConfig } from "vite";

export default defineConfig({
  // Relative paths: the site is served under /open-automata-web/ on GitHub Pages.
  base: "./",
  build: { chunkSizeWarningLimit: 6000 },
  worker: { format: "es" },
});
