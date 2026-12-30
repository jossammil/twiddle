// Text as QR codes: the format that Twiddle, this page and Plank share.
// PROTOCOL.md describes it. HIDKit's ClipCode.swift is the other reader; keep
// the three in step, and run `npm run vectors` after any change to the format.
// Pure functions: no page, no camera, no network.

/** The page that every code links to, for phones without Twiddle. */
export const CLIP_PAGE = 'https://jossammil.github.io/twiddle/clip/'

export const MARK = 'TC1' // "Twiddle clip", version 1
/** After the # of the small code that only opens the page, ready to scan. */
export const OPENER = 'SCAN'
const END = 'Z'
// 41 characters that QR's compact mode has and a link can carry as they are.
// 41 * 41 * 41 > 65536, so two bytes fit in three characters.
const ALPHABET = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ$*+-/'
const VALUE = new Map(Array.from(ALPHABET, (c, i) => [c, i]))
const HEADER = 11
const DEFLATED = 1

export const MAX_BLOCKS = 4096
export const MAX_PAYLOAD = 0xffffff
/** The most text a reader unpacks, in bytes. */
export const MAX_TEXT = 32 * 1024 * 1024

// ---- small tools ------------------------------------------------------------

export function toChars(bytes) {
  let out = ''
  for (let i = 0; i + 1 < bytes.length; i += 2) {
    const v = bytes[i] * 256 + bytes[i + 1]
    out += ALPHABET[Math.floor(v / 1681)] + ALPHABET[Math.floor(v / 41) % 41] + ALPHABET[v % 41]
  }
  if (bytes.length % 2) {
    const v = bytes[bytes.length - 1]
    out += ALPHABET[Math.floor(v / 41)] + ALPHABET[v % 41]
  }
  return out
}

/** The bytes, or null if the text is not in this form. */
export function fromChars(text) {
  if (text.length % 3 === 1) return null
  const out = new Uint8Array(Math.floor(text.length / 3) * 2 + (text.length % 3 ? 1 : 0))
  let k = 0
  for (let i = 0; i < text.length; i += 3) {
    let v = 0
    const part = text.slice(i, i + 3)
    for (const c of part) {
      const d = VALUE.get(c)
      if (d === undefined) return null
      v = v * 41 + d
    }
    if (part.length === 3) {
      if (v > 0xffff) return null
      out[k++] = v >> 8
      out[k++] = v & 255
    } else {
      if (v > 0xff) return null
      out[k++] = v
    }
  }
  return out
}

const CRC = new Uint32Array(256).map((_, n) => {
  for (let k = 0; k < 8; k++) n = n & 1 ? (n >>> 1) ^ 0xedb88320 : n >>> 1
  return n
})
export function crc32(bytes) {
  let c = 0xffffffff
  for (let i = 0; i < bytes.length; i++) c = CRC[(c ^ bytes[i]) & 255] ^ (c >>> 8)
  return (c ^ 0xffffffff) >>> 0
}

/**
 * Which blocks frame n combines, as bits (block b is bit b % 32 of word b >> 5).
 * The first `count` frames are the blocks themselves, in order. Later ones mix
 * about half of the blocks each, chosen by the frame's number, so a reader can
 * start anywhere and make up for any frame it missed with any other.
 */
export function frameBlocks(n, count) {
  const mask = new Uint32Array((count + 31) >> 5)
  if (n < count) {
    mask[n >> 5] = 1 << (n & 31)
    return mask
  }
  let s = n
  let any = 0
  for (let w = 0; w < mask.length; w++) {
    s = (s + 0x9e3779b9) | 0
    let z = s
    z = Math.imul(z ^ (z >>> 16), 0x21f0aaad)
    z = Math.imul(z ^ (z >>> 15), 0x735a2d97)
    mask[w] = z ^ (z >>> 15)
    if (w === mask.length - 1 && count & 31) mask[w] &= 2 ** (count & 31) - 1
    any |= mask[w]
  }
  if (!any) mask[(n % count) >> 5] = 1 << ((n % count) & 31)
  return mask
}

// ---- writing ----------------------------------------------------------------

/**
 * A text ready to be cut into frames.
 * @param {Uint8Array} utf8 the text
 * @param {Uint8Array|null} [deflated] the same bytes as raw deflate; used only if smaller
 */
export function makeMessage(utf8, deflated = null) {
  if (!utf8.length) throw new Error('There is no text to send')
  const packed = !!deflated && deflated.length < utf8.length
  const payload = packed ? deflated : utf8
  if (payload.length > MAX_PAYLOAD) throw new Error('This text is too long to send as codes')
  return { payload, flags: packed ? DEFLATED : 0, crc: crc32(utf8), textBytes: utf8.length }
}

export const blockCount = (message, blockSize) => Math.ceil(message.payload.length / blockSize)

