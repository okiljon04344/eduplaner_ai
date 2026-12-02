import { inflateRawSync } from 'node:zlib';

/**
 * Inflates every entry of a ZIP for real and returns the total size. Throws
 * a RangeError once the total passes [maxBytes], and a plain Error for
 * corrupt data.
 *
 * The sizes written in a ZIP's headers come from whoever made the file, so a
 * check that only adds them up stops no zip bomb: a 10 MB upload can claim
 * 1 KB and inflate to gigabytes. JSZip (under mammoth and ExcelJS) slices
 * each entry by the same central-directory fields read here, so what this
 * measures is what the parser would allocate.
 *
 * UZ: ZIP'ning har bir yozuvini haqiqatan ochib, umumiy hajmni qaytaradi. Umumiy hajm
 * [maxBytes] dan oshishi bilan RangeError, buzilgan ma'lumot uchun oddiy Error tashlaydi.
 *
 * ZIP sarlavhalaridagi hajmlarni faylni yasagan odam yozadi, shuning uchun ularni
 * shunchaki qo'shib chiqadigan tekshiruv zip-bombani to'xtatmaydi: 10 MB yuklama 1 KB deb
 * da'vo qilib, gigabaytlarga ochilishi mumkin. JSZip (mammoth va ExcelJS ostida) har bir
 * yozuvni shu yerda o'qiladigan central-directory maydonlari bo'yicha kesadi, demak bu
 * o'lchov parser ajratadigan xotiraning o'zi.
 */
export function inflatedZipSize(buf, cdOffset, totalEntries, maxBytes) {
  let pos = cdOffset;
  let total = 0;
  for (let e = 0; e < totalEntries; e++) {
    // Every entry the directory announces must be there to be measured.
    // UZ: Katalog e'lon qilgan har bir yozuv o'lchanishi uchun joyida bo'lishi shart.
    if (pos + 46 > buf.length || buf.readUInt32LE(pos) !== 0x02014b50) {
      throw new Error('ZIP central directory is corrupt.');
    }
    const method = buf.readUInt16LE(pos + 10);
    const compressedSize = buf.readUInt32LE(pos + 20);
    const local = buf.readUInt32LE(pos + 42);
    if (method === 8) {
      if (local + 30 > buf.length) throw new Error('ZIP entry is out of bounds.');
      const start = local + 30 + buf.readUInt16LE(local + 26) + buf.readUInt16LE(local + 28);
      total += inflateRawSync(buf.subarray(start, start + compressedSize), {
        maxOutputLength: Math.max(1, maxBytes - total),
      }).length;
    } else {
      // Stored entries take their own size; any other method the parser rejects.
      // UZ: Siqilmagan yozuvlar o'z hajmini egallaydi; boshqa har qanday usulni parser rad etadi.
      total += compressedSize;
    }
    if (total > maxBytes) throw new RangeError('ZIP inflates past the limit.');
    pos += 46 + buf.readUInt16LE(pos + 28) + buf.readUInt16LE(pos + 30) + buf.readUInt16LE(pos + 32);
  }
  return total;
}
