/** Class-list reading for the bulk student import (no database). */
const test = require('node:test');
const assert = require('node:assert/strict');
const PDFDocument = require('pdfkit');
const JSZip = require('jszip');
const { extractText, parseStudentList, ListFileError } = require('../src/services/school/studentList.service');

const names = (text) => parseStudentList(text).rows.map((r) => r.fullName);

test('plain pasted names, one per line', () => {
  assert.deepEqual(names('Aline Mukamana\nEric Niyonzima\nJean de Dieu Habimana\n'), ['Aline Mukamana', 'Eric Niyonzima', 'Jean de Dieu Habimana']);
});

test('numbered list with gender, date and phone; title and total lines skipped', () => {
  const r = parseStudentList('GS Kigali - Senior 2 A class list 2026\n1. Aline Mukamana F 12/03/2011 0788 123 456\n2) Eric Niyonzima M\nTotal: 2 students');
  assert.equal(r.rows.length, 2);
  assert.deepEqual(r.rows[0], { fullName: 'Aline Mukamana', gender: 'female', dateOfBirth: '2011-03-12', guardians: [{ phone: '0788123456' }] });
  assert.equal(r.skipped.length, 2);
});

test('Excel paste with header: surname + first name columns, parent, +250 phone', () => {
  const r = parseStudentList("No\tSurname\tFirst name\tSex\tDate of birth\tParent's name\tPhone\n1\tMUKAMANA\tAline\tF\t02/03/2011\tPaul Habimana\t+250 788 123 456\n2\tNIYONZIMA\tEric\tM\t\t\t");
  assert.deepEqual(r.rows[0], { fullName: 'Mukamana Aline', gender: 'female', dateOfBirth: '2011-03-02', guardians: [{ name: 'Paul Habimana', phone: '0788123456' }] });
  assert.deepEqual(r.rows[1], { fullName: 'Niyonzima Eric', gender: 'male' });
});

test('the old comma format still works; duplicates in the list are dropped', () => {
  const r = parseStudentList('Aline Mukamana, F, 2011-03-02, Paul Habimana, 0788123456\nEric Niyonzima, M\nEric Niyonzima, M');
  assert.equal(r.rows.length, 2);
  assert.equal(r.rows[0].guardians[0].name, 'Paul Habimana');
});

test('Kinyarwanda headers and genders; extra text column is not taken as a parent', () => {
  assert.deepEqual(parseStudentList('Amazina\tIgitsina\nUwase Grace\tGore\nMugisha Eric\tGabo').rows.map((r) => r.gender), ['female', 'male']);
  assert.equal(parseStudentList('Names\tGender\tCombination\nAline Mukamana\tF\tMPC').rows[0].guardians, undefined);
});

test('PDF table keeps its columns', async () => {
  const doc = new PDFDocument();
  const chunks = [];
  doc.on('data', (c) => chunks.push(c));
  const done = new Promise((r) => doc.on('end', r));
  const cols = [50, 80, 250, 300];
  [['No', 'Names', 'Sex', 'Parent phone'], ['1', 'MUKAMANA Aline', 'F', '0788123456'], ['2', 'Uwase Grace Marie', 'F', '']]
    .forEach((row, i) => row.forEach((c, j) => doc.fontSize(10).text(c, cols[j], 90 + i * 20, { lineBreak: false })));
  doc.end();
  await done;
  const rows = parseStudentList(await extractText(Buffer.concat(chunks), 'list.pdf')).rows;
  assert.deepEqual(rows, [{ fullName: 'Mukamana Aline', gender: 'female', guardians: [{ phone: '0788123456' }] }, { fullName: 'Uwase Grace Marie', gender: 'female' }]);
});

