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

// ================================================================ 2026-12-15 review
const NOV18 = new Date(2026, 10, 18, 12);   // Wed Nov 18, 2026
const read = (words, names = ['Jamie Park'], opts = {}) => RS.extractShifts(words, { names, refDate: NOV18, ...opts });
const WEEK = ['Mon', 'Tue', 'Wed'];

// ---------------------------------------------------------------- date formats

test('dates with a year, ISO dates and day-first dates are read', () => {
  const formats = [
    ['11/23/2026', '11/24/2026', '11/25/2026'], ['11/23/26', '11/24/26', '11/25/26'],
    ['2026-11-23', '2026-11-24', '2026-11-25'], ['2026/11/23', '2026/11/24', '2026/11/25'],
    ['11-23-2026', '11-24-2026', '11-25-2026'],
    ['23/11', '24/11', '25/11'], ['23/11/2026', '24/11/2026', '25/11/2026'],
  ];
  for (const header of formats) {
    const out = read([...row(0, 'Name', header), ...row(30, 'Jamie Park', ['9-5', 'OFF', '10-6'])]);
    assert.deepEqual(shiftsOf(out), ['2026-11-23 09:00-17:00', '2026-11-25 10:00-18:00'], header[0]);
    assert.equal(out.datesAssumed, false);
  }
});

test('"1/12 | 2/12 | 3/12" is three days in December, "12/1 | 12/2 | 12/3" too', () => {
  for (const header of [['1/12', '2/12', '3/12'], ['12/1', '12/2', '12/3']]) {
    const out = read([...row(0, 'Name', header), ...row(30, 'Jamie Park', ['9-5', 'OFF', '10-6'])]);
    assert.deepEqual(shiftsOf(out), ['2026-12-01 09:00-17:00', '2026-12-03 10:00-18:00'], header[0]);
  }
});

test('"open 24/7" above the table does not turn month-first dates around', () => {
  const out = read([word('24/7', 0, -60), ...row(0, 'Name', ['11/2', '11/3', '11/4']), ...row(30, 'Jamie Park', ['9-5', 'OFF', '10-6'])]);
  assert.deepEqual(shiftsOf(out), ['2026-11-02 09:00-17:00', '2026-11-04 10:00-18:00']);
});

// ---------------------------------------------------------------- weekday headers

const weekdayTable = (header, title) => [
  ...(title ? title.split(' ').map((t, i) => word(t, i * 34, -60, 30)) : []),
  ...row(0, 'Name', header), ...row(30, 'Jamie Park', ['9-5', 'OFF', '10-6']),
];

test('day numbers next to or under the weekday give the week', () => {
  const want = ['2026-11-30 09:00-17:00', '2026-12-02 10:00-18:00'];
  const beside = read(weekdayTable(['Mon 30', 'Tue 1', 'Wed 2']));
  assert.deepEqual(shiftsOf(beside), want);
  assert.equal(beside.datesAssumed, false);
  const under = read([...row(0, 'Name', WEEK), ...row(16, '', ['30', '1', '2']), ...row(46, 'Jamie Park', ['9-5', 'OFF', '10-6'])]);
  assert.deepEqual(shiftsOf(under), want);
  assert.equal(under.datesAssumed, false);
});

test('a week written in the title is used', () => {
  for (const title of ['Week of Nov 30, 2026', 'Nov 30 - Dec 6', 'Week of 11/30/2026', 'Week ending Dec 6']) {
    const out = read(weekdayTable(WEEK, title));
    assert.deepEqual(shiftsOf(out), ['2026-11-30 09:00-17:00', '2026-12-02 10:00-18:00'], title);
    assert.equal(out.datesAssumed, false, title);
  }
});

test('a lone date that may not be the week (printed on) stays a guess, and the chosen week always wins', () => {
  const printed = read(weekdayTable(WEEK, 'Printed Nov 18'));
  assert.deepEqual(shiftsOf(printed), ['2026-11-23 09:00-17:00', '2026-11-25 10:00-18:00']);
  assert.equal(printed.datesAssumed, true);
  const chosen = read(weekdayTable(['Mon 30', 'Tue 1', 'Wed 2'], 'Week of Nov 30'), undefined, { weekOf: '2026-12-07' });
  assert.equal(chosen.shifts[0].date, '2026-12-07');
});

// ---------------------------------------------------------------- cells with two lines

const HEADER = row(0, 'Name', ['11/23', '11/24', '11/25']);

