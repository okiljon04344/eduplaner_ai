import { test } from 'node:test';
import assert from 'node:assert/strict';
import { deflateRawSync } from 'node:zlib';
import { validateDocxZip, MAX_DOCX_UNCOMPRESSED_BYTES } from '../index.js';
import { validateXlsxZip, MAX_IMPORT_XLSX_UNCOMPRESSED_BYTES } from '../school/timetable_import.js';

/** One deflated entry of [realSize] zero bytes whose headers claim [claimedSize]. */
function zipWithEntry(realSize, claimedSize = realSize) {
  const name = Buffer.from('word/document.xml');
  const data = deflateRawSync(Buffer.alloc(realSize));
  const local = Buffer.alloc(30);
  local.writeUInt32LE(0x04034b50, 0);
  local.writeUInt16LE(8, 8);
  local.writeUInt32LE(data.length, 18);
  local.writeUInt32LE(claimedSize, 22);
  local.writeUInt16LE(name.length, 26);
  const cd = Buffer.alloc(46);
  cd.writeUInt32LE(0x02014b50, 0);
  cd.writeUInt16LE(8, 10);
  cd.writeUInt32LE(data.length, 20);
  cd.writeUInt32LE(claimedSize, 24);
  cd.writeUInt16LE(name.length, 28);
  cd.writeUInt32LE(0, 42);
  const cdOffset = local.length + name.length + data.length;
  const eocd = Buffer.alloc(22);
  eocd.writeUInt32LE(0x06054b50, 0);
  eocd.writeUInt16LE(1, 8);
  eocd.writeUInt16LE(1, 10);
  eocd.writeUInt32LE(cd.length + name.length, 12);
  eocd.writeUInt32LE(cdOffset, 16);
  return Buffer.concat([local, name, data, cd, name, eocd]);
}

test('zip validators accept an entry that inflates within the limit', () => {
  assert.doesNotThrow(() => validateDocxZip(zipWithEntry(4096)));
  assert.doesNotThrow(() => validateXlsxZip(zipWithEntry(4096)));
});

test('zip validators reject a bomb whose headers lie about its size', () => {
  const docx = zipWithEntry(MAX_DOCX_UNCOMPRESSED_BYTES + 1, 100);
  assert.ok(docx.length < 100 * 1024, 'the bomb itself is tiny');
  assert.throws(() => validateDocxZip(docx), { code: 'invalid-argument' });
  assert.throws(() => validateXlsxZip(zipWithEntry(MAX_IMPORT_XLSX_UNCOMPRESSED_BYTES + 1, 100)),
    { code: 'invalid-argument' });
});

test('zip validators reject corrupt deflate data', () => {
  const zip = zipWithEntry(4096);
  zip.fill(0xff, 30 + 17, 30 + 17 + 8);
  assert.throws(() => validateDocxZip(zip), { code: 'invalid-argument' });
  assert.throws(() => validateXlsxZip(zip), { code: 'invalid-argument' });
});