/** What frame n says: the part of the link after the #. n goes on for ever. */
export function frameText(message, n, blockSize) {
  const { payload, flags, crc } = message
  const count = blockCount(message, blockSize)
  if (count > MAX_BLOCKS) throw new Error('This text is too long to send as codes')
  // One frame alone needs no filling up.
  const size = count === 1 ? payload.length : blockSize
  const out = new Uint8Array(HEADER + size)
  out[0] = flags
  out.set([payload.length >> 16, (payload.length >> 8) & 255, payload.length & 255], 1)
  out.set([crc >>> 24, (crc >>> 16) & 255, (crc >>> 8) & 255, crc & 255], 4)
  out.set([(n >> 16) & 255, (n >> 8) & 255, n & 255], 8)
  const mask = frameBlocks(n, count)
  for (let b = 0; b < count; b++) {
    if (!((mask[b >> 5] >>> (b & 31)) & 1)) continue
    const start = b * blockSize
    const end = Math.min(start + size, payload.length)
    for (let i = start; i < end; i++) out[HEADER + i - start] ^= payload[i]
  }
  return MARK + toChars(out) + END
}

// ---- reading ----------------------------------------------------------------

/** One frame taken apart, or why it can't be: { problem: 'foreign' | 'opener' | 'newer' | 'damaged' }. */
export function readFrame(text) {
  const part = text.slice(text.lastIndexOf('#') + 1)
  if (text.endsWith('/#' + OPENER)) return { problem: 'opener' }
  if (/^TC[2-9]/.test(part) && text.includes('#TC')) return { problem: 'newer' }
  if (!part.startsWith(MARK) || !part.endsWith(END)) return { problem: 'foreign' }
  const bytes = fromChars(part.slice(MARK.length, -END.length))
  if (!bytes || bytes.length <= HEADER) return { problem: 'damaged' }
  if (bytes[0] & ~DEFLATED) return { problem: 'newer' }
  const total = (bytes[1] << 16) | (bytes[2] << 8) | bytes[3]
  const size = bytes.length - HEADER
  const count = Math.ceil(total / size)
  if (!total || count > MAX_BLOCKS) return { problem: 'damaged' }
  return {
    flags: bytes[0],
    total,
    crc: ((bytes[4] << 24) | (bytes[5] << 16) | (bytes[6] << 8) | bytes[7]) >>> 0,
    n: (bytes[8] << 16) | (bytes[9] << 8) | bytes[10],
    size,
    count,
    data: bytes.subarray(HEADER),
  }
}

/**
 * Collects frames, in any order, until the text is whole. Every frame that adds
 * something raises `have` by one; `need` of them are enough.
 */
export class ClipReader {
  constructor() {
    this.reset()
  }

  reset() {
    this.key = null
    this.have = 0
    this.need = 0
    this.rows = []
    this.payload = null
  }

  /**
   * @returns {{ problem?: string, isNew?: boolean, have: number, need: number, done: boolean }}
   */
  add(text) {
    const f = readFrame(text)
    if (f.problem) return { problem: f.problem, have: this.have, need: this.need, done: !!this.payload }
    const key = [f.flags, f.total, f.crc, f.size].join()
    if (key !== this.key) {
      // Another text, or the same one cut differently: start again.
      this.reset()
      Object.assign(this, { key, need: f.count, flags: f.flags, crc: f.crc, total: f.total, size: f.size })
    }
    const isNew = !this.payload && this.take(frameBlocks(f.n, f.count), f.data)
    if (isNew && this.have === this.need) this.solve()
    return { isNew, have: this.have, need: this.need, done: !!this.payload }
  }

  // Each row is an equation: these blocks, combined, give this data. A row is
  // kept under its first block, after taking out the blocks other rows begin with.
  take(mask, data) {
    const words = new Uint32Array((this.size + 3) >> 2)
    new Uint8Array(words.buffer).set(data)
    for (;;) {
      let w = 0
      while (w < mask.length && !mask[w]) w++
      if (w === mask.length) return false
      const p = w * 32 + 31 - Math.clz32(mask[w] & -mask[w])
      const row = this.rows[p]
      if (!row) {
        this.rows[p] = { mask, words }
        this.have++
        return true
      }
      for (let i = w; i < mask.length; i++) mask[i] ^= row.mask[i]
      for (let i = 0; i < words.length; i++) words[i] ^= row.words[i]
    }
  }

  solve() {
    const { rows, need, size, total } = this
    const out = new Uint8Array(need * size)
    for (let p = need - 1; p >= 0; p--) {
      const { mask, words } = rows[p]
      for (let q = p + 1; q < need; q++) {
        if (!((mask[q >> 5] >>> (q & 31)) & 1)) continue
        const other = rows[q].words
        for (let i = 0; i < words.length; i++) words[i] ^= other[i]
      }
      out.set(new Uint8Array(words.buffer, 0, size), p * size)
    }
    this.payload = out.subarray(0, total)
    this.rows = []
  }

  /**
   * The text, once `done`. Throws if it did not come through whole.
   * @param {(bytes: Uint8Array) => Uint8Array|Promise<Uint8Array>} inflate undoes raw deflate
   */
  async text(inflate) {
    if (!this.payload) throw new Error('Not every code has been read')
    const utf8 = this.flags & DEFLATED ? await inflate(this.payload) : this.payload
    if (crc32(utf8) !== this.crc) throw new Error('The text did not come through whole')
    return new TextDecoder('utf-8', { fatal: true, ignoreBOM: true }).decode(utf8)
  }
}
