// The built page in a real browser: node test/e2e.mjs, or BROWSER=webkit.
// The page is served at its public address by the test, so nothing is fetched.
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs'
import { tmpdir } from 'node:os'
import { join } from 'node:path'
import { chromium, webkit } from 'playwright'
import { decodeQR } from 'qr/decode.js'
import { inflateRawSync } from 'node:zlib'
import { CLIP_PAGE, ClipReader, readFrame } from '../src/clipcode.js'
import { linkCode } from '../src/qr.js'

const engine = process.env.BROWSER === 'webkit' ? 'webkit' : 'chromium'
const html = readFileSync(new URL('../dist/index.html', import.meta.url), 'utf8')
const inflate = (b) => new Uint8Array(inflateRawSync(b))
const short = 'Zoë’s list:\r\n\t“naïve” café — 日本語 👩‍👩‍👧‍👦\n'
const long = Array.from({ length: 260 }, (_, i) => `${i + 1}. The naïve café at ${(i * 7919) % 1000} Main St. sells “crêpes” for $${(i * 37) % 90}.${(i * 13) % 100} 🥞 ${((i + 7) * 48271 % 2147483647).toString(36)}`).join('\r\n')
let bad = 0
let all = 0
const check = (name, got, want) => {
  const ok = JSON.stringify(got) === JSON.stringify(want)
  all++
  if (!ok) bad++
  const s = (v) => (JSON.stringify(v) ?? 'undefined').slice(0, 200)
  console.log(`${ok ? 'PASS' : 'FAIL'}  ${name}: ${s(got)}${ok ? '' : `  (expected ${s(want)})`}`)
}
const out = process.env.SHOTS // a folder for pictures of what the page showed
if (out) mkdirSync(out, { recursive: true })

const work = mkdtempSync(join(tmpdir(), 'clip-'))
const launch = async (args = []) => {
  if (engine === 'webkit') return webkit.launch()
  try { return await chromium.launch({ channel: 'chrome', args }) } catch { return chromium.launch({ args }) }
}
const requests = []
const errors = []
const open = async (browser, { hash = '', phone = false, permissions = [] } = {}) => {
  const context = await browser.newContext({
    viewport: phone ? { width: 390, height: 780 } : { width: 1280, height: 900 }, hasTouch: phone, isMobile: phone, permissions,
  })
  const page = await context.newPage()
  page.on('request', (r) => requests.push(r.url()))
  page.on('console', (m) => { if (m.type() === 'error') errors.push(m.text()) })
  page.on('pageerror', (e) => errors.push(String(e)))
  await context.route('**/*', (route) => (route.request().url().split('#')[0] === CLIP_PAGE
    ? route.fulfill({ contentType: 'text/html; charset=utf-8', body: html }) : route.abort()))
  await page.goto(CLIP_PAGE + hash)
  return page
}
/** What a camera would read from a canvas on the page. */
const scan = async (page, id = 'code') => {
  const { w, data } = await page.evaluate((id) => {
    const c = document.getElementById(id)
    const d = c.getContext('2d').getImageData(0, 0, c.width, c.height).data
    let s = ''
    for (let i = 0; i < d.length; i += 4) s += d[i] > 127 ? '1' : '0'
    return { w: c.width, data: s }
  }, id)
  const rgba = new Uint8Array(w * w * 4)
  for (let i = 0; i < w * w; i++) rgba.fill(data[i] === '1' ? 255 : 0, i * 4, i * 4 + 3)
  for (let i = 3; i < rgba.length; i += 4) rgba[i] = 255
  return decodeQR({ width: w, height: w, data: rgba })
}

const browser = await launch()
console.log(`engine: ${engine} ${browser.version()}`)