test('a split shift written on two lines gives both shifts', () => {
  const out = read([...HEADER,
    ...row(30, 'Alex Kim', ['9-5', '9-5', 'OFF']), ...row(70, 'Jamie Park', ['11:00-14:00', 'OFF', '10:00-18:00']),
    ...row(86, '', ['17:00-21:00', '', '']), ...row(120, 'Sam Cho', ['9-5', 'OFF', '9-5'])]);
  assert.deepEqual(shiftsOf(out), ['2026-11-23 11:00-14:00', '2026-11-23 17:00-21:00', '2026-11-25 10:00-18:00']);
});

test('a time range broken over two lines is one shift, with the name beside or between the lines', () => {
  for (const [a, b] of [['9:00 AM -', '5:00 PM'], ['9:00 AM', '- 5:00 PM'], ['9:00 AM', '5:00 PM']]) {
    for (const nameY of [70, 78]) {
      const out = read([...HEADER, ...row(30, 'Alex Kim', ['9-5', '9-5', 'OFF']),
        ...row(nameY, 'Jamie Park', ['', 'OFF', '']), ...row(70, '', [a, '', '']), ...row(86, '', [b, '', '']),
        ...row(130, 'Sam Cho', ['9-5', 'OFF', '9-5'])]);
      assert.deepEqual(shiftsOf(out), ['2026-11-23 09:00-17:00'], `${a} / ${b}, name at ${nameY}`);
    }
  }
});

test('a position or hours line under the time changes nothing', () => {
  const out = read([...HEADER, ...row(30, 'Alex Kim', ['9-5', '9-5', 'OFF']), ...row(46, '', ['Server', 'Host', '']),
    ...row(80, 'Jamie Park', ['9-5', 'OFF', '10-6']), ...row(96, '', ['8.0 hrs', 'Server', 'Bar']),
    ...row(130, 'Sam Cho', ['9-5', 'OFF', '9-5'])]);
  assert.deepEqual(shiftsOf(out), ['2026-11-23 09:00-17:00', '2026-11-25 10:00-18:00']);
  assert.deepEqual(out.issues, []);
});

test("a coworker's row whose name could not be read is never added to the user's shifts", () => {
  const out = read([...HEADER, ...row(30, 'Alex Kim', ['9-5', '9-5', 'OFF']), ...row(60, 'Jamie Park', ['9-5', 'OFF', 'OFF']),
    ...row(90, '', ['1-9', '1-9', '1-9']), ...row(120, 'Sam Cho', ['9-5', 'OFF', '9-5'])]);
  assert.deepEqual(shiftsOf(out), ['2026-11-23 09:00-17:00']);
  // ...but the user hears about it, because it might be a second line of their own cell
  assert.deepEqual(out.issues.map((i) => i.date), ['2026-11-23', '2026-11-24', '2026-11-25']);
});

test('the same in a small, tight table: a line halfway between two names belongs to nobody', () => {
  for (const pitch of [17, 21, 25]) {
    const out = read([...HEADER, ...row(30, 'Jamie Park', ['9-5', '', '']), ...row(30 + pitch, '', ['1-9', '1-9', '']),
      ...row(30 + pitch * 2, 'Sam Cho', ['9-5', 'OFF', '9-5'])]);
    assert.deepEqual(shiftsOf(out), ['2026-11-23 09:00-17:00'], `rows ${pitch}px apart`);
    assert.deepEqual(out.issues.map((i) => i.date), ['2026-11-23', '2026-11-24']);
  }
});

test('a legend close under the table is not read as shifts', () => {
  const out = read([...HEADER, ...row(30, 'Alex Kim', ['A', 'A', 'X']), ...row(60, 'Jamie Park', ['A', 'X', 'A']),
    word('A', 60, 78, 10), ...['07:00', '-', '15:00'].map((t, i) => word(t, 100 + i * 34, 78, 30)),
    word('X', 60, 94, 10), word('Day', 100, 94, 20), word('off', 124, 94, 20)]);
  assert.deepEqual(shiftsOf(out), ['2026-11-23 07:00-15:00', '2026-11-25 07:00-15:00']);
  assert.deepEqual(out.issues, []);
});

test('dates as rows: the second line of a split shift goes to the right person and day', () => {
  const out = read([...row(0, 'Date', ['Alex', 'Jamie']),
    ...row(30, '11/23', ['9-5', '11-2']), ...row(46, '', ['', '5-9']),
    ...row(80, '11/24', ['9-5', 'OFF']), ...row(120, '11/25', ['OFF', '10-6']), ...row(160, '11/26', ['9-5', '9-5'])]);
  assert.equal(out.layout, 'transposed');
  assert.deepEqual(shiftsOf(out).slice(0, 3), ['2026-11-23 11:00-14:00', '2026-11-23 17:00-21:00', '2026-11-25 10:00-18:00']);
});

