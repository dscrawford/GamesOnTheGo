// A variant played as a patch on the catalog's ROM (plan.patch): the ROM out of
// its zip, then the UPS patch applied here, so EmulatorJS gets a plain cartridge.
// EmulatorJS's own softpatching needs the patch named after the zip's member,
// which the page does not know until it has unzipped anyway.
(() => {
  "use strict";

  const TABLE = (() => {
    const t = new Uint32Array(256);
    for (let n = 0; n < 256; n++) {
      let c = n;
      for (let k = 0; k < 8; k++) c = c & 1 ? 0xedb88320 ^ (c >>> 1) : c >>> 1;
      t[n] = c >>> 0;
    }
    return t;
  })();

  function crc32(bytes) {
    let c = 0xffffffff;
    for (let i = 0; i < bytes.length; i++) c = TABLE[(c ^ bytes[i]) & 0xff] ^ (c >>> 8);
    return (c ^ 0xffffffff) >>> 0;
  }

  const isZip = (b) => b.length > 4 && b[0] === 0x50 && b[1] === 0x4b && b[2] === 0x03 && b[3] === 0x04;

  async function inflateRaw(bytes) {
    const stream = new Blob([bytes]).stream().pipeThrough(new DecompressionStream("deflate-raw"));
    return new Uint8Array(await new Response(stream).arrayBuffer());
  }

  // The first member whose name ends in one of exts, read through the central
  // directory: torrentzip and most zippers write sizes there, not in the local header.
  async function unzipMember(zip, exts) {
    const view = new DataView(zip.buffer, zip.byteOffset, zip.byteLength);
    let end = -1;
    for (let i = zip.length - 22; i >= Math.max(0, zip.length - 22 - 0xffff); i--) {
      if (view.getUint32(i, true) === 0x06054b50) { end = i; break; }
    }
    if (end < 0) throw new Error("the ROM's zip has no central directory");
    const count = view.getUint16(end + 10, true);
    let at = view.getUint32(end + 16, true);
    const names = [];
    for (let n = 0; n < count; n++) {
      if (view.getUint32(at, true) !== 0x02014b50) throw new Error("the ROM's zip is damaged");
      const method = view.getUint16(at + 10, true);
      const size = view.getUint32(at + 20, true);
      const nameLen = view.getUint16(at + 28, true);
      const extraLen = view.getUint16(at + 30, true);
      const commentLen = view.getUint16(at + 32, true);
      const local = view.getUint32(at + 42, true);
      const name = new TextDecoder().decode(zip.subarray(at + 46, at + 46 + nameLen));
      at += 46 + nameLen + extraLen + commentLen;
      names.push(name);
      if (!exts.some((e) => name.toLowerCase().endsWith(e))) continue;
      const start = local + 30 + view.getUint16(local + 26, true) + view.getUint16(local + 28, true);
      const data = zip.subarray(start, start + size);
      if (method === 0) return data;
      if (method === 8) return inflateRaw(data);
      throw new Error(name + " is compressed in a way the player cannot open (method " + method + ")");
    }
    throw new Error("no " + exts.join("/") + " in the ROM's zip (" + names.join(", ") + ")");
  }

  // UPS (byuu): "UPS1", source and target sizes, then (skip, XOR run ending in 0)
  // hunks, then the source, target and patch CRC32s.
  function applyUps(source, patch) {
    const view = new DataView(patch.buffer, patch.byteOffset, patch.byteLength);
    if (String.fromCharCode(...patch.subarray(0, 4)) !== "UPS1") throw new Error("not a UPS patch");
    if (crc32(patch.subarray(0, patch.length - 4)) !== view.getUint32(patch.length - 4, true)) {
      throw new Error("the patch is damaged");
    }
    let at = 4;
    const number = () => {
      let value = 0;
      let shift = 1;
      for (;;) {
        const x = patch[at++];
        value += (x & 0x7f) * shift;
        if (x & 0x80) return value;
        shift *= 128;
        value += shift;
      }
    };
    const sourceSize = number();
    const targetSize = number();
    const sourceCrc = view.getUint32(patch.length - 12, true);
    if (source.length !== sourceSize || crc32(source) !== sourceCrc) {
      const want = sourceCrc.toString(16).padStart(8, "0");
      throw new Error("this patch needs the ROM with CRC32 " + want + "; the catalog's is not it");
    }
    const target = new Uint8Array(targetSize);
    target.set(source.subarray(0, Math.min(sourceSize, targetSize)));
    let offset = 0;
    while (at < patch.length - 12) {
      offset += number();
      for (;;) {
        const x = patch[at++];
        if (offset < targetSize) target[offset] = (offset < sourceSize ? source[offset] : 0) ^ x;
        offset++;
        if (x === 0) break;
      }
    }
    if (crc32(target) !== view.getUint32(patch.length - 8, true)) throw new Error("the patched ROM came out wrong");
    return target;
  }

  // The bytes EmulatorJS should load: the ROM (unzipped if need be) with the patch on it.
  async function patched(rom, patch, exts) {
    const plain = isZip(rom) ? await unzipMember(rom, exts.filter((e) => e !== ".zip" && e !== ".7z")) : rom;
    return applyUps(plain, patch);
  }

  const api = { crc32, unzipMember, applyUps, patched };
  if (typeof window !== "undefined") window.GotgPatch = api;
  if (typeof module !== "undefined") module.exports = api;
})();
