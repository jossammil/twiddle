# Clip codes

How text travels from a computer's screen to a phone as QR codes. Three programs must agree on this:

| | Writes | Reads |
|---|---|---|
| Twiddle Clip, the web page (`src/clipcode.js`) | yes | yes |
| Twiddle (`Packages/HIDKit/Sources/HIDKit/ClipCode.swift`) | | yes |
| Plank (its own copy of `clipcode.js`) | yes | |

`test/vectors.json` has texts with their exact codes. All three are tested against it.

## One code

Every code is a link:

```
https://jossammil.github.io/twiddle/clip/#TC1<letters>Z
```

A phone without Twiddle opens the page, which reads the part after the `#`. Browsers don't send that part to the website. Readers ignore everything up to the last `#`, so the page may move or be copied.

`TC1` is the format's version. `Z` marks the end, so a cut-off link is noticed. A reader that meets `TC2` to `TC9` should ask for an update.

The letters hold the frame's bytes, two bytes in three letters of this alphabet, most significant letter first:

```
0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ$*+-/
```

Two bytes make the number `b0 × 256 + b1`, written in base 41. A single byte left over is written in two letters. QR codes store these letters in 5.5 bits each, so this costs about 3% more than raw bytes would, and unlike raw bytes it comes out of every scanner the same. To get that, write the QR code as two segments: the link up to `#` as bytes, the rest as alphanumeric.

## A frame

| Bytes | |
|---|---|
| 0 | Flags. 1: the payload is compressed (raw deflate). Any other bit: made by a newer version. |
| 1–3 | Length of the payload |
| 4–7 | CRC-32 of the text as UTF-8, before compression |
| 8–10 | Frame number, from 0 |
| 11… | The frame's data |

Numbers have their most significant byte first.

The payload is the text as UTF-8, compressed if that makes it shorter. It is cut into blocks as long as the frame's data; the last one is filled up with zeros. `count` is the length of the payload divided by the block size, rounded up, and at most 4096. A payload that fits in one frame isn't filled up.

Frames belong together if their flags, length, CRC and data size are the same. When any of these changes, a reader starts again.

## Which blocks a frame holds

Frames 0 to `count − 1` are the blocks, in order. Every later frame is several blocks combined with XOR. The frame number `n` decides which, with 32-bit arithmetic that wraps around:

```
s = n
for each group of 32 blocks:
    s = s + 0x9E3779B9
    z = s
    z = (z xor (z >> 16)) × 0x21F0AAAD
    z = (z xor (z >> 15)) × 0x735A2D97
    bits = z xor (z >> 15)
```

The lowest bit of the first group is block 0. Bits past the last block are dropped. If no block is left, the frame holds only block `n mod count`.

The sender counts `n` up for as long as the code is on screen. Each frame is an equation about the blocks, and any `count` independent ones give the text (Gaussian elimination over XOR). In practice that takes 2 or 3 frames more than `count`, however many were missed and wherever the reader started.

At the end the reader unpacks the payload and compares the CRC.

## Other codes

- `…/clip/#SCAN` only opens the page. It is shown small, beside moving codes, for phones without Twiddle. Readers skip it.
- Any other QR code is read as the text it holds. The page's **Plain text** choice makes these.

## Limits

A reader refuses more than 4096 blocks, and more than 32 MB of text after unpacking. The page shows up to 900 bytes as one code. Longer payloads use 300, 600 or 900 bytes per frame at 3, 6 or 10 codes a second.
