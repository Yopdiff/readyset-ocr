// Regression tests for parser bugs found in the 2026-12-08 review.
// Each test builds OCR words by hand (text + box), the same shape any OCR engine gives the parser.
import test from 'node:test';
import assert from 'node:assert/strict';
import RS from '../parser.js';

const REF = new Date(2026, 9, 20);   // Oct 20, 2026

/** One word at (x, y). */
const word = (text, x, y, w = 40) => ({ text, x0: x, x1: x + w, y0: y, y1: y + 12, conf: 95 });

/** A table row: a label in the name column, then one cell per date column (columns start at x=100, 90px apart).
 *  A cell may hold several words ("Oct 30", "11-2 5-9"); they are placed close together inside the column. */
function row(y, label, cells) {
  const out = label ? label.split(' ').map((t, i) => word(t, i * 34, y, 30)) : [];
  cells.forEach((cell, c) => {
    cell.split(' ').filter(Boolean).forEach((t, j) => out.push(word(t, 100 + c * 90 + j * 34, y, 30)));
  });
  return out;
}
const shiftsOf = (out) => out.shifts.map((s) => `${s.date} ${s.start}-${s.end}`);

// ---------------------------------------------------------------- dates

test('header "Oct 30 | Oct 31 | Nov 1 | Nov 2" keeps every date in its own column', () => {
  const words = [
    ...row(0, 'Name', ['Oct 30', 'Oct 31', 'Nov 1', 'Nov 2']),
    ...row(30, 'Jamie Park', ['9-5', 'OFF', '9-5', '10-6']),
  ];
  const out = RS.extractShifts(words, { names: ['Jamie Park'], refDate: REF });
  assert.equal(out.layout, 'grid');
  assert.deepEqual(shiftsOf(out), ['2026-10-30 09:00-17:00', '2026-11-01 09:00-17:00', '2026-11-02 10:00-18:00']);
});

test('header across the new year gets the right years', () => {
  const words = [
    ...row(0, 'Name', ['Dec 30', 'Dec 31', 'Jan 1', 'Jan 2']),
    ...row(30, 'Jamie Park', ['9-5', '9-5', 'OFF', '9-5']),
  ];
  const out = RS.extractShifts(words, { names: ['Jamie Park'], refDate: new Date(2026, 11, 20) });
  assert.deepEqual(shiftsOf(out), ['2026-12-30 09:00-17:00', '2026-12-31 09:00-17:00', '2027-01-02 09:00-17:00']);
});

test('impossible dates (2/30, Nov 31) are not produced', () => {
  const { lines } = RS.groupLines([...row(0, 'Name', ['2/28', '2/30', 'Nov 31', '3/1'])]);
  const dates = RS.findDates(lines[0], new Date(2027, 1, 10)).map((d) => d.date);
  assert.deepEqual(dates, ['2027-02-28', '2027-03-01']);
});

// ---------------------------------------------------------------- 12 h vs 24 h

test('a 24-hour clock outside the table (phone status bar) does not turn 9-5 into 9 AM - 5 AM', () => {
  const words = [
    word('14:32', 0, -60),                      // status bar
    ...row(0, 'Name', ['10/26', '10/27', '10/28']),
    ...row(30, 'Jamie Park', ['9-5', '6-1:30', 'OFF']),
  ];
  const out = RS.extractShifts(words, { names: ['Jamie Park'], refDate: REF });
  assert.deepEqual(shiftsOf(out), ['2026-10-26 09:00-17:00', '2026-10-27 06:00-13:30']);
  assert.ok(out.shifts.every((s) => s.assumed), 'AM/PM was not written, so it must stay flagged as guessed');
});

test('a 24-hour schedule still reads "5:30 - 11:00" as morning', () => {
  const words = [
    ...row(0, 'Name', ['10/26', '10/27', '10/28']),
    ...row(30, 'Jamie Park', ['5:30-11:00', '13:30-21:30', 'OFF']),
  ];
  const out = RS.extractShifts(words, { names: ['Jamie Park'], refDate: REF });
  assert.deepEqual(shiftsOf(out), ['2026-10-26 05:30-11:00', '2026-10-27 13:30-21:30']);
});

// ---------------------------------------------------------------- names

test('a look-alike name alone ("Jamie Parks" for Jamie Park) must be confirmed', () => {
  const words = [
    ...row(0, 'Name', ['10/26', '10/27', '10/28']),
    ...row(30, 'Jamie Parks', ['9-5', 'OFF', '9-5']),
  ];
  const out = RS.extractShifts(words, { names: ['Jamie Park'], refDate: REF });
  assert.ok(out.match === null || out.ambiguous, 'must not silently take another person\'s row');
});

test('an exact name still matches without asking', () => {
  const words = [
    ...row(0, 'Name', ['10/26', '10/27', '10/28']),
    ...row(30, 'Jamie Park', ['9-5', 'OFF', '9-5']),
  ];
  const out = RS.extractShifts(words, { names: ['Jamie Park'], refDate: REF });
  assert.equal(out.ambiguous, false);
});

test('a note under the table that mentions the name does not win over the real row', () => {
  const words = [
    ...row(0, 'Name', ['10/26', '10/27', '10/28']),
    ...row(30, 'Jamie P.', ['9-5', 'OFF', '9-5']),
    ...row(60, 'Sam Lee', ['OFF', '9-5', 'OFF']),
    ...row(110, 'Jamie Park', ['call', 'me', 'pls']),
  ];
  const out = RS.extractShifts(words, { names: ['Jamie Park'], refDate: REF });
  assert.equal(out.match && out.match.label, 'Jamie P.');
  assert.deepEqual(shiftsOf(out), ['2026-10-26 09:00-17:00', '2026-10-28 09:00-17:00']);
});

