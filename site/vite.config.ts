import { createServer, defineConfig, loadEnv, type Plugin } from 'vite'
import { svelte } from '@sveltejs/vite-plugin-svelte'

const root = 'site'
const revision=loadEnv('production', '.', 'SAYIT_SOURCE_').SAYIT_SOURCE_REVISION
if(revision && !/^[0-9a-f]{40}$/i.test(revision)) throw new Error('Expected a full source revision')
const define={'import.meta.env.SAYIT_SOURCE_REVISION':JSON.stringify(revision||'rewrite')}

// Render with the server compiler, but ship only the client bundle and static documents.
function pages(origin: string): Plugin {
  return {
    name: 'sayit-static-site',
    apply: 'build',
    enforce: 'post',
    generateBundle: {
      order: 'post',
      async handler(_, bundle) {
        const files = Object.values(bundle)
        const entry = files.find(f => f.type === 'chunk' && f.isEntry)
        const css = files.find(f => f.fileName.endsWith('.css'))
        if (!entry || !css) this.error('Missing site assets')
        const server = await createServer({
          root, define, configFile: false, appType: 'custom',
          server: { middlewareMode: true, hmr: false, watch: null },
          optimizeDeps: { noDiscovery: true },
          plugins: [svelte({ hot: false })],
          ssr: { noExternal: ['@lucide/svelte'] },
        })
        try {
          const { documents } = await server.ssrLoadModule('/src/pages.ts') as typeof import('./src/pages')
          for (const [fileName, source] of documents(origin, entry.fileName, css.fileName)) {
            this.emitFile({ type: 'asset', fileName, source })
          }
        } finally {
          await server.close()
        }
      },
    },
  }
}

export default defineConfig(({mode}) => {
  const url = new URL(loadEnv(mode, '.', 'SAYIT_SITE_').SAYIT_SITE_ORIGIN || 'http://localhost:8000')
  if (!['http:', 'https:'].includes(url.protocol) || url.pathname !== '/' || url.search || url.hash || url.username || url.password) {
    throw new Error('SAYIT_SITE_ORIGIN must be an HTTP(S) origin')
  }
  return {
    root, define, plugins: [svelte(), pages(url.origin)],
    build: {
      target: ['es2022', 'safari17'], cssCodeSplit: false,
      rollupOptions: { input: 'site/src/client.ts' },
    },
  }
})
