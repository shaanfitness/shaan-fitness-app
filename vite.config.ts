import tailwindcss from '@tailwindcss/vite'
import react from '@vitejs/plugin-react'
import { defineConfig, type Plugin } from 'vite'

// Every website build has its own id, in the code and in /build.json, so a page left open from an older build can
// tell that a newer one is live and reload itself (see src/site/book/modal.tsx).
const BUILD_ID = process.env.BUILD_ID || Date.now().toString(36)
const buildFile = (): Plugin => ({
  name: 'sf-build-id',
  apply: 'build',
  generateBundle(options) {
    if (options.format === 'es' && !this.environment?.config.build.ssr) {
      this.emitFile({ type: 'asset', fileName: 'build.json', source: JSON.stringify({ id: BUILD_ID }) })
    }
  },
})

export default defineConfig({
  plugins: [react(), tailwindcss(), buildFile()],
  define: { __BUILD_ID__: JSON.stringify(BUILD_ID) },
})