// ---------------------------------------------------------------- names

test('an exact name is not ambiguous because of a look-alike coworker', () => {
  const out = read([...HEADER, ...row(30, 'Jamie Parks', ['9-5', '9-5', 'OFF']), ...row(60, 'Jamie Park', ['10-6', 'OFF', 'OFF'])]);
  assert.equal(out.match.label, 'Jamie Park');
  assert.equal(out.ambiguous, false);
});

// ---------------------------------------------------------------- which days the schedule covers

test('the first and last day on the schedule are reported, with or without a shift', () => {
  const grid = read([...HEADER, ...row(30, 'Jamie Park', ['OFF', '9-5', 'OFF'])]);
  assert.deepEqual([grid.firstDate, grid.lastDate], ['2026-11-23', '2026-11-25']);
  const before = read([...HEADER, ...row(30, 'Jamie Park', ['OFF', '9-5', 'OFF'])], []);
  assert.deepEqual([before.firstDate, before.lastDate], ['2026-11-23', '2026-11-25']);
  const list = read([word('Nov', 0, 0, 24), word('2', 28, 0, 8), word('news', 40, 0, 40),
    ...row(30, 'Nov 23', ['9-5']), ...row(60, 'Nov 24', ['OFF']), ...row(90, 'Nov 25', ['10-6'])]);
  assert.equal(list.layout, 'list');
  assert.deepEqual([list.firstDate, list.lastDate], ['2026-11-23', '2026-11-25'], 'a date without a shift is not part of the schedule');
});

// ================================================================ 2026-12-20 review: never a silent wrong shift

test('legend pollution: a checkbox "X" in front of a coworker does not turn X day-off cells into shifts', () => {
  const out = read([...HEADER, ...row(30, 'X Cindy', ['9-5', 'OFF', '9-5']), ...row(60, 'Jamie Park', ['10-6', 'X', 'OFF'])]);
  assert.deepEqual(shiftsOf(out), ['2026-11-23 10:00-18:00']);
  // a real legend under the table may still give X a meaning
  const legend = read([...HEADER, ...row(30, 'Alex Kim', ['A', 'X', 'A']), ...row(60, 'Jamie Park', ['A', 'X', 'OFF']),
    word('A', 60, 100, 10), ...['07:00', '-', '15:00'].map((t, i) => word(t, 100 + i * 34, 100, 30)),
    word('X', 60, 120, 10), ...['15:00', '-', '23:00'].map((t, i) => word(t, 100 + i * 34, 120, 30))]);
  assert.deepEqual(shiftsOf(legend), ['2026-11-23 07:00-15:00', '2026-11-24 15:00-23:00']);
});

test('missing header columns: cells under unread header dates keep their own day', () => {
  const out = read([...row(0, 'Name', ['11/23', '11/24', '2/30', '11/26', 'xx', '11/28', '11/29']),
    ...row(30, 'Jamie Park', ['9-5', 'OFF', '9-5', '10-6', 'OFF', 'OFF', '9-5'])]);
  assert.equal(out.match.label, 'Jamie Park');
  assert.deepEqual(shiftsOf(out), ['2026-11-23 09:00-17:00', '2026-11-25 09:00-17:00', '2026-11-26 10:00-18:00', '2026-11-29 09:00-17:00']);
  assert.deepEqual([out.firstDate, out.lastDate], ['2026-11-23', '2026-11-29']);
  // a column whose date cannot be worked out: its shift is reported, never given a neighbour's date
  const gap = read([...row(0, 'Name', ['11/23', '11/24', 'xx', '11/27']), ...row(30, 'Jamie Park', ['OFF', 'OFF', '9-5', 'OFF'])]);
  assert.deepEqual(shiftsOf(gap), []);
  assert.ok(gap.issues.some((i) => i.raw.includes('9-5')), JSON.stringify(gap.issues));
});

