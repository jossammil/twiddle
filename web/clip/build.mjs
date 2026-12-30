// Puts the page, its styles and its scripts into one file: dist/index.html.
import { createHash } from 'node:crypto'
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs'
import { build } from 'esbuild'

const here = (p) => new URL(p, import.meta.url)
const { outputFiles } = await build({
  entryPoints: [here('src/page.js').pathname], bundle: true, minify: true, format: 'esm', target: ['es2021', 'safari16'],
  write: false, legalComments: 'inline', charset: 'utf8',
})
const js = outputFiles[0].text.trim().replaceAll('</script', '<\\/script')
const css = readFileSync(here('src/page.css'), 'utf8').trim()
const sha = (s) => `'sha256-${createHash('sha256').update(s).digest('base64')}'`
// The browser itself enforces it: only this script runs, and nothing can be fetched or sent.
const csp = `default-src 'none'; script-src ${sha(js)}; style-src 'unsafe-inline'; img-src data:; media-src blob: mediastream:; connect-src 'none'; form-action 'none'; base-uri 'none'`
let html = readFileSync(here('src/index.html'), 'utf8')
for (const [mark, text] of [['%CSP%', csp], ['/*%CSS%*/', css], ['/*%JS%*/', js]]) {
  if (html.split(mark).length !== 2) throw new Error(`${mark} should be in index.html once`)
  html = html.replace(mark, () => text)
}
mkdirSync(here('dist'), { recursive: true })
writeFileSync(here('dist/index.html'), html)
console.log(`dist/index.html: ${(Buffer.byteLength(html) / 1024).toFixed(0)} KB`)
