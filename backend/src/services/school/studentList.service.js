/**
 * Turns a class list in almost any shape into student rows for the bulk import.
 *
 *   extractText(buffer, filename, mime) → plain text, one table row per line, cells split by TAB
 *     PDF (text PDFs, tables kept as columns), Word .docx, Excel .xlsx, CSV/TSV/TXT.
 *   parseStudentList(text) → { rows, skipped }
 *     Works with or without a header row, numbered lists, "Surname | First name" columns,
 *     M/F/Male/Female/Gabo/Gore, dates in any common order and Rwandan phone numbers.
 *
 * Nothing is registered here: the caller shows the rows for review first.
 */
const JSZip = require('jszip');
const mammoth = require('mammoth');

const MAX_ROWS = 500;

// ── Text extraction ─────────────────────────────────────────────────────

const decodeXml = (s) => String(s || '')
  .replace(/&lt;/g, '<').replace(/&gt;/g, '>').replace(/&quot;/g, '"').replace(/&apos;/g, "'")
  .replace(/&#(\d+);/g, (_, n) => String.fromCodePoint(Number(n)))
  .replace(/&#x([0-9a-f]+);/gi, (_, n) => String.fromCodePoint(parseInt(n, 16)))
  .replace(/&nbsp;/g, ' ')
  .replace(/&amp;/g, '&');

const stripTags = (html) => decodeXml(String(html).replace(/<br\s*\/?>/gi, ' ').replace(/<[^>]+>/g, ' ')).replace(/\s+/g, ' ').trim();

/** One PDF page → lines of chunks; a wide horizontal gap starts a new chunk (a table cell). */
function pdfLines(items) {
  items.sort((a, b) => b.y - a.y || a.x - b.x);
  const lines = [];
  for (const it of items) {
    const line = lines.find((l) => Math.abs(l.y - it.y) <= Math.max(2, it.h * 0.4));
    if (line) line.items.push(it);
    else lines.push({ y: it.y, items: [it] });
  }
  lines.sort((a, b) => b.y - a.y);
  return lines.map((l) => {
    l.items.sort((a, b) => a.x - b.x);
    const chunks = [];
    let cur = null;
    for (const it of l.items) {
      const gap = cur ? it.x - cur.x1 : 0;
      if (!cur || gap > Math.max(6, it.h * 0.9)) {
        cur = { text: it.s, x0: it.x, x1: it.x + it.w };
        chunks.push(cur);
      } else {
        cur.text += (gap > it.h * 0.15 ? ' ' : '') + it.s;
        cur.x1 = Math.max(cur.x1, it.x + it.w);
      }
    }
    for (const c of chunks) c.text = c.text.replace(/\s+/g, ' ').trim();
    return { y: l.y, chunks: chunks.filter((c) => c.text) };
  });
}

/** Header row of a table: two or more known column titles. */
const tableHeader = (line) => line.chunks.filter((c) => headerOf(c.text)).length >= 2;

/**
 * Rebuilds a PDF table row by row. Text in a cell that wraps sits above and below the row's
 * number (vertically centred), so wrapped lines are joined to the nearest numbered row, column
 * by column. Only columns we understand are kept; footers and notes outside the rows are dropped.
 */
function pdfTable(lines, carried) {
  const hi = lines.findIndex(tableHeader);
  const cols = hi >= 0
    ? lines[hi].chunks.map((c) => ({ kind: headerOf(c.text), title: c.text, x: (c.x0 + c.x1) / 2 }))
    : carried;
  if (!cols) return null;
  const before = hi > 0 ? lines.slice(0, hi).map((l) => l.chunks.map((c) => c.text).join('\t')) : [];
  const body = lines.slice(hi + 1).map((l) => {
    const cells = cols.map(() => []);
    for (const c of l.chunks) {
      const mid = (c.x0 + c.x1) / 2;
      let best = 0;
      cols.forEach((col, i) => { if (Math.abs(col.x - mid) < Math.abs(cols[best].x - mid)) best = i; });
      cells[best].push(c.text);
    }
    return { y: l.y, cells: cells.map((t) => t.join(' ')), wide: l.chunks.length === 1 && l.chunks[0].x1 - l.chunks[0].x0 > 250 };
  });

  const idx = cols.findIndex((c) => c.kind === 'index');
  const nameCols = cols.map((c, i) => (['name', 'first', 'last'].includes(c.kind) ? i : -1)).filter((i) => i >= 0);
  const isAnchor = (r) => (idx >= 0
    ? /^\d{1,4}$/.test(r.cells[idx].trim())
    : nameCols.some((i) => r.cells[i]) && r.cells.filter(Boolean).length >= 2);
  const anchors = body.filter(isAnchor);
  if (!anchors.length) return { before, rows: [], cols };

  const gaps = anchors.slice(1).map((a, i) => anchors[i].y - a.y).filter((g) => g > 0).sort((a, b) => a - b);
  const rowGap = gaps.length ? gaps[Math.floor(gaps.length / 2)] : 20;
  const parts = new Map(anchors.map((a) => [a, [a]]));
  for (const r of body) {
    if (isAnchor(r) || r.wide) continue;
    let near = anchors[0];
    for (const a of anchors) if (Math.abs(a.y - r.y) < Math.abs(near.y - r.y)) near = a;
    if (Math.abs(near.y - r.y) <= rowGap * 0.8) parts.get(near).push(r);
  }
  const rows = anchors.map((a) => {
    const ps = parts.get(a).sort((p, q) => q.y - p.y);
    return cols.map((_, i) => ps.map((p) => p.cells[i]).filter(Boolean).join(' '));
  });
  return { before, rows, cols };
}

/** PDF → text. Tables are rebuilt as TAB-separated rows of the columns we understand. */
async function pdfText(buffer) {
  if (typeof DOMMatrix === 'undefined') global.DOMMatrix = require('dommatrix');
  const { getDocument } = await import('pdfjs-dist/legacy/build/pdf.mjs');
  const pdf = await getDocument({ data: new Uint8Array(buffer), isEvalSupported: false, verbosity: 0 }).promise;
  const out = [];
  let cols = null;
  try {
    for (let p = 1; p <= Math.min(pdf.numPages, 60); p++) {
      const page = await pdf.getPage(p);
      const content = await page.getTextContent();
      const lines = pdfLines(content.items
        .filter((it) => it.str && it.str.trim())
        .map((it) => ({ s: it.str, x: it.transform[4], y: it.transform[5], w: it.width || 0, h: Math.abs(it.transform[3]) || 10 })));
      page.cleanup();
      const table = pdfTable(lines, cols);
      if (!table || !table.rows.length) {
        out.push(...lines.map((l) => l.chunks.map((c) => c.text).join('\t')));
        continue;
      }
      cols = table.cols;
      const keep = cols.map((c, i) => (c.kind && c.kind !== 'ignore' ? i : -1)).filter((i) => i >= 0);
      out.push(...table.before, keep.map((i) => cols[i].title).join('\t'));
      for (const r of table.rows) out.push(keep.map((i) => r[i]).join('\t'));
    }
  } finally {
    await pdf.destroy();
  }
  return out.join('\n');
}

/** Word: tables become TAB-separated lines, paragraphs become lines. */
async function docxText(buffer) {
  const { value: html } = await mammoth.convertToHtml({ buffer });
  return decodeXml(
    html
      .replace(/<tr[\s\S]*?<\/tr>/gi, (tr) => {
        const cells = tr.match(/<t[dh][\s\S]*?<\/t[dh]>/gi) || [];
        return `${cells.map(stripTags).join('\t')}\n`;
      })
      .replace(/<\/(p|h\d|li)>/gi, '\n')
      .replace(/<br\s*\/?>/gi, '\n')
      .replace(/<[^>]+>/g, ''),
  );
}

const colIndex = (ref) => {
  const letters = String(ref).replace(/\d+/g, '');
  let n = 0;
  for (const ch of letters) n = n * 26 + (ch.charCodeAt(0) - 64);
  return n - 1;
};

const BUILTIN_DATE_FORMATS = new Set([14, 15, 16, 17, 22, 27, 30, 36, 50, 57]);
const excelDate = (serial) => {
  const d = new Date(Date.UTC(1899, 11, 30) + Math.round(serial) * 86400000);
  return d.toISOString().slice(0, 10);
};

/** Excel .xlsx: every sheet, one row per line, cells by column (empty columns kept as empty cells). */
async function xlsxText(buffer) {
  const zip = await JSZip.loadAsync(buffer);
  const read = async (name) => (zip.file(name) ? zip.file(name).async('string') : '');
  const shared = [...(await read('xl/sharedStrings.xml')).matchAll(/<si>([\s\S]*?)<\/si>/g)].map((m) =>
    decodeXml([...m[1].matchAll(/<t[^>]*>([\s\S]*?)<\/t>/g)].map((t) => t[1]).join('')));

  // Which cell styles are dates (so serial numbers become YYYY-MM-DD).
  const styles = await read('xl/styles.xml');
  const customDate = new Set(
    [...styles.matchAll(/<numFmt [^>]*numFmtId="(\d+)"[^>]*formatCode="([^"]*)"/g)]
      .filter((m) => /[dy]/i.test(m[2].replace(/\[[^\]]*\]|"[^"]*"/g, '')))
      .map((m) => Number(m[1])),
  );
  const xfs = (styles.match(/<cellXfs[\s\S]*?<\/cellXfs>/) || [''])[0];
  const dateStyles = [...xfs.matchAll(/<xf [^>]*?numFmtId="(\d+)"/g)].map((m) => {
    const id = Number(m[1]);
    return BUILTIN_DATE_FORMATS.has(id) || customDate.has(id);
  });

  const sheets = Object.keys(zip.files).filter((n) => /^xl\/worksheets\/sheet\d+\.xml$/.test(n))
    .sort((a, b) => Number(a.match(/(\d+)\.xml/)[1]) - Number(b.match(/(\d+)\.xml/)[1]));
  const lines = [];
  for (const name of sheets) {
    const xml = await read(name);
    for (const row of xml.matchAll(/<row[^>]*>([\s\S]*?)<\/row>/g)) {
      const cells = [];
      for (const c of row[1].matchAll(/<c ([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
        const attrs = c[1];
        const body = c[2] || '';
        const ref = (attrs.match(/r="([A-Z]+\d+)"/) || [])[1];
        const type = (attrs.match(/t="(\w+)"/) || [])[1];
        const style = Number((attrs.match(/s="(\d+)"/) || [])[1] || 0);
        const v = decodeXml((body.match(/<v>([\s\S]*?)<\/v>/) || [])[1] || '');
        let text;
        if (type === 's') text = shared[Number(v)] || '';
        else if (type === 'inlineStr') text = decodeXml([...body.matchAll(/<t[^>]*>([\s\S]*?)<\/t>/g)].map((t) => t[1]).join(''));
        else if (!type && v && dateStyles[style] && Number(v) > 1000 && Number(v) < 80000) text = excelDate(Number(v));
        else text = v;
        const i = ref ? colIndex(ref) : cells.length;
        while (cells.length < i) cells.push('');
        cells[i] = String(text).replace(/[\t\r\n]+/g, ' ').trim();
      }
      lines.push(cells.join('\t'));
    }
    lines.push('');
  }
  return lines.join('\n');
}

function plainText(buffer) {
  if (buffer[0] === 0xff && buffer[1] === 0xfe) return buffer.slice(2).toString('utf16le');
  if (buffer[0] === 0xfe && buffer[1] === 0xff) {
    const swapped = Buffer.from(buffer.slice(2));
    swapped.swap16();
    return swapped.toString('utf16le');
  }
  return buffer.toString('utf8').replace(/^\uFEFF/, '');
}

class ListFileError extends Error {}

async function extractText(buffer, filename = '', mime = '') {
  const ext = (String(filename).toLowerCase().match(/\.([a-z0-9]+)$/) || [])[1] || '';
  const isZip = buffer[0] === 0x50 && buffer[1] === 0x4b;
  const isPdf = buffer.slice(0, 5).toString('latin1') === '%PDF-';
  if (isPdf || ext === 'pdf' || mime.includes('pdf')) {
    const text = await pdfText(buffer);
    if (text.replace(/\s/g, '').length < 3) {
      throw new ListFileError('This PDF is a scanned picture, so its names cannot be read. Export the list from Word or Excel instead, or copy and paste the names.');
    }
    return text;
  }
  if (isZip && (ext === 'xlsx' || ext === 'xlsm' || mime.includes('spreadsheet'))) return xlsxText(buffer);
  if (isZip && (ext === 'docx' || mime.includes('wordprocessing'))) return docxText(buffer);
  if (isZip) {
    // Unknown extension: look inside.
    const zip = await JSZip.loadAsync(buffer);
    if (zip.file('xl/workbook.xml')) return xlsxText(buffer);
    if (zip.file('word/document.xml')) return docxText(buffer);
  }
  if (ext === 'xls' || ext === 'doc' || ext === 'ods' || ext === 'odt') {
    throw new ListFileError(`Old or OpenDocument .${ext} files cannot be read. Save it as .xlsx, .docx, .csv or PDF, or copy and paste the names.`);
  }
  if (/^image\//.test(mime) || ['png', 'jpg', 'jpeg', 'heic', 'webp'].includes(ext)) {
    throw new ListFileError('Photos of a list cannot be read. Use the PDF, Word or Excel file, or copy and paste the names.');
  }
  return plainText(buffer);
}

// ── Parsing ─────────────────────────────────────────────────────────────

const GENDER = {
  m: 'male', male: 'male', boy: 'male', gabo: 'male', masculin: 'male', h: null,
  f: 'female', female: 'female', girl: 'female', gore: 'female', feminin: 'female', 'féminin': 'female',
};
const genderOf = (cell) => GENDER[String(cell).toLowerCase().replace(/[.\s]/g, '')] || null;

/** Rwandan mobile number → 07XXXXXXXX, or null. */
function phoneOf(cell) {
  const d = String(cell).replace(/[\s().\-/]/g, '');
  const m = d.match(/^(?:\+?250|00250)?0?(7\d{8})$/);
  return m ? `0${m[1]}` : null;
}

const pad = (n) => String(n).padStart(2, '0');
function validDate(y, m, d) {
  y = Number(y); m = Number(m); d = Number(d);
  if (y < 100) y += y > 50 ? 1900 : 2000;
  const now = new Date().getFullYear();
  if (y < now - 80 || y > now || m < 1 || m > 12 || d < 1 || d > 31) return null;
  const dt = new Date(Date.UTC(y, m - 1, d));
  if (dt.getUTCMonth() !== m - 1) return null;
  return `${y}-${pad(m)}-${pad(d)}`;
}

/** Common date spellings → YYYY-MM-DD (day first, as written in Rwanda; month first only when the day can't be a month). */
function dateOf(cell) {
  const s = String(cell).trim();
  let m = s.match(/^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})(?:[T ].*)?$/);
  if (m) return validDate(m[1], m[2], m[3]);
  m = s.match(/^(\d{1,2})[-/.](\d{1,2})[-/.](\d{2}|\d{4})$/);
  if (m) {
    const [a, b] = [Number(m[1]), Number(m[2])];
    return b > 12 && a <= 12 ? validDate(m[3], a, b) : validDate(m[3], b, a);
  }
  return null;
}

const NAME_RX = /^[\p{L}][\p{L}\p{M}'’`.\- ]*$/u;
const looksLikeName = (cell) => {
  const s = String(cell).trim();
  if (s.length < 2 || !NAME_RX.test(s) || genderOf(s)) return false;
  return s.split(/\s+/).length <= 6;
};
const isIndex = (cell) => /^(?:n[o°º]\.?\s*)?\d{1,4}[.)]?$/i.test(String(cell).trim());

const HEADERS = [
  ['first', /^(first|given|other|middle)\s*names?$|^pr[ée]noms?$|^izina\s*ry/i],
  ['last', /^(sur\s*name|last\s*name|family\s*name|nom|nom\s*de\s*famille)s?$/i],
  ['parentPhone', /(parent|guardian|father|mother|umubyeyi).*(phone|tel|contact|mobile|number|no)|^(phone|tel|telephone|t[ée]l[ée]phone|contact|mobile|telefone|numero|nimero)s?\b/i],
  ['parent', /parent|guardian|father|mother|umubyeyi|ababyeyi|tuteur/i],
  ['gender', /^(gender|sex|sexe|igitsina)\b/i],
  ['dob', /birth|^dob$|d\.o\.b|born|naissance|itariki|amavuko/i],
  ['index', /^(no\.?|n[°º]\.?|#|s\/?n[o°]?\.?|sn|num(ber)?|nimero)$/i],
  ['ignore', /code|^id$|matricule|observation|remark|comment|signature|^class$|stream|combination|village|address|age$/i],
  ['name', /name|izina|amazina|student|learner|pupil|nom|umunyeshuri|abanyeshuri/i],
];
const headerOf = (cell) => {
  const s = String(cell).trim();
  // Column titles are short words: "Number of students: 45" is a summary line, not a header.
  if (!s || s.length > 40 || /\d|:/.test(s)) return null;
  for (const [key, rx] of HEADERS) if (rx.test(s)) return key;
  return null;
};

const LONE_HEADER_RX = /^((student|learner|pupil)'?s?\s*)?(full\s*)?(names?|amazina|izina)\s*:?$/i;

/** "MUKAMANA aline" → "Mukamana Aline"; names already in mixed case stay as typed. */
const tidyName = (s) => {
  const allLower = s === s.toLowerCase();
  return s.split(' ').map((w) => (w.length > 1 && (allLower || w === w.toUpperCase()))
    ? w.toLowerCase().replace(/(^|[-'’])(\p{L})/gu, (_, a, b) => a + b.toUpperCase())
    : w).join(' ');
};

const NOISE_RX = /\b(total|page\s*\d|class\s*list|list\s*of|school|academic|term\s*\d|trimester|signature|head\s*teacher|teacher|boys?:|girls?:|report|year\s*\d{4}|printed|generated|republic|ministry|district|sector)\b/i;

/** Splits one line into cells: TABs, then , ; |, then runs of 2+ spaces. */
function splitCells(line) {
  if (line.includes('\t')) return line.split('\t').map((c) => c.trim());
  if (/[,;|]/.test(line)) return line.split(/[,;|]/).map((c) => c.trim().replace(/^"(.*)"$/, '$1'));
  return line.split(/\s{2,}/).map((c) => c.trim());
}

/** A single run of words: "12. Aline Mukamana F 12/03/2011 0788123456" → cells. */
function tokenCells(cell) {
  const words = String(cell).trim().replace(/^\d{1,4}\s*[.)\-:]\s*/, '').replace(/^\d{1,4}\s+(?=\p{L})/u, '').split(/\s+/);
  const cells = [];
  let name = [];
  const flush = () => { if (name.length) { cells.push(name.join(' ')); name = []; } };
  for (let i = 0; i < words.length; i++) {
    const w = words[i];
    const twoWordPhone = i + 1 < words.length ? phoneOf(w + words[i + 1]) : null;
    const threeWordPhone = i + 2 < words.length ? phoneOf(w + words[i + 1] + words[i + 2]) : null;
    if (phoneOf(w) || dateOf(w) || (genderOf(w) && w.length > 0 && (w.length > 1 || /^[MF]$/.test(w)))) { flush(); cells.push(w); }
    else if (threeWordPhone) { flush(); cells.push(threeWordPhone); i += 2; }
    else if (twoWordPhone) { flush(); cells.push(twoWordPhone); i += 1; }
    else name.push(w);
  }
  flush();
  return cells;
}

function parseStudentList(text) {
  const rows = [];
  const skipped = [];
  let header = null; // { first, last } positions known from a header row
  const seen = new Set();

  for (const raw of String(text || '').replace(/\r\n?/g, '\n').split('\n')) {
    if (rows.length >= MAX_ROWS) break;
    const line = raw.replace(/\u00a0/g, ' ').trim();
    if (!line || !/\p{L}/u.test(line)) continue;

    let cells = splitCells(line).filter((c, i, all) => c !== '' || i < all.length - 1);

    // Header row? (two or more known column titles)
    const kinds = cells.map(headerOf);
    const known = kinds.filter(Boolean);
    if (known.length >= 2 || (known.length === 1 && cells.filter(Boolean).length === 1 && LONE_HEADER_RX.test(cells.find(Boolean)))) {
      header = { hasParent: kinds.includes('parent'), hasFirstLast: kinds.includes('first') && kinds.includes('last'), lastFirst: kinds.indexOf('last') > -1 && kinds.indexOf('last') < kinds.indexOf('first') };
      continue;
    }

    if (cells.filter(Boolean).length === 1) cells = tokenCells(cells.find(Boolean));
    else cells = cells.flatMap((c) => (c && !looksLikeName(c) && !phoneOf(c) && !dateOf(c) && !genderOf(c) && !isIndex(c) && /\s/.test(c) ? tokenCells(c) : [c]));

    let gender = null;
    let dob = null;
    let phone = null;
    const names = [];
    for (const c of cells) {
      if (!c) continue;
      if (!gender && genderOf(c)) gender = genderOf(c);
      else if (!phone && phoneOf(c)) phone = phoneOf(c);
      else if (!dob && dateOf(c)) dob = dateOf(c);
      else if (isIndex(c)) continue;
      else if (looksLikeName(c)) names.push(c.replace(/\s+/g, ' ').replace(/^\d{1,4}\s*[.)\-:]?\s*/, ''));
    }
    if (!names.length) { skipped.push(line); continue; }

    let fullName;
    let parentName = null;
    if (header?.hasFirstLast && names.length >= 2) {
      fullName = `${names[0]} ${names[1]}`;
      parentName = names[2] || null;
    } else if (!header && names.length >= 2 && !names[0].includes(' ') && !names[1].includes(' ') && !phone) {
      // "Mukamana, Aline" — one student split over two cells.
      fullName = `${names[0]} ${names[1]}`;
      parentName = names[2] || null;
    } else {
      fullName = names[0];
      parentName = names[1] || null;
    }
    // With a header and no parent column, a second text column is something else (class, village…).
    if (header && !header.hasParent) parentName = null;

    const words = fullName.split(' ').length;
    const hasData = gender || dob || phone;
    if (!hasData && (NOISE_RX.test(line) || (words < 2 && !header) || words > 5)) { skipped.push(line); continue; }

    const key = fullName.toLowerCase();
    if (seen.has(key)) { skipped.push(line); continue; }
    seen.add(key);

    fullName = tidyName(fullName);
    if (parentName) parentName = tidyName(parentName);
    rows.push({
      fullName,
      ...(gender ? { gender } : {}),
      ...(dob ? { dateOfBirth: dob } : {}),
      ...(parentName || phone ? { guardians: [{ ...(parentName ? { name: parentName } : {}), ...(phone ? { phone } : {}) }] } : {}),
    });
  }
  return { rows, skipped: skipped.slice(0, 50), truncated: rows.length >= MAX_ROWS };
}

module.exports = { extractText, parseStudentList, ListFileError, MAX_ROWS, _internal: { splitCells, tokenCells, dateOf, phoneOf } };
