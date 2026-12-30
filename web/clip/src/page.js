// The page: shows text as codes on a computer, and reads them on a phone that
// doesn't have Twiddle. It makes no requests (the page's own rules forbid it)
// and saves nothing.
import { decodeQR } from 'qr/decode.js'
import { CLIP_PAGE, ClipReader, MAX_TEXT, OPENER, makeMessage } from './clipcode.js'
import { Player } from './qr.js'

// A link that brought text here: take it out of the address (and the history) first.
const arrived = location.hash
if (arrived) history.replaceState(null, '', location.pathname + location.search)

const $ = (id) => document.getElementById(id)
const count = (n, word) => `${n.toLocaleString()} ${word}${n === 1 ? '' : 's'}`
// The codes link to this copy of the page, or to the public one from a saved file.
const page = location.protocol === 'https:' ? location.origin + location.pathname : CLIP_PAGE
const isPhone = matchMedia('(pointer: coarse)').matches && !matchMedia('(any-pointer: fine)').matches
document.body.className = isPhone ? 'phone' : 'computer'

const say = (text) => {
  $('notice').textContent = text
  $('notice').hidden = !text
}

/** Run bytes through a browser stream, giving up past `most` bytes. */
const through = async (bytes, stream, most = Infinity) => {
  const reader = new Blob([bytes]).stream().pipeThrough(stream).getReader()
  const parts = []
  let size = 0
  for (;;) {
    const { done, value } = await reader.read()
    if (done) break
    size += value.length
    if (size > most) throw new Error('The text is too long')
    parts.push(value)
  }
  const out = new Uint8Array(size)
  let at = 0
  for (const p of parts) {
    out.set(p, at)
    at += p.length
  }
  return out
}
const inflate = (bytes) => through(bytes, new DecompressionStream('deflate-raw'), MAX_TEXT)
const deflate = async (bytes) => {
  try {
    return await through(bytes, new CompressionStream('deflate-raw'))
  } catch {
    return null // an older browser: send it as it is
  }
}

// ---- on the computer: text to codes -------------------------------------------

const player = new Player($('code'), page, () => Math.max(200, Math.min($('shown').clientWidth, innerHeight * 0.75, 620)))
let job = 0

const show = () => {
  $('shown').hidden = !player.message
  $('clear').hidden = !$('text').value
  if (!player.message) return
  if (!player.isOne && player.tooLong) {
    player.stop()
    $('shown').hidden = true
    say('This text is too long to send as codes.')
    return
  }
  const one = player.isOne
  const plain = player.isPlain
  $('plain-row').hidden = !player.canBePlain
  $('moving').hidden = one
  $('how-one').hidden = !one
  $('how-many').hidden = one
  $('about').textContent = player.describe()
  $('how-one').firstChild.textContent = plain ? 'Point its camera at the code. It shows the text itself. ' : 'Point its camera at the code and open the link. '
  $('how-one').lastChild.hidden = plain
  for (const b of document.querySelectorAll('[data-speed]')) b.setAttribute('aria-pressed', String(b.dataset.speed === player.speed))
  $('pause').textContent = player.paused ? 'Play' : 'Pause'
  if (!one) player.paintOpener($('opener'), 132)
  player.draw()
}
const send = async (text) => {
  const mine = ++job
  player.stop()
  say('')
  if (text) {
    try {
      const utf8 = new TextEncoder().encode(text)
      const made = makeMessage(utf8, await deflate(utf8))
      if (mine !== job) return
      $('shown').hidden = false // it has to be laid out to know its size
      player.show(made, text)
    } catch (e) {
      say(e.message + '.')
    }
  }
  show()
}
const take = async (text) => {
  $('text').value = text
  await send(text)
  if (player.message) $('code').scrollIntoView({ block: 'nearest' })
}

$('read').addEventListener('click', async () => {
  let text = null
  try {
    text = await navigator.clipboard.readText()
  } catch {
    say(`The browser didn't let this page read the clipboard. Press ${/Mac|iP/.test(navigator.platform) ? '⌘V' : 'Ctrl+V'} in the box instead.`)
    $('text').focus()
    return
  }
  if (text) await take(text)
  else say('There is no text on the clipboard.')
})
let typing = 0
$('text').addEventListener('input', () => {
  clearTimeout(typing)
  typing = setTimeout(() => send($('text').value), 250)
})
// Ctrl+V anywhere on the page
document.addEventListener('paste', (e) => {
  if (e.target === $('text')) return
  const text = e.clipboardData && e.clipboardData.getData('text/plain')
  if (!text) return
  e.preventDefault()
  take(text)
})
$('clear').addEventListener('click', () => {
  take('')
  $('text').focus()
})
$('plain').addEventListener('change', () => {
  player.plain = $('plain').checked
  show()
})
$('pause').addEventListener('click', () => {
  player.setPaused(!player.paused)
  $('pause').textContent = player.paused ? 'Play' : 'Pause'
})
for (const b of document.querySelectorAll('[data-speed]')) {
  b.addEventListener('click', () => {
    player.setSpeed(b.dataset.speed)
    show()
  })
}
let resized = 0
addEventListener('resize', () => {
  clearTimeout(resized)
  resized = setTimeout(show, 150)
})

// ---- on the phone: codes to text ------------------------------------------------

const reader = new ClipReader()
let gotText = ''

