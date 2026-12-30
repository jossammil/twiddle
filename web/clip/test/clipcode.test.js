import { test } from 'node:test'
import assert from 'node:assert/strict'
import { readFileSync } from 'node:fs'
import { deflateRawSync, inflateRawSync } from 'node:zlib'
import {
  CLIP_PAGE, ClipReader, blockCount, crc32, frameBlocks, frameText, fromChars, makeMessage, readFrame, toChars,
} from '../src/clipcode.js'
import { linkCode } from '../src/qr.js'

const utf8 = (s) => new TextEncoder().encode(s)
const inflate = (b) => new Uint8Array(inflateRawSync(b))
const message = (s) => makeMessage(utf8(s), new Uint8Array(deflateRawSync(utf8(s))))
const link = (m, n, size) => `${CLIP_PAGE}#${frameText(m, n, size)}`
// The same "random" numbers on every run.
const random = (seed) => () => {
  seed = (seed + 0x6d2b79f5) | 0
  let t = Math.imul(seed ^ (seed >>> 15), 1 | seed)
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t
  return ((t ^ (t >>> 14)) >>> 0) / 4294967296
}
const noise = (length, rnd) => Uint8Array.from({ length }, () => Math.floor(rnd() * 256))

test('bytes survive the trip through QR letters', () => {
  const rnd = random(1)
  for (let n = 0; n < 70; n++) {
    const b = noise(n, rnd)
    assert.deepEqual(fromChars(toChars(b)), b)
  }
  assert.deepEqual(fromChars(toChars(Uint8Array.of(255, 255, 255))), Uint8Array.of(255, 255, 255))
  for (const bad of ['A', 'AAAA', 'a00', '///', '//', '0 0']) assert.equal(fromChars(bad), null, bad)
})

test('crc32 is the usual one', () => assert.equal(crc32(utf8('123456789')), 0xcbf43926))

test('a short text is one code', async () => {
  const m = makeMessage(utf8('Zoë said “hi” 👋🏽\r\n\tnaïve'))
  assert.equal(blockCount(m, 600), 1)
  const r = new ClipReader()
  assert.deepEqual(r.add(link(m, 0, 600)), { isNew: true, have: 1, need: 1, done: true })
  assert.equal(await r.text(inflate), 'Zoë said “hi” 👋🏽\r\n\tnaïve')
})

test('a byte order mark at the start is kept', async () => {
  const r = new ClipReader()
  r.add(link(makeMessage(utf8('﻿x')), 0, 600))
  assert.equal(await r.text(inflate), '﻿x')
})

test('compressed only when that is smaller', () => {
  assert.equal(message('ab').flags, 0)
  assert.equal(message('ab'.repeat(200)).flags, 1)
})

test('every size of text around the edges of a block', async () => {
  const rnd = random(2)
  for (const size of [1, 3, 4, 16]) {
    for (let length = 1; length <= size * 5; length++) {
      const text = Array.from({ length }, () => String.fromCharCode(33 + Math.floor(rnd() * 90))).join('')
      const m = makeMessage(utf8(text))
      const r = new ClipReader()
      let n = 0
      while (!r.payload) r.add(link(m, n++, size))
      assert.equal(n, blockCount(m, size))
      assert.equal(await r.text(inflate), text)
    }
  }
})

test('starting late, or missing frames, costs only a few extra', () => {
  const rnd = random(3)
  for (const [count, lost, start] of [[2, 0.3, 0], [12, 0.3, 0], [40, 0.5, 0], [40, 0, 1000], [200, 0.3, 77], [600, 0.6, 0]]) {
    const m = makeMessage(noise(count * 64 - 5, rnd))
    let extra = 0
    let worst = 0
    const tries = count > 100 ? 8 : 60
    for (let t = 0; t < tries; t++) {
      const r = new ClipReader()
      let seen = 0
      for (let n = start; !r.payload; n++) {
        if (rnd() < lost) continue
        seen++
        r.add(link(m, n, 64))
      }
      assert.deepEqual(r.payload, m.payload)
      extra += seen - count
      worst = Math.max(worst, seen - count)
    }
    console.log(`   ${count} blocks, ${lost * 100}% lost, from frame ${start}: ${(extra / tries).toFixed(1)} extra on average, ${worst} at most`)
    assert.ok(extra / tries < 4, `${count}: ${extra / tries}`)
    assert.ok(worst < 16)
  }
})