test('misread header date: 11/23 11/24 11/28 11/26 is repaired to 11/25 and reported', () => {
  const out = read([...row(0, 'Name', ['11/23', '11/24', '11/28', '11/26']), ...row(30, 'Jamie Park', ['OFF', 'OFF', '9-5', 'OFF'])]);
  assert.deepEqual(shiftsOf(out), ['2026-11-25 09:00-17:00']);
  assert.ok(out.issues.some((i) => i.date === '2026-11-25' && i.raw.includes('11/28')), JSON.stringify(out.issues));
  // a schedule that skips days on purpose is left alone
  const skip = read([...row(0, 'Name', ['11/23', '11/25', '11/27']), ...row(30, 'Jamie Park', ['9-5', 'OFF', '9-5'])]);
  assert.deepEqual(shiftsOf(skip), ['2026-11-23 09:00-17:00', '2026-11-27 09:00-17:00']);
  assert.deepEqual(skip.issues, []);
  assert.equal(skip.datesAssumed, false);
  // dates that make no sense together must be confirmed
  const mixed = read([...row(0, 'Name', ['11/23', '11/29', '11/24', '11/30']), ...row(30, 'Jamie Park', ['9-5', 'OFF', '9-5', 'OFF'])]);
  assert.equal(mixed.datesAssumed, true);
});

test('same name twice in one table: two people, so the user is asked', () => {
  const out = read([...HEADER, ...row(30, 'Chris', ['9-5', 'OFF', '9-5']), ...row(60, 'Chris', ['1-9', '1-9', 'OFF'])], ['Chris']);
  assert.equal(out.ambiguous, true);
  assert.equal(out.candidates.length, 2);
  assert.ok(shiftsOf(out).length <= 2, 'the two rows must not be merged: ' + shiftsOf(out));
});

test('day-first list: "01/12 Tue 9-5", "02/12 Wed OFF"... is December', () => {
  const list = (texts) => texts.flatMap((t, i) => t.split(' ').map((q, k) => word(q, k * 50, i * 30, 40)));
  const out = read(list(['01/12 Tue 9-5', '02/12 Wed OFF', '03/12 Thu 10-6', '04/12 Fri 9-5', '07/12 Mon 10-6']));
  assert.equal(out.layout, 'list');
  assert.deepEqual(shiftsOf(out), ['2026-12-01 09:00-17:00', '2026-12-03 10:00-18:00', '2026-12-04 09:00-17:00', '2026-12-07 10:00-18:00']);
  const bare = read(list(['01/12 9-5', '02/12 OFF', '03/12 10-6']));
  assert.deepEqual(shiftsOf(bare), ['2026-12-01 09:00-17:00', '2026-12-03 10:00-18:00']);
  // undecidable and months apart: the user must check the dates
  const odd = read(list(['01/02 9-5', '05/06 10-6', '03/04 9-5']));
  assert.equal(odd.datesAssumed, true);
});

test('24-hour hint: one 13:00-21:30 cell does not turn 9-5 into a 20-hour night shift', () => {
  const out = read([...HEADER, ...row(30, 'Jamie Park', ['9-5', 'OFF', 'OFF']), ...row(60, 'Sam Cho', ['13:00-21:30', 'OFF', 'OFF'])]);
  assert.deepEqual(shiftsOf(out), ['2026-11-23 09:00-17:00']);
  assert.equal(out.shifts[0].assumed, true);
  assert.equal(RS.parseShift('06:00-22:00').assumed, true, 'a 16-hour shift must be checked');
});

test('duplicate text: a cell read twice ("9-5 9-5") is one shift', () => {
  const out = read([...HEADER, ...row(30, 'Jamie Park', ['9-5 9-5', 'OFF', 'OFF'])]);
  assert.deepEqual(shiftsOf(out), ['2026-11-23 09:00-17:00']);
  // two overlapping ranges: the second is not moved to the night, it is reported
  const two = read([...HEADER, ...row(30, 'Jamie Park', ['9-5 10-6', 'OFF', 'OFF'])]);
  assert.deepEqual(shiftsOf(two), ['2026-11-23 09:00-17:00']);
  assert.ok(two.issues.some((i) => i.date === '2026-11-23'), JSON.stringify(two.issues));
});

test('title dates do not widen the replace range: "Nov 30 - Dec 6 (posted Nov 28)" over Mon/Tue/Wed', () => {
  const title = ['Nov', '30', '-', 'Dec', '6', '(posted', 'Nov', '28)'].map((t, i) => word(t, i * 34, -40, 30));
  const out = read([...title, ...row(0, 'Name', WEEK), ...row(30, 'Jamie Park', ['9-5', 'OFF', 'OFF'])]);
  assert.equal(out.match && out.match.label, 'Jamie Park');
  assert.deepEqual(shiftsOf(out), ['2026-11-30 09:00-17:00']);
  assert.deepEqual([out.firstDate, out.lastDate], ['2026-11-30', '2026-12-02']);
});