// ---- on the computer ----------------------------------------------------------
const page = await open(browser, { permissions: engine === 'chromium' ? ['clipboard-read', 'clipboard-write'] : [] })
check('nothing is shown at first', await page.locator('#shown').isVisible(), false)
check('the computer part comes first', await page.evaluate(() => document.getElementById('send').getBoundingClientRect().top < document.getElementById('scan').getBoundingClientRect().top), true)
if (engine === 'chromium') {
  await page.evaluate((t) => navigator.clipboard.writeText(t), 'from the clipboard: “é”')
  await page.locator('#read').click()
  await page.locator('#shown').waitFor()
  const r = new ClipReader()
  r.add(await scan(page))
  check('the button shows what was copied', await r.text(inflate), 'from the clipboard: “é”')
  await page.evaluate(() => navigator.clipboard.writeText(''))
  await page.locator('#read').click()
  await page.waitForFunction(() => !document.getElementById('notice').hidden)
  check('an empty clipboard says so', await page.locator('#notice').innerText(), 'There is no text on the clipboard.')
}
// Pasting anywhere on the page works without any permission.
await page.evaluate((t) => {
  const data = new DataTransfer()
  data.setData('text/plain', t)
  document.body.dispatchEvent(new ClipboardEvent('paste', { clipboardData: data, bubbles: true, cancelable: true }))
}, short)
await page.waitForFunction(() => document.getElementById('about').textContent.startsWith('One code'))
const oneLink = await scan(page)
{
  const r = new ClipReader()
  check('a short text is one code', r.add(oneLink).done, true)
  check('exactly, with its line breaks and accents', await r.text(inflate), short)
}
check('its link opens the public page', oneLink.startsWith(CLIP_PAGE + '#TC1'), true)
check('no speed buttons for one code', await page.locator('#moving').isVisible(), false)
if (out) await page.screenshot({ path: join(out, `${engine}-one.png`), fullPage: true })
await page.locator('#plain').check()
check('plain text, for any scanner', await scan(page), short)
await page.locator('#plain').uncheck()

await page.locator('#text').fill(long)
await page.waitForFunction(() => document.getElementById('about').textContent.startsWith('Moving codes'))
const blocks = +/any (\d+) or so/.exec(await page.locator('#about').innerText())[1] - 2
check('a long text is several codes', blocks > 5, true)
check('no plain code for a long text', await page.locator('#plain-row').isVisible(), false)
check('the small code opens the page', await scan(page, 'opener'), CLIP_PAGE + '#SCAN')
if (out) await page.screenshot({ path: join(out, `${engine}-many.png`), fullPage: true })
// Watch it as a phone would: some codes are missed.
const links = []
{
  const typed = await page.locator('#text').inputValue() // a text box turns \r\n into \n
  await page.locator('[data-speed="fast"]').click()
  const r = new ClipReader()
  const t = Date.now()
  let looks = 0
  while (!r.payload && Date.now() - t < 60000) {
    const link = await scan(page)
    if (looks++ % 3 === 2) continue
    if (r.add(link).isNew) links.push(link)
  }
  check('the moving codes give the whole text', await r.text(inflate).catch(String), typed)
  console.log(`   ${r.need} blocks, read in ${((Date.now() - t) / 1000).toFixed(1)} s`)
}
await page.locator('#pause').click()
const still = await scan(page)
await page.waitForTimeout(500)
check('pause holds one code still', (await scan(page)) === still, true)
await page.locator('#clear').click()
check('clear takes the code away', [await page.locator('#shown').isVisible(), await page.locator('#text').inputValue()], [false, ''])

// ---- on a phone without Twiddle ---------------------------------------------------
{
  const phone = await open(browser, { hash: oneLink.slice(CLIP_PAGE.length), phone: engine === 'chromium' || engine === 'webkit', permissions: engine === 'chromium' ? ['clipboard-read', 'clipboard-write'] : [] })
  await phone.locator('#got').waitFor()
  check('the link shows the text', await phone.locator('#got-text').inputValue(), short.replaceAll('\r\n', '\n'))
  check('and leaves the address bar', phone.url(), CLIP_PAGE)
  check('the computer part is out of the way', await phone.locator('#send').isVisible(), false)
  check('nothing sticks out on a phone', await phone.evaluate(() => document.documentElement.scrollWidth <= innerWidth), true)
  if (engine === 'chromium') {
    await phone.locator('#copy').click()
    await phone.waitForFunction(() => document.getElementById('copy').textContent === 'Copied')
    check('Copy gives the exact text', await phone.evaluate(() => navigator.clipboard.readText()), short)
  }
  if (out) await phone.screenshot({ path: join(out, `${engine}-phone.png`), fullPage: true })
  await phone.goto('about:blank')
  await phone.goto(links[0])
  check('one of many says there is more', /one part of a longer text.*to go/.test(await phone.locator('#scan-about').innerText()), true)
  await phone.goto('about:blank')
  await phone.goto(CLIP_PAGE + '#TC1nonsense')
  check('a broken link says so', await phone.locator('#notice').innerText(), 'That link has no text in it.')
  await phone.context().close()
}
await browser.close()