test('the same frame twice adds nothing', () => {
  const m = makeMessage(noise(300, random(4)))
  const r = new ClipReader()
  assert.equal(r.add(link(m, 1, 64)).isNew, true)
  assert.deepEqual(r.add(link(m, 1, 64)), { isNew: false, have: 1, need: 5, done: false })
})

test('another text starts again', async () => {
  const r = new ClipReader()
  r.add(link(makeMessage(noise(300, random(5))), 0, 64))
  assert.deepEqual(r.add(link(makeMessage(utf8('new')), 0, 64)), { isNew: true, have: 1, need: 1, done: true })
  assert.equal(await r.text(inflate), 'new')
})

test('other codes are told apart', () => {
  const good = link(makeMessage(utf8('hello')), 0, 600)
  assert.equal(readFrame('https://example.com/#top').problem, 'foreign')
  assert.equal(readFrame('TC1').problem, 'foreign')
  assert.equal(readFrame(CLIP_PAGE + '#SCAN').problem, 'opener')
  assert.equal(readFrame('Just some words').problem, 'foreign')
  assert.equal(readFrame(good.slice(0, -1)).problem, 'foreign')
  assert.equal(readFrame(good.replace('#TC1', '#TC2')).problem, 'newer')
  assert.equal(readFrame(good.slice(0, -3) + '..Z').problem, 'damaged')
  assert.equal(readFrame(`${CLIP_PAGE}#TC1${toChars(new Uint8Array(12))}Z`).problem, 'damaged')
  assert.equal(readFrame(`${CLIP_PAGE}#TC1${toChars(Uint8Array.of(2, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 9))}Z`).problem, 'newer')
  // a tiny block in a huge text would need millions of frames
  assert.equal(readFrame(`${CLIP_PAGE}#TC1${toChars(Uint8Array.of(0, 255, 255, 255, 0, 0, 0, 0, 0, 0, 0, 9))}Z`).problem, 'damaged')
  // the part after the # is enough by itself
  assert.equal(readFrame(good.split('#')[1]).n, 0)
})

test('damage that slipped through is noticed at the end', async () => {
  const m = makeMessage(utf8('hello there'))
  const bytes = fromChars(frameText(m, 0, 600).slice(3, -1))
  bytes[12] ^= 1
  const r = new ClipReader()
  assert.equal(r.add(`#TC1${toChars(bytes)}Z`).done, true)
  await assert.rejects(r.text(inflate), /did not come through whole/)
})

test('nothing, or far too much, is refused', () => {
  assert.throws(() => makeMessage(new Uint8Array(0)), /no text/)
  assert.throws(() => makeMessage(new Uint8Array(0x1000000)), /too long/)
  assert.throws(() => frameText(makeMessage(noise(5000, random(6))), 0, 1), /too long/)
})

test('a frame has only letters that QR packs tightly and links allow', () => {
  const m = makeMessage(noise(5000, random(7)))
  for (let n = 0; n < 40; n++) assert.match(frameText(m, n, 600), /^TC1[0-9A-Z$*+\-/]+Z$/)
  assert.equal(new URL(link(m, 30, 600)).href, link(m, 30, 600))
  assert.ok(linkCode(CLIP_PAGE, frameText(m, 30, 600)).version <= 18)
})

test('the examples shared with HIDKit and Plank', async () => {
  const { messages, mixes } = JSON.parse(readFileSync(new URL('vectors.json', import.meta.url)))
  for (const { n, count, blocks } of mixes) {
    const mask = frameBlocks(n, count)
    assert.deepEqual(Array.from({ length: count }, (_, b) => b).filter((b) => (mask[b >> 5] >>> (b & 31)) & 1), blocks)
  }
  for (const v of messages) {
    const m = makeMessage(utf8(v.text), v.deflated ? new Uint8Array(Buffer.from(v.deflated, 'base64')) : null)
    const r = new ClipReader()
    for (const { n, link: want } of v.frames) {
      assert.equal(link(m, n, v.blockSize), want)
      r.add(want)
    }
    assert.equal(await r.text(inflate), v.text)
  }
})