const showGot = (text, about = '') => {
  gotText = text
  $('got-text').value = text
  $('got-about').textContent = about || count(Array.from(text).length, 'character')
  $('got').hidden = false
  $('scan').hidden = true
  $('copy').textContent = 'Copy'
  $('share').hidden = !navigator.share
  $('got').scrollIntoView({ block: 'nearest' })
}
const progress = () => {
  $('progress').max = reader.need || 1
  $('progress').value = reader.have
  $('counted').textContent = reader.need > 1 ? `${reader.have} of ${reader.need} codes` : 'Point the camera at the code'
}
/** One scanned code. True when there is a text to show. */
const take1 = async (scanned) => {
  const r = reader.add(scanned)
  if (r.problem === 'newer') {
    say('This code was made by a newer version of this page. Load the page again.')
    return false
  }
  if (r.problem === 'opener') {
    $('counted').textContent = 'Point the camera at the big, moving code'
    return false
  }
  if (r.problem === 'foreign') {
    if (reader.have) return false // some other code in view
    showGot(scanned, 'This is an ordinary QR code. Here is what it says.')
    return true
  }
  progress()
  if (!r.done) return false
  try {
    showGot(await reader.text(inflate))
    return true
  } catch {
    say('The text did not come through whole. Scan it again.')
    return false
  } finally {
    reader.reset()
  }
}

let stream = null
let looking = 0
const stop = () => {
  looking++
  if (stream) for (const t of stream.getTracks()) t.stop()
  stream = null
  $('video').srcObject = null
  $('camera').hidden = true
  $('stop').hidden = true
  $('start').hidden = false
}
/** Finds a code in what the camera sees: the browser's own reader, or ours. */
const finder = async () => {
  try {
    if ('BarcodeDetector' in window && (await BarcodeDetector.getSupportedFormats()).includes('qr_code')) {
      const detector = new BarcodeDetector({ formats: ['qr_code'] })
      return async (video) => (await detector.detect(video)).map((c) => c.rawValue)
    }
  } catch { /* use ours */ }
  const canvas = document.createElement('canvas')
  const g = canvas.getContext('2d', { willReadFrequently: true })
  return async (video) => {
    // Smaller first: it averages the camera's noise away, and reads dim or
    // close codes that the full picture misses. The full one has small codes.
    const short = Math.min(video.videoWidth, video.videoHeight)
    for (const size of short > 720 ? [720, Math.min(short, 1080)] : [short]) {
      canvas.width = Math.round((video.videoWidth * size) / short)
      canvas.height = Math.round((video.videoHeight * size) / short)
      g.imageSmoothingQuality = 'high'
      g.drawImage(video, 0, 0, canvas.width, canvas.height)
      try {
        return [decodeQR(g.getImageData(0, 0, canvas.width, canvas.height), { effort: 8, timeLimit: 60 })]
      } catch { /* no code found at this size */ }
    }
    return []
  }
}
const start = async () => {
  say('')
  stop()
  const mine = looking
  const video = $('video')
  try {
    if (!navigator.mediaDevices) throw new Error('no camera here')
    const got = await navigator.mediaDevices.getUserMedia({
      audio: false,
      video: { facingMode: 'environment', width: { ideal: 1920 }, height: { ideal: 1080 } },
    })
    if (mine !== looking) {
      for (const t of got.getTracks()) t.stop()
      return
    }
    stream = got
  } catch (e) {
    say(e.name === 'NotAllowedError' ? "The browser didn't let this page use the camera. Allow it in the browser's settings for this website." : 'This page could not find a camera.')
    return
  }
  $('got').hidden = true
  $('scan').hidden = false
  $('camera').hidden = false
  $('start').hidden = true
  $('stop').hidden = false
  progress()
  video.srcObject = stream
  await video.play().catch(() => {})
  const find = await finder()
  while (mine === looking) {
    if (video.videoWidth) {
      for (const text of await find(video).catch(() => [])) {
        if (mine === looking && text && await take1(text)) {
          stop()
          return
        }
      }
    }
    await new Promise((resolve) => setTimeout(resolve, 15))
  }
}
$('start').addEventListener('click', start)
$('again').addEventListener('click', () => {
  $('got').hidden = true
  $('scan').hidden = false
  start()
})
$('stop').addEventListener('click', () => {
  stop()
  reader.reset()
})
addEventListener('pagehide', stop)
$('copy').addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(gotText)
    $('copy').textContent = 'Copied'
    setTimeout(() => { $('copy').textContent = 'Copy' }, 1500)
  } catch {
    $('got-text').select()
    say('Copying was not allowed. The text is selected: copy it from the menu.')
  }
})
$('share').addEventListener('click', () => navigator.share({ text: gotText }).catch(() => {}))

// ---- opened from a code -----------------------------------------------------------

const open = async (hash) => {
  if (!hash) return
  document.body.className = 'phone'
  $('send').hidden = true
  if (hash === '#' + OPENER) {
    $('scan-about').textContent = 'Tap the button, then point the phone at the moving codes on the computer.'
    return
  }
  const r = reader.add(hash)
  if (r.problem) {
    $('send').hidden = false
    say(r.problem === 'newer' ? 'This code was made by a newer version of this page. Load the page again.' : 'That link has no text in it.')
    return
  }
  if (r.done) await reader.text(inflate).then((t) => showGot(t), () => say('The text did not come through whole. Scan it again.')).finally(() => reader.reset())
  else $('scan-about').textContent = `This is one part of a longer text. Tap the button and point the phone at the moving codes: ${count(reader.need - reader.have, 'more code')} to go.`
}
addEventListener('hashchange', () => {
  const hash = location.hash
  if (!hash) return
  history.replaceState(null, '', location.pathname + location.search)
  open(hash)
})
open(arrived)
