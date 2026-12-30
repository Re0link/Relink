export const videoMimes = Object.freeze({
  mp4: 'video/mp4', m4v: 'video/x-m4v', mov: 'video/quicktime',
  webm: 'video/webm', mkv: 'video/x-matroska',
})

// The generation SDK returns bytes without a filename. Read only the container
// header, never scan a full movie or open files while listing the library.
export function videoExtension(bytes) {
  if (bytes.length < 8) return
  if (bytes.readUInt32BE(0) === 0x1a45dfa3) {
    return bytes.subarray(4, 64).includes('matroska') ? 'mkv' : 'webm'
  }
  const atom = bytes.toString('ascii', 4, 8)
  if (atom === 'wide' || atom === 'moov' || atom === 'mdat') return 'mov'
  if (atom !== 'ftyp') return
  const brand = bytes.toString('ascii', 8, 12)
  if (brand === 'qt  ') return 'mov'
  if (/^M4V/.test(brand)) return 'm4v'
  if (!/^(heic|heix|mif1|avif|avis|M4A |M4B )/.test(brand)) return 'mp4'
}

export function matchesVideo(bytes, ext) {
  const actual = videoExtension(bytes)
  // ISO containers can share an MP4 brand. The EBML document type can
  // extend past the 32 bytes available when pinning a library selection.
  if (actual === 'mp4') return ext === 'mp4' || ext === 'm4v' || ext === 'mov'
  if (actual === 'webm' && ext === 'mkv') return !bytes.subarray(4, 64).includes('webm')
  return actual === ext
}
