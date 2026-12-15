import { execFileSync } from 'node:child_process'
import { build } from 'esbuild'
import { resolve } from 'node:path'

export async function terminalDocument(root) {
  for (const script of [
    'build-terminal-webview-engine.mjs',
    'build-terminal-document-script.mjs'
  ]) {
    execFileSync(process.execPath, [resolve(root, 'mobile/scripts', script)], { cwd: root })
  }
  const document = await build({
    stdin: {
      resolveDir: root,
      contents: `
        import { xtermWebViewSource } from './mobile/src/terminal/document/native-terminal-html'
        import { DEFAULT_TERMINAL_FONT_STYLE } from './mobile/src/terminal/preferences/terminal-font-style'
        export default xtermWebViewSource({ textScale:1, fontStyle:DEFAULT_TERMINAL_FONT_STYLE, shown:true }).html
      `
    },
    bundle: true,
    format: 'esm',
    write: false,
    logLevel: 'silent',
    plugins: [
      {
        name: 'harmony-locale-catalog',
        setup(b) {
          b.onResolve({ filter: /^\.\/locale-catalog-imports$/ }, (a) =>
            a.importer.replaceAll('\\', '/').endsWith('/mobile/src/i18n/mobile-i18n.ts')
              ? { path: resolve(import.meta.dirname, 'locale-catalog.ts') }
              : undefined
          )
        }
      }
    ]
  })
  const module = await import(
    `data:text/javascript;base64,${Buffer.from(document.outputFiles[0].contents).toString('base64')}`
  )
  return module.default
}