test('SDMS-style PDF: wrapped cells, summary line, footers, two pages, notes after the table', async () => {
  const doc = new PDFDocument({ autoFirstPage: false });
  const chunks = [];
  doc.on('data', (c) => chunks.push(c));
  const done = new Promise((r) => doc.on('end', r));
  const X = { no: 62, code: 102, names: 182, tel: 354, obs: 440 };
  const header = (y) => {
    doc.fontSize(9);
    [['S/No', X.no], ['Student Code', X.code], ['Names', 244], ['TEL', 370], ['OBSERVATIONS', X.obs]].forEach(([t, x]) => doc.text(t, x, y, { lineBreak: false }));
  };
  const row = (y, n, name, tel, obs) => {
    doc.fontSize(9).text(String(n), X.no + 8, y, { lineBreak: false });
    doc.text(`1109102200${String(n).padStart(2, '0')}`, X.code, y, { lineBreak: false });
    const nameLines = [].concat(name);
    nameLines.forEach((t, i) => doc.text(t, X.names, y + (i - (nameLines.length - 1) / 2) * 10, { lineBreak: false }));
    doc.text(tel, X.tel, y, { lineBreak: false });
    [].concat(obs || []).forEach((t, i, all) => doc.text(t, X.obs, y + (i - (all.length - 1) / 2) * 10, { lineBreak: false }));
  };
  doc.addPage();
  doc.fontSize(14).text('CLASS LIST AND PARENTS CONTACTS', 150, 40, { lineBreak: false });
  doc.fontSize(9).text('Number of students: 4', 62, 70, { lineBreak: false }).text('Phone numbers recorded: 3', 200, 70, { lineBreak: false });
  header(100);
  row(130, 1, 'Akimana Nelly', '0784000001', ['Number overwritten in the', 'original; please confirm.', 'Ask the parent.']);
  row(160, 2, ['INEZA JOYCE LYDIVINE', 'KABANYANA'], '0788000002');
  row(185, 3, 'HIRWA Aimé Trésor', '—', 'No number given');
  doc.fontSize(7).text('Printed on 21-12-2026 | Page 1', 200, 740, { lineBreak: false });
  doc.addPage();
  header(60);
  row(85, 4, 'UWASE Sandra', '+250 722 000 004', 'Same number as No. 1');
  doc.fontSize(11).text('Notes on the transcription', 62, 130, { lineBreak: false });
  doc.fontSize(9).text('Student codes and names were copied from the printed list.', 62, 150, { lineBreak: false });
  doc.end();
  await done;

  const rows = parseStudentList(await extractText(Buffer.concat(chunks), 'list.pdf')).rows;
  assert.deepEqual(rows.map((r) => [r.fullName, r.guardians?.[0]?.phone]), [
    ['Akimana Nelly', '0784000001'],
    ['Ineza Joyce Lydivine Kabanyana', '0788000002'],
    ['Hirwa Aimé Trésor', undefined],
    ['Uwase Sandra', '0722000004'],
  ]);
});

test('xlsx with shared strings and date-formatted cells', async () => {
  const z = new JSZip();
  z.file('xl/workbook.xml', '<workbook/>');
  z.file('xl/sharedStrings.xml', '<sst><si><t>Full name</t></si><si><t>Gender</t></si><si><t>Birth date</t></si><si><t>Aline Mukamana</t></si><si><t>F</t></si></sst>');
  z.file('xl/styles.xml', '<styleSheet><cellXfs count="2"><xf numFmtId="0"/><xf numFmtId="14"/></cellXfs></styleSheet>');
  z.file('xl/worksheets/sheet1.xml', '<worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>2</v></c></row><row r="2"><c r="A2" t="s"><v>3</v></c><c r="B2" t="s"><v>4</v></c><c r="C2" s="1"><v>40606</v></c></row></sheetData></worksheet>');
  const text = await extractText(await z.generateAsync({ type: 'nodebuffer' }), 'list.xlsx');
  assert.deepEqual(parseStudentList(text).rows, [{ fullName: 'Aline Mukamana', gender: 'female', dateOfBirth: '2011-03-04' }]);
});

test('unreadable formats give a clear message', async () => {
  await assert.rejects(extractText(Buffer.from('xx'), 'photo.jpg', 'image/jpeg'), ListFileError);
  await assert.rejects(extractText(Buffer.from('xx'), 'list.xls'), ListFileError);
});
