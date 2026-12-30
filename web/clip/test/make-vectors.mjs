// Writes vectors.json: texts and the exact codes for them. The tests here, in
// HIDKit (ClipCodeTests.swift) and in Plank all check against this one file.
import { writeFileSync } from 'node:fs'
import { deflateRawSync } from 'node:zlib'
import { CLIP_PAGE, blockCount, frameBlocks, frameText, makeMessage, ClipReader } from '../src/clipcode.js'

const utf8 = (s) => new TextEncoder().encode(s)
const long = Array.from({ length: 40 }, (_, i) => `Line ${i + 1}: naïve café, “quoted”, ${i * i} 🚀`).join('\r\n')
const example = (about, text, blockSize, { deflate = false, pick }) => {
  const deflated = deflate ? deflateRawSync(utf8(text), { level: 9 }) : null
  const m = makeMessage(utf8(text), deflated && new Uint8Array(deflated))
  const frames = []
  const r = new ClipReader()
  for (let n = 0; !r.payload; n++) {
    if (!pick(n)) continue
    const link = `${CLIP_PAGE}#${frameText(m, n, blockSize)}`
    if (r.add(link).isNew) frames.push({ n, link })
  }
  return { about, text, blockSize, blocks: blockCount(m, blockSize), deflated: deflated && deflated.toString('base64'), frames }
}
const vectors = {
  about: 'Made by web/clip/test/make-vectors.mjs. Do not edit by hand.',
  mixes: [[0, 1], [3, 5], [5, 5], [6, 5], [31, 32], [32, 32], [33, 33], [40, 33], [1000, 70], [16777215, 64]].map(([n, count]) => {
    const mask = frameBlocks(n, count)
    return { n, count, blocks: Array.from({ length: count }, (_, b) => b).filter((b) => (mask[b >> 5] >>> (b & 31)) & 1) }
  }),
  messages: [
    example('one short code', 'Hello, phone!', 600, { pick: () => true }),
    example('all kinds of letters', 'Zoë — “naïve” 日本語 👩‍👩‍👧‍👦 \u0000\t\r\n end ', 600, { pick: () => true }),
    example('in order, not compressed', long.slice(0, 300), 64, { pick: () => true }),
    example('compressed, every second frame missed', long, 64, { deflate: true, pick: (n) => n % 2 === 1 }),
    example('compressed, joined late', long, 100, { deflate: true, pick: (n) => n >= 500 }),
    example('more blocks than one word of bits holds', long, 24, { pick: (n) => n % 3 !== 0 }),
  ],
}
writeFileSync(new URL('vectors.json', import.meta.url), JSON.stringify(vectors, null, 1) + '\n')
console.log(vectors.messages.map((m) => `${m.about}: ${m.blocks} blocks, ${m.frames.length} frames`).join('\n'))
