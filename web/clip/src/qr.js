// Draws the codes, and shows a text as one code or as moving ones. Plank uses
// this file too. Black on white with its margin, whatever the page's colours:
// cameras need both.
import qrcodegen from '../vendor/qrcodegen.js'
import { MAX_BLOCKS, OPENER, blockCount, frameText } from './clipcode.js'

const { QrCode, QrSegment } = qrcodegen
const MARGIN = 4

/** A link to `page`, with a frame after its #. The frame uses QR's compact mode. */
export function linkCode(page, frame) {
  const bytes = Array.from(new TextEncoder().encode(page + '#'))
  return QrCode.encodeSegments([QrSegment.makeBytes(bytes), QrSegment.makeAlphanumeric(frame)], QrCode.Ecc.LOW)
}

/** Any text as it is, for a camera to show. Throws if it is too long for one code. */
export function plainCode(text) {
  return QrCode.encodeText(text, QrCode.Ecc.LOW)
}

/** Paint a code on a canvas, sharp, as large as fits in `side` CSS pixels. */
export function paint(canvas, code, side, ratio = globalThis.devicePixelRatio || 1) {
  const n = code.size + MARGIN * 2
  const px = Math.max(1, Math.floor((side * ratio) / n))
  if (canvas.width !== n * px) canvas.width = canvas.height = n * px
  canvas.style.width = canvas.style.height = (n * px) / ratio + 'px'
  const g = canvas.getContext('2d')
  g.fillStyle = '#fff'
  g.fillRect(0, 0, n * px, n * px)
  g.fillStyle = '#000'
  for (let y = 0; y < code.size; y++) {
    for (let x = 0; x < code.size; x++) {
      if (code.getModule(x, y)) g.fillRect((x + MARGIN) * px, (y + MARGIN) * px, px, px)
    }
  }
}

/** Payloads up to this many bytes are shown as a single code, which still scans easily. */
export const ONE_CODE = 900
/** The most bytes of text for a plain code, without a link. */
export const PLAIN_MOST = 1000
/** Bytes in each code, and codes a second. */
export const SPEEDS = {
  slow: { size: 300, perSecond: 3 },
  normal: { size: 600, perSecond: 6 },
  fast: { size: 900, perSecond: 10 },
}

/** Shows a message on a canvas: one code, or moving ones until it is stopped. */
export class Player {
  /**
   * @param {HTMLCanvasElement} canvas
   * @param {string} page the address the codes link to
   * @param {() => number} side how large the code may be, in CSS pixels
   */
  constructor(canvas, page, side) {
    Object.assign(this, { canvas, page, side, message: null, text: '', speed: 'normal', paused: false, plain: false, frame: 0, timer: 0 })
  }

  /** @param {object} message from makeMessage @param {string} text the same text, for a plain code */
  show(message, text) {
    Object.assign(this, { message, text, frame: 0, paused: matchMedia('(prefers-reduced-motion: reduce)').matches })
    this.draw()
  }

  stop() {
    clearTimeout(this.timer)
    this.message = null
  }

  get canBePlain() { return this.message.textBytes <= PLAIN_MOST }
  get isPlain() { return this.plain && this.canBePlain }
  get isOne() { return this.isPlain || this.message.payload.length <= ONE_CODE }
  get tooLong() { return blockCount(this.message, SPEEDS[this.speed].size) > MAX_BLOCKS }

  setSpeed(speed) {
    this.speed = speed
    this.frame = 0
    this.draw()
  }

  setPaused(paused) {
    this.paused = paused
    this.draw()
  }

  /** Paint what is due now, and for moving codes, go on. */
  draw() {
    clearTimeout(this.timer)
    if (!this.message) return
    if (this.isOne) {
      paint(this.canvas, this.isPlain ? plainCode(this.text) : linkCode(this.page, frameText(this.message, 0, ONE_CODE)), this.side())
      return
    }
    const { size, perSecond } = SPEEDS[this.speed]
    const t = performance.now()
    paint(this.canvas, linkCode(this.page, frameText(this.message, this.frame, size)), this.side())
    if (this.paused) return
    this.frame = (this.frame + 1) & 0xffffff
    // It stops by itself when its window has been closed.
    this.timer = setTimeout(() => (this.canvas.isConnected ? this.draw() : this.stop()), Math.max(0, 1000 / perSecond - (performance.now() - t)))
  }

  /** The small code that opens the page on phones without Twiddle. */
  paintOpener(canvas, side) {
    paint(canvas, linkCode(this.page, OPENER), side)
  }

  /** "One code, 312 characters", or how many moving codes the phone needs. */
  describe() {
    const count = (n, word) => `${n.toLocaleString()} ${word}${n === 1 ? '' : 's'}`
    let characters = 0
    for (const c of this.text) characters += c ? 1 : 0
    const about = count(characters, 'character')
    if (this.isOne) return `One code, ${about}`
    const { size, perSecond } = SPEEDS[this.speed]
    const codes = blockCount(this.message, size) + 2
    const seconds = Math.ceil(codes / perSecond)
    return `Moving codes, ${about}. The phone needs any ${codes.toLocaleString()} or so of them, which takes at least ${
      seconds < 90 ? count(seconds, 'second') : count(Math.ceil(seconds / 60), 'minute')}.`
  }
}