// ---- the phone's camera, watching the moving codes (Chrome can fake one) --------------
if (engine === 'chromium') {
  const W = 1440, H = 1080
  const film = join(work, 'codes.y4m')
  const chroma = Buffer.alloc((W / 2) * (H / 2) * 2, 128)
  const picture = (link) => {
    const [base, frame] = link.split('#')
    const code = linkCode(base, frame)
    const n = code.size + 8
    const px = Math.floor((H * 0.92) / n)
    const luma = Buffer.alloc(W * H, 90) // a dim room around a bright screen
    const left = (W - n * px) >> 1
    const top = (H - n * px) >> 1
    for (let y = 0; y < n * px; y++) {
      for (let x = 0; x < n * px; x++) {
        const dark = code.getModule(Math.floor(x / px) - 4, Math.floor(y / px) - 4)
        luma[(y + top) * W + x + left] = (dark ? 40 : 170) + ((x * 7919 + y * 104729) % 23) - 11 // not quite even
      }
    }
    return Buffer.concat([Buffer.from('FRAME\n'), luma, chroma])
  }
  // Three pictures of each code, as at 10 codes a second; the small code comes by too.
  const pictures = [picture(CLIP_PAGE + '#SCAN'), ...links.map(picture)]
  writeFileSync(film, Buffer.concat([Buffer.from(`YUV4MPEG2 W${W} H${H} F30:1 Ip A1:1 C420jpeg\n`), ...pictures.flatMap((p) => [p, p, p])]))
  for (const native of [true, false]) {
    const b = await launch(['--use-fake-ui-for-media-stream', '--use-fake-device-for-media-stream', `--use-file-for-fake-video-capture=${film}`])
    const phone = await open(b, { hash: '#SCAN', phone: true, permissions: ['camera'] })
    const has = await phone.evaluate(() => 'BarcodeDetector' in window)
    if (native && !has) {
      console.log('   (this browser has no QR reader of its own)')
      await b.close()
      continue
    }
    // Safari on the iPhone has none, so the page's own reader matters most.
    if (!native) await phone.evaluate(() => { delete window.BarcodeDetector })
    const t = Date.now()
    await phone.locator('#start').click()
    if (out && !native) {
      await phone.waitForFunction(() => /^\d+ of/.test(document.getElementById('counted').textContent), null, { timeout: 60000 })
      await phone.screenshot({ path: join(out, 'chromium-scan.png'), fullPage: true })
    }
    await phone.locator('#got').waitFor({ timeout: 90000 }).catch(() => {})
    const want = long.replaceAll('\r\n', '\n')
    check(`the camera reads the whole text (${native ? "the browser's" : "the page's"} own reader)`, await phone.locator('#got-text').inputValue(), want)
    console.log(`   in ${((Date.now() - t) / 1000).toFixed(1)} s`)
    check('and is off again', await phone.evaluate(() => document.getElementById('video').srcObject), null)
    await b.close()
  }
}
rmSync(work, { recursive: true })
check('the page asked for nothing but itself', requests.filter((u) => u !== 'about:blank' && !u.startsWith('data:') && u.split('#')[0] !== CLIP_PAGE), [])
check('no errors', errors, [])
if (process.env.LINKS) writeFileSync(process.env.LINKS, JSON.stringify({ short, oneLink, links, still: readFrame(still).n }))
console.log(`\n${engine}: ${all - bad}/${all} checks passed`)
process.exit(bad ? 1 : 0)