// ---------------------------------------------------------------- split shifts

test('parseShifts reads both halves of a split shift', () => {
  const got = RS.parseShifts('11-2 5-9').map((s) => `${s.start}-${s.end}`);
  assert.deepEqual(got, ['11:00-14:00', '17:00-21:00']);
  assert.deepEqual(RS.parseShifts('8-12, 1-5').map((s) => `${s.start}-${s.end}`), ['08:00-12:00', '13:00-17:00']);
});

test('a split shift in a grid cell gives two shifts that day', () => {
  const words = [
    ...row(0, 'Name', ['10/26', '10/27', '10/28']),
    ...row(30, 'Jamie Park', ['11-2 5-9', 'OFF', 'OFF']),
  ];
  const out = RS.extractShifts(words, { names: ['Jamie Park'], refDate: REF });
  assert.deepEqual(shiftsOf(out), ['2026-10-26 11:00-14:00', '2026-10-26 17:00-21:00']);
});

test('a personal list with one split shift stays a list (not a staff table)', () => {
  const words = [
    word('Mon', 0, 0, 30), word('Oct', 34, 0, 30), word('26', 68, 0, 20), word('11-2', 120, 0), word('5-9', 164, 0),
    word('Tue', 0, 30, 30), word('Oct', 34, 30, 30), word('27', 68, 30, 20), word('9-5', 120, 30),
    word('Thu', 0, 60, 30), word('Oct', 34, 60, 30), word('29', 68, 60, 20), word('10-6', 120, 60),
  ];
  const out = RS.extractShifts(words, { names: [], refDate: REF });
  assert.equal(out.layout, 'list');
  assert.deepEqual(shiftsOf(out), [
    '2026-10-26 11:00-14:00', '2026-10-26 17:00-21:00', '2026-10-27 09:00-17:00', '2026-10-29 10:00-18:00',
  ]);
});

// ---------------------------------------------------------------- stacked weeks

test('two week tables stacked on one screenshot: both weeks are read', () => {
  const words = [
    ...row(0, 'Name', ['10/26', '10/27', '10/28']),
    ...row(30, 'Jamie Park', ['9-5', 'OFF', 'OFF']),
    ...row(60, 'Sam Lee', ['OFF', '9-5', '9-5']),
    ...row(120, 'Name', ['11/2', '11/3', '11/4']),
    ...row(150, 'Sam Lee', ['9-5', 'OFF', 'OFF']),
    ...row(180, 'Jamie Park', ['OFF', '10-6', 'OFF']),
  ];
  const out = RS.extractShifts(words, { names: ['Jamie Park'], refDate: REF });
  assert.equal(out.ambiguous, false);
  assert.deepEqual(shiftsOf(out), ['2026-10-26 09:00-17:00', '2026-11-03 10:00-18:00']);
});

// ---------------------------------------------------------------- .ics

const utf8Length = (s) => Buffer.byteLength(s, 'utf8');

test('.ics lines are at most 75 octets, also with Korean text, and unfold to the original', () => {
  const workplace = '베이커리 씨 강남역점 새벽 근무팀';
  const ics = RS.buildICS([{ date: '2026-10-30', start: '06:00', end: '11:00' }],
    { workplace, wakeMinutes: 120, now: new Date(Date.UTC(2026, 9, 20)) });
  for (const line of ics.split('\r\n')) assert.ok(utf8Length(line) <= 75, `line too long (${utf8Length(line)}): ${line}`);
  const unfolded = ics.replace(/\r\n /g, '');
  assert.ok(unfolded.includes('SUMMARY:Work · ' + workplace));
});

test('.ics skips a shift without an end time instead of crashing', () => {
  const ics = RS.buildICS([
    { date: '2026-10-30', start: '16:00', end: null },
    { date: '2026-10-31', start: '09:00', end: '17:00' },
  ], { workplace: 'Café A', now: new Date(Date.UTC(2026, 9, 20)) });
  assert.equal((ics.match(/BEGIN:VEVENT/g) || []).length, 1);
});

test('.ics gives two different shifts on the same day and start time different UIDs', () => {
  const ics = RS.buildICS([
    { date: '2026-10-30', start: '09:00', end: '13:00' },
    { date: '2026-10-30', start: '09:00', end: '17:00' },
  ], { workplace: 'Café A', now: new Date(Date.UTC(2026, 9, 20)) });
  const uids = ics.match(/^UID:.*$/gm);
  assert.equal(new Set(uids).size, 2);
});

// ---------------------------------------------------------------- policy: weekday-only schedules

test('a schedule with weekday names only defaults to NEXT week (posted schedules are for next week)', () => {
  const words = [
    ...row(0, '', ['SUN', 'MON', 'TUE', 'WED']),
    ...row(30, 'Jamie Park', ['OFF', '9-5', 'OFF', '10-6']),
  ];
  // Tue Oct 20, 2026 → this week starts Sun Oct 18, next week Sun Oct 25
  const out = RS.extractShifts(words, { names: ['Jamie Park'], refDate: REF });
  assert.equal(out.datesAssumed, true);
  assert.equal(out.weekStart, '2026-10-25');
  assert.deepEqual(shiftsOf(out), ['2026-10-26 09:00-17:00', '2026-10-28 10:00-18:00']);
});
