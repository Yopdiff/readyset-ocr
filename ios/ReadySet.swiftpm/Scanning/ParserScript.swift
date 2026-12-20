/// GENERATED from web/parser.js by `npm run sync-ios` (in web/). Do not edit here.
/// Edit web/parser.js, then run the script again.
enum ParserScript {
    static let source = #"""
/* ReadySet schedule parser — no AI, just geometry + patterns.
 *
 * Input : OCR words [{text, conf, x0, y0, x1, y1}] (any OCR engine) + the user's name(s).
 * Output: the user's shifts, which layout was detected, and anything that needs review.
 *
 * Layouts handled
 *   grid        staff are rows, dates are a header row            (Café A, Bakery C, Hotel E)
 *   transposed  dates are rows, staff are a header row            (Restaurant B)
 *   list        personal schedule: a date, then its time range    (scheduling-app screenshot)
 *
 * Works in the browser (window.ReadySet) and in Node (require).
 */
(function (root, factory) {
  const api = factory();
  if (typeof module === 'object' && module.exports) module.exports = api;
  else root.ReadySet = api;
})(typeof self !== 'undefined' ? self : this, function () {
  'use strict';

  const NAME_THRESHOLD = 0.75;
  // At or above this a name counts as the user's without asking. "J. Park" / "Park, J." (0.97) still do.
  const CONFIDENT_SCORE = 0.965;

  // ------------------------------------------------------------------ names
  const letters = (s) => s.toLowerCase().replace(/[^\p{L}]/gu, '');

  function levenshtein(a, b) {
    if (a === b) return 0;
    let prev = Array.from({ length: b.length + 1 }, (_, i) => i);
    for (let i = 1; i <= a.length; i++) {
      const cur = [i];
      for (let j = 1; j <= b.length; j++) {
        cur[j] = Math.min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1));
      }
      prev = cur;
    }
    return prev[b.length];
  }

  const similarity = (a, b) => (!a || !b ? 0 : 1 - levenshtein(a, b) / Math.max(a.length, b.length));

  /** Ways a name is commonly written on a schedule, each with a weight (1 = as good as the full name). */
  function nameVariants(name) {
    const parts = name.split(/[\s,.\-]+/).map(letters).filter(Boolean);
    if (!parts.length) return [];
    if (parts.length === 1) return [{ t: parts[0], w: 1 }];
    const first = parts[0], last = parts[parts.length - 1];
    return [
      { t: parts.join(''), w: 1 },
      { t: first + last, w: 1 },
      { t: last + first, w: 1 },
      { t: first[0] + last, w: 0.97 },   // J. Park
      { t: last + first[0], w: 0.97 },   // Park, J.
      { t: first + last[0], w: 0.9 },    // Jamie P.
      { t: last, w: 0.8 },
      { t: first, w: 0.8 },
    ];
  }

  /** 0..1: how well a label read from the schedule matches any of the user's names. */
  function scoreName(label, names) {
    const cand = letters(label);
    if (cand.length < 2) return 0;
    let best = 0;
    for (const n of names) for (const v of nameVariants(n)) best = Math.max(best, similarity(cand, v.t) * v.w);
    return best;
  }

  const cleanLabel = (s) => s.replace(/^[\d\s|.,、。:;=_\-'"‘’“”`~]+|[\s|、。:;=_'"‘’“”`~]+$/g, '').replace(/\s+/g, ' ')
    // a checkbox in front of the name, read by OCR as "V", "✓", "□"…: "V Cindy" → "Cindy"
    .replace(/^[vVxX✓✔☑☐□■]\s+(?=\p{L}{2})/u, '');

  // ------------------------------------------------------------------ times
  const MER = '(a\\.?m?\\.?|p\\.?m?\\.?)';
  const TIME_RANGE = new RegExp(
    // the colon is optional: OCR sometimes drops it ("530-1330"), and some rotas write "0600-1430"
    '(?<!\\d)(\\d{1,2})(?:[:.]?(\\d{2}))?\\s?' + MER + '?\\s?(?:[-–—~^%=_]{1,3}|\\bto\\b)\\s?' +
    '(?:(\\d{1,2})(?:[:.]?(\\d{2}))?\\s?' + MER + '?(?![\\d])|(cl|close|closing|마감))', 'i');
  const OFF = /^([o0q]ff?|x|×|휴무|휴f?|휴|쉼|[-–—]+|rest|day\s*off|not\s*scheduled|n\/a)$/i;
  const NOISE = /^[\s=.,_:;'"`|。、]+|[\s=.,_:;'"`|。、]+$/g;

  /**
   * OCR often loses or garbles the dash in a shift:
   *   "4.830" / "630.930" / "3.9" / "4.CL"  → a dot was read instead of the dash
   *   "5CL" / "SCL" / "GCL"                  → the dash vanished (S = 5, G = 6)
   * A dot followed by 0 or 5 ("3.5", "6.0", "5.50") is left alone: that is an hours total, not a shift.
   */
  function fixSeparators(text) {
    return text
      .replace(/\b[sS](?=-?(cl|close)\b)/gi, '5')
      .replace(/\bG(?=-?(cl|close)\b)/gi, '6')   // i: "CL" is usually upper case
      .replace(/(\d{1,4})\.(?=(?:\d{3,4}|[1-46-9])(?!\d)|cl\b|close\b)/gi, '$1-')
      .replace(/(?<![\d:.\-])(\d{1,4})(?=(cl|close)\b)/gi, '$1-');
  }

  const hhmm = (mins) => {
    mins = ((mins % 1440) + 1440) % 1440;
    return String(Math.floor(mins / 60)).padStart(2, '0') + ':' + String(mins % 60).padStart(2, '0');
  };

  /** Pick the candidate time that comes soonest after (dir=1) or before (dir=-1) `ref`. */
  function nearest(cands, ref, dir) {
    let best = null, bestGap = Infinity;
    for (const c of cands) {
      const gap = (((c - ref) * dir) % 1440 + 1440) % 1440;
      if (gap > 0 && gap < bestGap) { best = c; bestGap = gap; }
    }
    return best === null ? cands[0] : best;
  }

  /**
   * Read one cell. Returns
   *   {kind:'shift', start:'HH:MM', end:'HH:MM'|null, overnight, assumed, toClose}
   *   {kind:'off'} | {kind:'empty'} | {kind:'unknown', raw}
   * `assumed` = no AM/PM was written, so it was guessed (start 5–11 → AM, otherwise PM).
   * `codes`   = optional legend map, e.g. {A: {kind:'shift', ...}, X: {kind:'off'}}.
   * `hint24`  = the schedule uses a 24-hour clock elsewhere, so read "5:30 - 11:00" as 24-hour too.
   */
  function parseShift(raw, codes, hint24) {
    const bare = String(raw).replace(NOISE, '');
    if (!bare) return { kind: 'empty' };
    if (codes) {
      const c = bare.toUpperCase().replace('×', 'X');
      if (codes[c]) return Object.assign({ code: c }, codes[c]);
    }
    const m = TIME_RANGE.exec(fixSeparators(bare));
    if (!m) return OFF.test(bare) ? { kind: 'off' } : { kind: 'unknown', raw: bare };

    const h1 = +m[1], m1 = +(m[2] || 0), mer1 = m[3] ? m[3][0].toLowerCase() : null;
    const toClose = !!m[7];
    const h2 = toClose ? null : +m[4], m2 = toClose ? 0 : +(m[5] || 0), mer2 = m[6] ? m[6][0].toLowerCase() : null;
    if (m1 > 59 || m2 > 59) return { kind: 'unknown', raw: bare };

    const anyMer = mer1 || mer2;
    const own24 = !anyMer && (h1 > 12 || h2 > 12 || h1 === 0 || h2 === 0 || /(?<!\d)0\d[:.]\d{2}/.test(bare));
    const is24 = own24 || (!anyMer && !!hint24);
    const to24 = (h, mer) => (h % 12) * 60 + (mer === 'p' ? 720 : 0);
    let s, e = null, assumed = false;

    if (is24) {
      if (h1 > 24 || (h2 !== null && h2 > 24)) return { kind: 'unknown', raw: bare };
      s = h1 * 60 + m1;
      if (!toClose) e = h2 * 60 + m2;
    } else {
      if (h1 < 1 || h1 > 12 || (h2 !== null && (h2 < 1 || h2 > 12))) return { kind: 'unknown', raw: bare };
      const e12 = toClose ? null : (h2 % 12) * 60 + m2;
      const s12 = (h1 % 12) * 60 + m1;
      if (mer1) s = to24(h1, mer1) + m1;
      else if (mer2) s = nearest([s12, s12 + 720], to24(h2, mer2) + m2, -1);
      else {
        assumed = true;
        // closing shifts ("5-CL", "530-CL") start in the afternoon; only 10 or 11 "-CL" is a morning start
        const morning = toClose ? h1 >= 10 && h1 <= 11 : h1 >= 5 && h1 <= 11;
        s = s12 + (morning ? 0 : 720);
      }
      if (!toClose) e = mer2 ? to24(h2, mer2) + m2 : nearest([e12, e12 + 720], s, 1);
    }
    s %= 1440;
    if (e !== null) e %= 1440;
    // "9-5" read as 24-hour only because other cells are (13:00-21:30) would end the next morning:
    // read it as 12-hour instead, and let the user check it
    if (is24 && !own24 && e !== null && e <= s) return Object.assign(parseShift(raw, codes, false), { assumed: true });
    // a shift this long is more likely a misreading than a real shift
    if (e !== null && ((e - s + 1440) % 1440 || 1440) > 14 * 60) assumed = true;
    return {
      kind: 'shift', start: hhmm(s), end: e === null ? null : hhmm(e),
      overnight: e !== null && e <= s, assumed, toClose,
    };
  }

  /**
   * Every shift in a cell: a split shift ("11-2 5-9", "8-12, 1-5") gives two.
   * Returns [] when the cell holds no shift (day off, empty, unreadable).
   * `.dropped` lists the parts that were not used because they make no sense next to the first one
   * ("9-5 10-6": the two overlap). The caller reports them, so nothing is guessed silently.
   */
  function parseShifts(raw, codes, hint24) {
    const first = parseShift(raw, codes, hint24);
    if (first.kind !== 'shift') return [];
    if (first.code) return [first];
    const text = fixSeparators(String(raw).replace(NOISE, ''));
    const all = [], dropped = [];
    const re = new RegExp(TIME_RANGE.source, 'gi');
    let m;
    const toMin = (t) => +t.slice(0, 2) * 60 + +t.slice(3, 5);
    while ((m = re.exec(text))) {
      const r = parseShift(m[0], null, hint24);
      if (r.kind !== 'shift') continue;
      // the same range twice ("9-5 9-5": OCR read the cell twice) is one shift
      if (all.some((x) => x.start === r.start && x.end === r.end)) continue;
      const prev = all[all.length - 1];
      if (prev && prev.end) {
        // later halves come after the earlier ones: "11-2 5-9" is 5 PM, not 5 AM (only when AM/PM was guessed)
        if (r.assumed && toMin(r.start) < toMin(prev.end)) {
          const s = toMin(r.start) + 720, e = r.end === null ? null : toMin(r.end) + 720;
          Object.assign(r, { start: hhmm(s), end: e === null ? null : hhmm(e), overnight: e !== null && e % 1440 <= s % 1440 });
        }
        // ...and must not overlap the earlier half or run into the next morning ("9-5 10-6" is not 9-5 + 22:00-06:00)
        if (prev.overnight || toMin(r.start) < toMin(prev.end) || (r.assumed && r.overnight)) {
          dropped.push(m[0].trim());
          continue;
        }
      }
      all.push(r);
    }
    const out = all.length > 1 ? all : [first];
    out.dropped = dropped;
    return out;
  }

  // ------------------------------------------------------------------ dates
  const MONTHS = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
  const MONTH_RE = 'jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?';
  const WEEKDAY = /^(mon|tue|wed|thu|fri|sat|sun)[a-z]*[,.]?$|^[월화수목금토일](요일)?[,.]?$/i;
  // each md() gives [month, day] or, when the year is written, [month, day, year]
  const datePatterns = (dayFirst) => [
    // 2026-11-23, 2026/11/23
    { re: /(?<!\d)(20\d{2})([-/.])(\d{1,2})\2(\d{1,2})(?!\d)/g, md: (m) => [+m[3], +m[4], +m[1]] },
    // 11/23/2026, 11/23/26, 11-23-2026
    {
      re: /(?<![\d/.-])(\d{1,2})(?:\/(\d{1,2})\/(\d{4}|\d{2})|([-.])(\d{1,2})\4(\d{4}))(?![\d/])/g,
      md: (m) => {
        const a = +m[1], b = +(m[2] || m[5]), y = +(m[3] || m[6]);
        return [...((dayFirst || a > 12) ? [b, a] : [a, b]), y < 100 ? 2000 + y : y];
      },
    },
    // 23-Nov, 23 Nov, 23.Nov (day first). Listed before "Nov 24" so "23-Nov 24-Nov" isn't read as Nov 24.
    {
      re: new RegExp('(?<![\\d/])(\\d{1,2})[-\\s.]?(' + MONTH_RE + ')(?![a-z])', 'gi'),
      md: (m) => [MONTHS.indexOf(m[2].slice(0, 3).toLowerCase()) + 1, +m[1]],
    },
    // 10/26  (month/day, or day/month when the whole schedule is written that way)
    { re: /(?<![\d/])(\d{1,2})\s?\/\s?(\d{1,2})(?![\d/])/g, md: (m) => (dayFirst ? [+m[2], +m[1]] : [+m[1], +m[2]]) },
    // Oct 26, MonOct26, Nov l (OCR reads "1" as "l")
    {
      re: new RegExp('(?:(?<![a-z])|(?<=mon|tue|wed|thu|fri|sat|sun))(' + MONTH_RE + ')\\.?,?\\s?(\\d{1,2}|[li]\\d?|\\d[lio])(?![\\d:a-z])', 'gi'),
      md: (m) => [MONTHS.indexOf(m[1].slice(0, 3).toLowerCase()) + 1, +m[2].replace(/[li]/gi, '1').replace(/o/gi, '0')],
    },
    // 10월 26일
    { re: /(\d{1,2})\s?월\s?(\d{1,2})\s?일/g, md: (m) => [+m[1], +m[2]] },
  ];

  /**
   * Are slash dates written day first (23/11)? Yes when at least two can only be day first and none can
   * only be month first, or when a row counts up in the first number ("1/12 | 2/12 | 3/12").
   */
  const SLASH_PAIR = /(?<![\d/])(\d{1,2})\/(\d{1,2})(?:\/(?:\d{4}|\d{2}))?(?![\d/])/g;

  /**
   * How slash dates are written. Evidence, strongest first:
   *   - a date that only works one way (23/11 or 11/23)
   *   - the first number counting up while the second stays the same, along a row ("1/12 | 2/12 | 3/12")
   *     or down the lines of a list ("01/12 Tue", "02/12 Wed"…); the other way round means month first
   *   - the weekday printed beside the date: Tue, Wed… step by the same days as one reading of the dates
   * `decided` is false when nothing tells the two readings apart.
   */
  function slashOrder(lines, ref) {
    let dayOnly = 0, monthOnly = 0, countsUp = false, countsDown = false;
    const firsts = [];
    for (const l of lines) {
      const pairs = [...l.text.matchAll(SLASH_PAIR)].map((m) => [+m[1], +m[2]]);
      for (const [a, b] of pairs) {
        if (a > 12 && a <= 31 && b >= 1 && b <= 12) dayOnly++;
        if (b > 12 && b <= 31 && a >= 1 && a <= 12) monthOnly++;
      }
      if (pairs.length >= 3 && pairs.every(([a, b], i) => !i || (b === pairs[0][1] && a === pairs[i - 1][0] + 1))) countsUp = true;
      if (pairs.length) {
        // the weekday written next to the line's first date, if any
        const wi = l.words.findIndex((w) => new RegExp(SLASH_PAIR.source).test(w.text));
        const near = wi < 0 ? null : [l.words[wi - 1], l.words[wi + 1]].find((w) => w && WEEKDAY.test(w.text));
        const m = near && DAY_TOKEN.exec(near.text.replace(NOISE, ''));
        firsts.push({ a: pairs[0][0], b: pairs[0][1], wd: m ? DAY_INDEX[(m[2] || m[3]).slice(0, 3).toLowerCase()] : null });
      }
    }
    // down the lines of a list: one date per line
    const rises = (xs) => xs.every((x, i) => !i || x > xs[i - 1]);
    if (firsts.length >= 3) {
      if (firsts.every((f) => f.b === firsts[0].b) && rises(firsts.map((f) => f.a))) countsUp = true;
      if (firsts.every((f) => f.a === firsts[0].a) && rises(firsts.map((f) => f.b))) countsDown = true;
    }
    // weekdays: do they step like the day-first or the month-first dates?
    let wdDay = 0, wdMonth = 0;
    const withWd = firsts.filter((f) => f.wd != null);
    const dn = (m, d) => {
      if (m < 1 || m > 12 || d < 1 || d > 31) return null;
      const y = pickYear(m, d, ref);
      return isRealDate(y, m, d) ? dayNumber(iso(y, m, d)) : null;
    };
    withWd.slice(1).forEach((f, i) => {
      const p = withWd[i], step = (f.wd - p.wd + 7) % 7;
      const day = [dn(p.b, p.a), dn(f.b, f.a)], month = [dn(p.a, p.b), dn(f.a, f.b)];
      if (day[0] != null && day[1] != null && ((day[1] - day[0]) % 7 + 7) % 7 === step) wdDay++;
      if (month[0] != null && month[1] != null && ((month[1] - month[0]) % 7 + 7) % 7 === step) wdMonth++;
    });
    if (monthOnly > 0) return { dayFirst: false, decided: true };
    if (dayOnly >= 2 || countsUp) return { dayFirst: wdMonth <= wdDay || wdMonth < 2, decided: true };
    if (wdDay >= 2 && wdDay > wdMonth) return { dayFirst: true, decided: true };
    return { dayFirst: false, decided: countsDown || (wdMonth >= 2 && wdMonth > wdDay) || dayOnly > 0 };
  }

  const iso = (y, m, d) => y + '-' + String(m).padStart(2, '0') + '-' + String(d).padStart(2, '0');

  /** Schedules rarely show the year: pick the one that puts the date closest to `ref`. */
  function pickYear(month, day, ref) {
    let best = ref.getFullYear(), bestGap = Infinity;
    for (let y = ref.getFullYear() - 1; y <= ref.getFullYear() + 1; y++) {
      const gap = Math.abs(new Date(y, month - 1, day) - ref);
      if (gap < bestGap) { best = y; bestGap = gap; }
    }
    return best;
  }

  /** True if this day exists in that month and year (no Feb 30, no Nov 31). */
  const isRealDate = (y, month, day) => {
    const d = new Date(y, month - 1, day);
    return d.getFullYear() === y && d.getMonth() === month - 1 && d.getDate() === day;
  };

  /**
   * Do these words sit close together, like one cell? A date such as "Oct 30" is written inside one
   * column; "30" + "Oct" taken from two neighbouring columns ("Oct 30 | Oct 31") is not a date.
   */
  function wordsTouch(ws) {
    const h = median(ws.map((w) => w.y1 - w.y0)) || 10;
    for (let i = 1; i < ws.length; i++) if (ws[i].x0 - ws[i - 1].x1 > h * 1.5) return false;
    return true;
  }

  /** All dates on a line, each with the word range and x-extent it covers. */
  function findDates(line, ref, dayFirst) {
    const found = [];
    for (const p of datePatterns(dayFirst)) {
      p.re.lastIndex = 0;
      let m;
      while ((m = p.re.exec(line.text))) {
        const [month, day, written] = p.md(m);
        if (!(month >= 1 && month <= 12 && day >= 1 && day <= 31)) continue;
        const a = m.index, b = m.index + m[0].length - 1;
        if (found.some((f) => a <= f.b && b >= f.a)) continue;
        const wi0 = line.charWord[a], wi1 = line.charWord[b];
        const ws = line.words.slice(wi0, wi1 + 1);
        if (!wordsTouch(ws)) { p.re.lastIndex = m.index + 1; continue; }   // retry from the next character
        if (written && Math.abs(written - ref.getFullYear()) > 2) continue;
        const year = written || pickYear(month, day, ref);
        if (!isRealDate(year, month, day)) continue;
        const x0 = Math.min(...ws.map((w) => w.x0)), x1 = Math.max(...ws.map((w) => w.x1));
        found.push({ date: iso(year, month, day), a, b, wi0, wi1, x0, x1, xc: (x0 + x1) / 2 });
      }
    }
    return found.sort((p, q) => p.a - q.a);
  }

  // ------------------------------------------------------------------ geometry
  const median = (arr) => {
    if (!arr.length) return 0;
    const s = [...arr].sort((a, b) => a - b);
    return s[Math.floor(s.length / 2)];
  };
  const xc = (w) => (w.x0 + w.x1) / 2;

  /** Group OCR words into text lines (top to bottom), each sorted left to right. */
  function groupLines(words) {
    const ws = words.filter((w) => w.text && w.text.trim()).map((w) => Object.assign({ yc: (w.y0 + w.y1) / 2 }, w));
    const h = median(ws.map((w) => w.y1 - w.y0)) || 10;
    ws.sort((a, b) => a.yc - b.yc);
    const lines = [];
    for (const w of ws) {
      const last = lines[lines.length - 1];
      if (last && Math.abs(w.yc - last.yc) < h * 0.6) {
        last.words.push(w);
        last.yc += (w.yc - last.yc) / last.words.length;
      } else lines.push({ yc: w.yc, words: [w] });
    }
    for (const l of lines) {
      l.words.sort((a, b) => a.x0 - b.x0);
      l.text = '';
      l.charWord = [];
      l.words.forEach((w, i) => {
        if (i) { l.text += ' '; l.charWord.push(i); }
        for (let k = 0; k < w.text.length; k++) l.charWord.push(i);
        l.text += w.text;
      });
    }
    return { lines, lineHeight: h };
  }

  const joinWords = (ws) => ws.map((w) => w.text).join(' ');
  const minConf = (ws) => (ws.length ? Math.min(...ws.map((w) => (w.conf == null ? 100 : w.conf))) : 0);

  /** Cluster x-centres into column centres. */
  function clusterColumns(xs, tol) {
    const s = [...xs].sort((a, b) => a - b);
    const cols = [];
    for (const x of s) {
      const last = cols[cols.length - 1];
      if (last && x - last.max <= tol) { last.sum += x; last.n++; last.max = x; }
      else cols.push({ sum: x, n: 1, max: x });
    }
    return cols.map((c) => c.sum / c.n);
  }

  function nearestIndex(centres, x, maxDist) {
    let best = -1, bestD = maxDist;
    centres.forEach((c, i) => { const d = Math.abs(c - x); if (d <= bestD) { best = i; bestD = d; } });
    return best;
  }

  // ------------------------------------------------------------------ legend (shift codes)
  // words a legend may use beside its one time range ("A  Opening 07:00 – 15:00"); any other word (a name) means
  // the line is a table row: "X Cindy 9-5 OFF 9-5" (a checkbox read as X) must not make every X a 9-5 shift
  const LEGEND_WORD = /^([ap]\.?m?\.?|to|hrs?|hours?|shift|morning|opening|open|closing|close|cl|evening|night|mid|middle|early|late|day|swing|overnight|오전|오후|근무|시간|주간|야간|오픈|마감|미들)$/i;

  /** Lines like "A  07:00 – 15:00" or "X  Day off" define what single-letter cells mean. */
  function findLegend(lines) {
    const codes = {}, used = [], from = {};
    let shiftCodes = 0;
    for (const l of lines) {
      for (let i = 0; i < Math.min(3, l.words.length - 1); i++) {
        // anything before the code can only be a row number (OCR may misread it, e.g. "9" as "Ss")
        if (l.words.slice(0, i).some((w) => w.text.replace(NOISE, '').length > 2)) break;
        const tok = l.words[i].text.replace(NOISE, '').toUpperCase();
        if (!/^[A-Z]$/.test(tok)) continue;
        if (/^\p{L}$/u.test(l.words[i + 1].text.replace(NOISE, ''))) continue;   // "g B 15:00": B is the code
        const rest = joinWords(l.words.slice(i + 1));
        const r = parseShift(rest);
        const ranges = (fixSeparators(rest).match(new RegExp(TIME_RANGE.source, 'gi')) || []).length;
        const words = rest.replace(new RegExp(TIME_RANGE.source, 'gi'), ' ').split(/\s+/).map((w) => w.replace(NOISE, ''));
        const legendLike = r.kind === 'off' || (ranges === 1 && words.every((w) => !/\p{L}{2}/u.test(w) || LEGEND_WORD.test(w)));
        if ((r.kind === 'shift' || r.kind === 'off') && legendLike) {
          codes[tok] = r;
          from[tok] = l;
          used.push(l);
          if (r.kind === 'shift') shiftCodes++;
        }
        break;
      }
    }
    if (!shiftCodes) return null;
    Object.defineProperty(codes, 'lines', { value: used });   // not a code: these lines are not part of the table
    Object.defineProperty(codes, 'from', { value: from });    // the line each code was read from
    return codes;
  }

  /**
   * A legend is written outside the table (usually under it). A "code line" between the header and the
   * table's last row is a row of the table that happens to start with a letter: drop it.
   */
  function legendOutside(codes, lines, headers) {
    if (!codes) return null;
    const keep = {}, used = [], from = {};
    let shiftCodes = 0;
    const isRow = (l) => !codes.lines.includes(l)
      && l.words.filter((w) => ['shift', 'off'].includes(parseShift(w.text, codes).kind)).length >= 2;
    for (const tok of Object.keys(codes)) {
      const l = codes.from[tok];
      const inside = headers.some((h, i) => {
        const nextY = i + 1 < headers.length ? headers[i + 1].line.yc : Infinity;
        return l.yc > h.line.yc && lines.some((x) => x.yc > l.yc && x.yc < nextY && isRow(x));
      });
      if (inside) continue;
      keep[tok] = codes[tok];
      from[tok] = l;
      if (!used.includes(l)) used.push(l);
      if (codes[tok].kind === 'shift') shiftCodes++;
    }
    if (!shiftCodes) return null;
    Object.defineProperty(keep, 'lines', { value: used });
    Object.defineProperty(keep, 'from', { value: from });
    return keep;
  }

  // ------------------------------------------------------------------ weekday-only headers
  const DAY_INDEX = { sun: 0, mon: 1, tue: 2, wed: 3, thu: 4, fri: 5, sat: 6, '일': 0, '월': 1, '화': 2, '수': 3, '목': 4, '금': 5, '토': 6 };
  // "Mon", "Mon30", "30(월)"
  const DAY_TOKEN = /^(\d{1,2})?\(?(?:(sun|mon|tue|wed|thu|fri|sat)[a-z]*|([월화수목금토일])(?:요일)?)\)?\.?(\d{1,2})?$/i;
  const DAY_NUMBER = /^\(?([1-9]|[12]\d|3[01])(?:st|nd|rd|th|일)?\)?$/i;
  const DAY_MS = 24 * 3600 * 1000;

  /**
   * A header row of weekday names with no full dates. Where the week comes from, best first:
   *   1. the week the user chose (`chosen`)
   *   2. day numbers beside, above or under the weekdays ("Mon 30 | Tue 1")
   *   3. a week written above the table ("Week of Nov 30", "Nov 30 - Dec 6")
   *   4. a guess: next week, because schedules are usually posted for the week ahead
   * `certain` is true for 2 and 3. Otherwise the user must confirm the week.
   */
  function findWeekdayHeader(lines, dated, ref, chosen) {
    let best = null;
    for (const line of lines) {
      const days = [];
      line.words.forEach((w, i) => {
        const m = DAY_TOKEN.exec(w.text.replace(NOISE, ''));
        if (!m) return;
        const day = { wd: DAY_INDEX[(m[2] || m[3]).slice(0, 3).toLowerCase()], xc: xc(w), n: +(m[1] || m[4]) || null };
        if (!day.n) {
          const near = [line.words[i + 1], line.words[i - 1]].find((x, k) => x && DAY_NUMBER.test(x.text.replace(NOISE, ''))
            && wordsTouch(k ? [x, w] : [w, x]));
          if (near) { day.n = +DAY_NUMBER.exec(near.text.replace(NOISE, ''))[1]; day.xc = (day.xc + xc(near)) / 2; }
        }
        days.push(day);
      });
      if (days.length >= 3 && (!best || days.length > best.days.length)) best = { line, days };
    }
    if (!best) return null;
    const { line, days } = best;
    const h = median(line.words.map((w) => w.y1 - w.y0)) || 10;
    let offset = 0;
    days.forEach((d, i) => { if (i) offset += (d.wd - days[i - 1].wd + 7) % 7 || 7; d.offset = offset; });

    // day numbers on their own line, just above or under the weekdays
    let numberLine = null;
    if (!days.some((d) => d.n)) {
      for (const l of lines) {
        if (l === line || Math.abs(l.yc - line.yc) > h * 3) continue;
        const nums = days.map((d) => {
          const w = l.words.find((x) => Math.abs(xc(x) - d.xc) < h * 2 && DAY_NUMBER.test(x.text.replace(NOISE, '')));
          return w ? +DAY_NUMBER.exec(w.text.replace(NOISE, ''))[1] : null;
        });
        if (weekFromNumbers(days, nums, ref)) { days.forEach((d, i) => { d.n = nums[i]; }); numberLine = l; break; }
      }
    }

    const numbered = weekFromNumbers(days, days.map((d) => d.n), ref);
    const title = weekFromTitle(dated.filter((x) => x.line.yc < line.yc));
    let start = new Date(ref.getTime() + 7 * DAY_MS), certain = false;
    if (chosen) start = typeof chosen === 'string' ? isoDate(chosen) : new Date(chosen);
    else if (numbered) ({ start, certain } = numbered);
    else if (title) { start = isoDate(title); certain = true; }
    // the first column is the most recent such weekday on or before `start`
    start.setHours(12, 0, 0, 0);
    start.setDate(start.getDate() - ((start.getDay() - days[0].wd + 7) % 7));
    const dates = days.map((d) => {
      const dt = new Date(start);
      dt.setDate(start.getDate() + d.offset);
      return { date: iso(dt.getFullYear(), dt.getMonth() + 1, dt.getDate()), xc: d.xc };
    });
    return { line, dates, certain, numberLine };
  }

  const isoDate = (t) => new Date(+t.slice(0, 4), +t.slice(5, 7) - 1, +t.slice(8, 10));

  /** The week whose weekdays carry these day numbers, closest to `ref`. Null if they don't fit any. */
  function weekFromNumbers(days, nums, ref) {
    const seen = nums.filter(Boolean).length;
    if (seen < Math.max(2, Math.ceil(days.length * 0.6))) return null;
    const allowedMisses = seen >= 5 ? 1 : 0;   // one misread number is fine on a full week
    const fits = [];
    for (let k = -60; k <= 120; k++) {
      const start = new Date(ref.getFullYear(), ref.getMonth(), ref.getDate() + k, 12);
      if (start.getDay() !== days[0].wd) continue;
      const misses = days.filter((d, i) => nums[i]
        && new Date(start.getFullYear(), start.getMonth(), start.getDate() + d.offset).getDate() !== nums[i]).length;
      if (misses <= allowedMisses) fits.push({ start, gap: Math.abs(k) });
    }
    if (!fits.length) return null;
    fits.sort((p, q) => p.gap - q.gap);
    // February and March can have the same numbers on the same weekdays: then it is still a guess
    return { start: fits[0].start, certain: !(fits[1] && fits[1].gap <= 35) };
  }

  /** A week named above the table: "Week of Nov 30", "Nov 30 - Dec 6", "Nov 30 - 6". Not "Printed Nov 18". */
  function weekFromTitle(dated) {
    for (const { line, dates } of dated) {
      for (let i = 0; i < dates.length; i++) {
        const before = line.text.slice(i ? dates[i - 1].b + 1 : 0, dates[i].a);
        const after = line.text.slice(dates[i].b + 1, dates[i + 1] ? dates[i + 1].a : undefined);
        if (/print|post|updat|creat|generat|issued|출력|작성|게시|수정/i.test(before)) continue;
        const named = /\b(week|wk|period|from|start(s|ing)?|beginning|commencing|ending|schedule|rota|roster)\b|\bw\/|주간|주차|근무표|스케줄/i.test(before);
        const dash = /^(,?\s*20\d{2})?\s*([-–—~]|to\b)\s*/i.exec(after);
        const isRange = dash && (dates[i + 1] ? dash[0].length === after.length : /^\d{1,2}(?!\d|:)/.test(after.slice(dash[0].length)));
        if (named || isRange) return dates[i].date;
      }
    }
    return null;
  }

  /**
   * The dates on a line that can be column headers. A range ("Nov 30 - Dec 6") or a date of printing
   * ("posted Nov 28") is a title, not a column: a title line must never become the table's header,
   * or its dates would widen the days the schedule is said to cover.
   */
  function columnDates(line, dates) {
    const RANGE = /^\s*([-–—~]|to)\s*$/i;
    return dates.filter((d, i) => {
      const before = line.text.slice(i ? dates[i - 1].b + 1 : 0, d.a);
      const after = dates[i + 1] ? line.text.slice(d.b + 1, dates[i + 1].a) : '';
      return !(i && RANGE.test(before)) && !RANGE.test(after)
        && !/(print|post|updat|creat|generat|issued|출력|작성|게시|수정)\D*$/i.test(before);
    });
  }

  const dayNumber = (d) => Math.round(Date.UTC(+d.slice(0, 4), +d.slice(5, 7) - 1, +d.slice(8, 10)) / DAY_MS);
  const fromDayNumber = (n) => {
    const dt = new Date(n * DAY_MS);
    return iso(dt.getUTCFullYear(), dt.getUTCMonth() + 1, dt.getUTCDate());
  };

  /**
   * Dates in a header (or down the side of a transposed table) normally go up one day per column.
   * `cols` = [{date, k, raw}] in order, k = the column's position (0, 1, 2… with gaps for unread columns).
   *   - all agree                     → nothing to do
   *   - one date disagrees and is out of order ("11/28" between 11/24 and 11/26): misread, so it is
   *                                     repaired and reported
   *   - still rising                  → the schedule may skip days on purpose (Mon, Wed, Fri): left alone
   *   - otherwise                     → the dates cannot be trusted: the user must confirm them
   */
  function checkDateSequence(cols, out) {
    const n = cols.length;
    if (n < 3) return;
    // newest first is written too: try both directions and keep the one more dates agree with
    const [dir, bases, mode, count] = [1, -1].map((d) => {
      const bs = cols.map((c) => dayNumber(c.date) - d * c.k);
      const tally = new Map();
      bs.forEach((b) => tally.set(b, (tally.get(b) || 0) + 1));
      return [d, bs, ...[...tally].sort((p, q) => q[1] - p[1])[0]];
    }).sort((p, q) => q[3] - p[3])[0];
    if (count === n) return;
    const ordered = cols.every((c, i) => !i || (dayNumber(c.date) - dayNumber(cols[i - 1].date)) * dir > 0);
    if (ordered) return;
    if (count === n - 1) {
      const c = cols[bases.findIndex((b) => b !== mode)];
      c.date = fromDayNumber(mode + dir * c.k);
      out.issues.push({ date: c.date, raw: c.raw, header: true });
      return;
    }
    out.datesAssumed = true;
  }

  /**
   * The columns under a header row. Column spacing comes from the closest pair of columns, so a header
   * date that could not be read (a smudge, "2/30") leaves a gap instead of making every column look
   * twice as wide. A gap is filled with the missing dates when the dates on both sides agree; otherwise
   * it becomes a column without a date, whose shifts are reported instead of given to a neighbour.
   * Returns {cols: [{date|null, xc, near}], spacing}.
   */
  function headerColumns(header, out) {
    const read = header.dates.slice().sort((a, b) => a.xc - b.xc);
    const gaps = read.slice(1).map((c, i) => c.xc - read[i].xc);
    const med = median(gaps) || 60;
    const low = [...gaps].sort((a, b) => a - b)[Math.floor((gaps.length - 1) / 4)] || med;
    const spacing = low > med * 0.3 && gaps.some((g) => g > low * 1.5) ? low : med;
    const cols = read.map((d) => ({ date: d.date, xc: d.xc, k: 0, raw: d.a == null ? '' : header.line.text.slice(d.a, d.b + 1) }));
    cols.forEach((c, i) => {
      if (!i) return;
      const r = (c.xc - cols[i - 1].xc) / spacing;
      c.k = cols[i - 1].k + (Math.abs(r - Math.round(r)) <= 0.25 ? Math.max(1, Math.round(r)) : 1);
    });
    if (header.dates[0] && header.dates[0].a != null) checkDateSequence(cols, out);
    const all = [];
    cols.forEach((c, i) => {
      const next = cols[i + 1];
      all.push({ date: c.date, xc: c.xc });
      if (!next || next.k - c.k < 2) return;
      const fits = dayNumber(next.date) - dayNumber(c.date) === next.k - c.k;
      for (let k = c.k + 1; k < next.k; k++) {
        all.push({ date: fits ? fromDayNumber(dayNumber(c.date) + k - c.k) : null, xc: c.xc + (next.xc - c.xc) * (k - c.k) / (next.k - c.k), near: c.date });
      }
    });
    return { cols: all, spacing };
  }

  // ------------------------------------------------------------------ layouts
  /**
   * Does the schedule itself use a 24-hour clock (a time like 13:30)? If so, "5:30 - 11:00" in it is
   * 24-hour too. Only the table's own cells count: a phone status-bar clock ("14:32") or a note
   * elsewhere on the screenshot must not turn "9-5" into 9 AM – 5 AM.
   */
  function uses24h(cells) {
    return cells.some((c) => /(?<![\d:])(1[3-9]|2[0-3]):[0-5]\d/.test(joinWords(c.words)));
  }

  function pickMatch(candidates) {
    const sorted = [...candidates].sort((a, b) => b.score - a.score);
    const best = sorted[0];
    if (!best || best.score < NAME_THRESHOLD) return { match: null, ambiguous: false };
    const second = sorted[1];
    // Below CONFIDENT_SCORE the label only looks like the user's name ("Jamie Parks" for "Jamie Park"
    // scores 0.90): it might be a coworker, so the user must confirm it.
    // A label spelled exactly like the user's name is theirs, even next to a "Jamie Parks". Asking again
    // after they picked it would never end.
    const exact = best.score > 0.999 && !(second && second.score > 0.999);
    const ambiguous = !exact && (best.score < CONFIDENT_SCORE
      || (!!second && second.score >= NAME_THRESHOLD && best.score - second.score < 0.1));
    return { match: best, ambiguous };
  }

  function cellsToShifts(cells, codes, out, hint24) {
    for (const c of cells) {
      const raw = joinWords(c.words);
      const r = parseShift(raw, codes, hint24);
      if (!c.date) {
        // a cell whose day is unknown: never a shift, but the user hears about it
        if (r.kind === 'shift' || r.kind === 'unknown') out.issues.push({ date: c.near, raw: raw.replace(NOISE, '') });
        continue;
      }
      if (r.kind === 'shift') {
        const found = parseShifts(raw, codes, hint24);
        for (const one of found) {
          out.shifts.push({
            date: c.date, start: one.start, end: one.end, overnight: one.overnight,
            assumed: one.assumed, toClose: one.toClose, raw: raw.replace(NOISE, ''), conf: minConf(c.words),
          });
        }
        for (const d of found.dropped || []) out.issues.push({ date: c.date, raw: d });
      } else if (r.kind === 'unknown') out.issues.push({ date: c.date, raw: r.raw });
      for (const ws of c.loose || []) out.issues.push({ date: c.date, raw: joinWords(ws).replace(NOISE, '') });
    }
  }

  /**
   * A cell may take several lines: a split shift ("11-2" over "5-9"), a wrapped range ("9:00 AM -" over
   * "5:00 PM"), or a position or hours total under the time. Only one of those lines carries the row's
   * label, so the others are given to the row they sit closest to.
   *
   * A whole row whose label could not be read looks the same, only further away, and its shifts belong to
   * someone else. So a line joins a row only when it is clearly closer than two rows are to each other.
   * What doesn't join is `loose`: never used as a shift, but shown to the user as something to check.
   * `conflicts(label, line)`: true when the line has a shift where the row says OFF, so it is another row.
   */
  function joinRowLines(lines, isLabelled, conflicts) {
    const h = median(lines.flatMap((l) => l.words.map((w) => w.y1 - w.y0))) || 10;
    const gaps = lines.slice(1).map((l, i) => ({ i, gap: l.yc - lines[i].yc }));
    const labelled = lines.filter(isLabelled);
    const pitch = Math.min(...labelled.slice(1).map((l, i) => l.yc - labelled[i].yc));
    const limit = Math.min(pitch * 0.7, h * (labelled.length > 1 ? 2.2 : 1.6));
    // lines spread evenly between two labels are as likely to be rows of their own: leave them loose
    const even = new Set();
    labelled.slice(1).forEach((l, i) => {
      const from = lines.indexOf(labelled[i]), run = gaps.slice(from, lines.indexOf(l)).map((g) => g.gap);
      if (run.length > 1 && Math.max(...run) < Math.min(...run) * 1.2) run.forEach((_, k) => even.add(from + k));
    });
    const group = lines.map((l) => ({ label: isLabelled(l) ? l : null }));
    // closest lines first; on a (near) tie the line above wins, because labels usually sit at the top
    const size = (g) => Math.round(g.gap / (h * 0.25));
    for (const { i, gap } of gaps.filter((g) => g.gap <= limit && !even.has(g.i)).sort((p, q) => size(p) - size(q) || p.i - q.i)) {
      const a = group[i], b = group[i + 1];
      if (a === b || (a.label && b.label)) continue;
      const merged = a.label ? a : b;
      group.forEach((g, k) => { if (g === a || g === b) group[k] = merged; });
    }
    const rows = new Map(labelled.map((l) => [l, { lines: [], loose: [] }]));
    let above = null;
    lines.forEach((l, k) => {
      if (isLabelled(l)) above = l;
      const own = group[k].label;
      if (own) rows.get(own)[l !== own && conflicts(own, l) ? 'loose' : 'lines'].push(l);
      else if (above && (lines.slice(k).some(isLabelled) || l.yc - lines[k - 1].yc <= h * 2.2)) rows.get(above).loose.push(l);
    });
    return rows;
  }

  const HOURS_TOTAL = /^\(?\d{1,2}([.:]\d{1,2})?\)?\s*(h|hr|hrs|hours?|시간)?\.?$/i;
  const BARE_TIME = /^\d{1,2}(:\d{2}\s?([ap]\.?m?\.?)?|\s?[ap]\.?m?\.?)$/i;

  /** The words that matter in a cell. `parts` = its lines from top to bottom, `own` = the one beside the label. */
  function cellText(parts, own, codes) {
    const filled = parts.filter((p) => p.length);
    const kind = (ws) => parseShift(joinWords(ws), codes).kind;
    const digits = filled.filter((p) => /\d/.test(joinWords(p)));
    if (filled.length === 1 && filled[0][0] === own[0]) return own;
    const shifts = filled.filter((p) => kind(p) === 'shift');
    if (shifts.length) return shifts.flat();
    const off = own.length && kind(own) === 'off' ? own : filled.find((p) => kind(p) === 'off');
    if (off) return off;
    if (kind(digits.flat()) === 'shift') return digits.flat();
    const times = digits.filter((p) => BARE_TIME.test(joinWords(p)));
    if (times.length === 2) return [...times[0], Object.assign({}, times[0][0], { text: '-' }), ...times[1]];
    const unread = digits.filter((p) => !HOURS_TOTAL.test(joinWords(p)));
    return unread.length ? unread.flat() : own;
  }

  /** `cols` from headerColumns: a column whose date is unknown has date null. */
  function parseGrid(lines, header, cols, spacing, names, codes, skip) {
    const centres = cols.map((c) => c.xc);
    const leftBound = centres[0] - spacing / 2;
    const legend = (codes && codes.lines) || [];
    const labelOf = (l) => cleanLabel(joinWords(l.words.filter((w) => xc(w) < leftBound)));
    const wordsIn = (l, i) => l.words.filter((w) => xc(w) >= leftBound && nearestIndex(centres, xc(w), spacing * 0.6) === i);
    const isLabelled = (l) => letters(labelOf(l)).length >= 2 && !/^(hrs?|hours?|시간)$/i.test(labelOf(l));
    const body = lines.filter((l) => l.yc > header.yc && l !== skip && (isLabelled(l) || !legend.includes(l)));
    const kindIn = (l, i) => parseShift(joinWords(wordsIn(l, i)), codes).kind;
    const joined = joinRowLines(body, isLabelled,
      (label, l) => cols.some((c, i) => kindIn(label, i) === 'off' && kindIn(l, i) === 'shift'));
    const rows = [];
    for (const l of body.filter(isLabelled)) {
      const label = labelOf(l), { lines: own, loose } = joined.get(l);
      const cells = cols.map((c, i) => ({
        date: c.date, near: c.near,
        words: cellText(own.map((x) => wordsIn(x, i)), wordsIn(l, i), codes),
        loose: loose.map((x) => wordsIn(x, i)).filter((ws) => parseShift(joinWords(ws), codes).kind === 'shift'),
      }));
      // a shift outside every column (under a header date that could not be read) belongs to no day
      const stray = l.words.filter((w) => xc(w) >= leftBound && nearestIndex(centres, xc(w), spacing * 0.6) < 0);
      if (parseShift(joinWords(stray), codes).kind === 'shift') {
        const near = cols[nearestIndex(centres, xc(stray[0]), Infinity)];
        cells.push({ date: null, near: near.date || near.near, words: stray, loose: [] });
      }
      // a row counts as part of the table only if a cell reads as a shift or a day off:
      // a note under the table ("Jamie Park — call me pls") must not compete with the real row
      const filled = cells.filter((c) => ['shift', 'off'].includes(parseShift(joinWords(c.words), codes).kind)).length;
      rows.push({ label, score: scoreName(label, names), cells, filled, yc: l.yc });
    }
    // Keep a name even if none of its cells could be read (e.g. text on dark cells), as long as the row
    // sits inside the table — between the first and last rows that do have shifts. Lines above or
    // below the table (titles, legends, notes) are still ignored.
    const ys = rows.filter((r) => r.filled).map((r) => r.yc);
    if (!ys.length) return [];
    const top = Math.min(...ys), bottom = Math.max(...ys);
    return rows.filter((r) => r.filled || (r.yc >= top && r.yc <= bottom));
  }

  /**
   * The same person in several stacked tables is one candidate with all their cells (not two look-alikes).
   * Two rows with the same label in ONE table (`r.table`) are two people ("Chris" and "Chris"): they stay
   * two candidates, so the user is asked which one they are.
   */
  function mergeRows(rows) {
    const out = [], byName = new Map();
    for (const r of rows) {
      const key = letters(r.label);
      const seen = byName.get(key);
      if (seen && !seen.tables.has(r.table)) {
        seen.cells = seen.cells.concat(r.cells);
        seen.tables.add(r.table);
        continue;
      }
      const c = Object.assign({}, r, { cells: r.cells.slice(), tables: new Set([r.table]) });
      out.push(c);
      if (!seen) byName.set(key, c);
    }
    return out;
  }

  function parseTransposed(lines, dateLines, names) {
    const first = dateLines[0];
    const byLine = new Map(dateLines.map((dl) => [dl.line, dl]));
    const cellWords = (dl) => dl.line.words.filter((w, i) => i > dl.d.wi1);
    const h = median(dateLines.map((dl) => dl.line.words[0].y1 - dl.line.words[0].y0)) || 10;
    const centres = clusterColumns(dateLines.flatMap((dl) => cellWords(dl).map(xc)), h);
    const spacing = median(centres.slice(1).map((c, i) => c - centres[i])) || 80;
    const inColumn = (ws, i) => ws.filter((w) => nearestIndex(centres, xc(w), spacing * 0.6) === i);
    const kindIn = (ws, i) => parseShift(joinWords(inColumn(ws, i))).kind;
    const joined = joinRowLines(lines.filter((l) => l.yc >= first.line.yc), (l) => byLine.has(l),
      (label, l) => centres.some((c, i) => kindIn(cellWords(byLine.get(label)), i) === 'off' && kindIn(l.words, i) === 'shift'));
    const headerLines = lines.filter((l) => l.yc < first.line.yc).slice(-3);
    // Each line above the dates is a possible header (a screenshot may also show spreadsheet column
    // letters or a title there). Per column, keep the label that looks most like the user's name;
    // if none does, keep the one closest to the data.
    const best = centres.map(() => ({ label: '', score: 0 }));
    for (const l of headerLines) {
      const parts = centres.map(() => []);
      for (const w of l.words) {
        const i = nearestIndex(centres, xc(w), spacing * 0.6);
        if (i >= 0) parts[i].push(w.text);
      }
      parts.forEach((p, i) => {
        const label = cleanLabel(p.join(' '));
        if (letters(label).length < 2) return;
        const score = scoreName(label, names);
        if (score >= best[i].score) best[i] = { label, score };
      });
    }
    return centres.map((c, i) => {
      const label = best[i].label;
      const cells = dateLines.map((dl) => {
        const own = inColumn(cellWords(dl), i), { lines: all, loose } = joined.get(dl.line);
        return {
          date: dl.d.date,
          words: cellText(all.map((l) => (l === dl.line ? own : inColumn(l.words, i))), own, null),
          loose: loose.map((l) => inColumn(l.words, i)).filter((ws) => parseShift(joinWords(ws)).kind === 'shift'),
        };
      });
      return { label, score: scoreName(label, names), cells };
    }).filter((col) => letters(col.label).length >= 2);
  }

  /** Returns the days that have a shift or a day off (a date in a news line is not a schedule day). */
  function parseList(lines, dateLines, out, hint24) {
    const days = [];
    const isDateLine = new Set(dateLines.map((dl) => dl.line));
    for (const dl of dateLines) {
      const idx = lines.indexOf(dl.line);
      const sameLine = dl.line.words.filter((w, i) => i > dl.d.wi1);
      const tries = [sameLine];
      for (let k = idx + 1; k <= idx + 2 && k < lines.length && !isDateLine.has(lines[k]); k++) tries.push(lines[k].words);
      if (tries.some((ws) => parseShift(joinWords(ws), null, hint24).kind === 'off')) days.push(dl.d.date);
      for (const ws of tries) {
        const found = parseShifts(joinWords(ws), null, hint24);
        if (found.length) {
          days.push(dl.d.date);
          for (const r of found) {
            out.shifts.push({
              date: dl.d.date, start: r.start, end: r.end, overnight: r.overnight,
              assumed: r.assumed, toClose: r.toClose, raw: joinWords(ws).replace(NOISE, ''), conf: minConf(ws),
            });
          }
          for (const d of found.dropped || []) out.issues.push({ date: dl.d.date, raw: d });
          break;
        }
      }
    }
    return days;
  }

  /**
   * Main entry point.
   * @param words OCR words [{text, conf, x0, y0, x1, y1}]
   * @param opts  {names: string[], refDate?: Date, weekOf?: 'YYYY-MM-DD' | Date}
   *              weekOf is only used when the schedule shows weekday names but no dates.
   * @returns {layout, shifts, issues, match, ambiguous, candidates, needsName, datesAssumed, firstDate, lastDate}
   *              firstDate..lastDate = the days this schedule is about, also the ones without a shift.
   */
  function extractShifts(words, opts) {
    const names = (opts.names || []).filter((n) => n && n.trim());
    const ref = opts.refDate || new Date();
    const { lines } = groupLines(words);
    const out = { layout: 'none', shifts: [], issues: [], match: null, ambiguous: false, candidates: [], needsName: false, datesAssumed: false };

    /** Remember which days the schedule covers. */
    const cover = (days) => {
      const sorted = [...days].sort();
      if (sorted.length) Object.assign(out, { firstDate: sorted[0], lastDate: sorted[sorted.length - 1] });
    };

    const order = slashOrder(lines, ref), dayFirst = order.dayFirst;
    const dated = lines.map((line) => ({ line, dates: findDates(line, ref, dayFirst) })).filter((x) => x.dates.length);

    const useSeries = (series) => {
      out.candidates = series.map((s) => ({ label: s.label, score: +s.score.toFixed(2) })).sort((a, b) => b.score - a.score);
      const { match, ambiguous } = pickMatch(series);
      if (!match) { out.needsName = true; return; }
      out.match = { label: match.label, score: +match.score.toFixed(2) };
      out.ambiguous = ambiguous;
      return match;
    };

    // grid: a line holds a row of dates. A screenshot may stack several week tables, each with its own
    // header row: every header reads the rows below it, up to the next header.
    let headers = dated.map((x) => ({ line: x.line, dates: columnDates(x.line, x.dates) })).filter((x) => x.dates.length >= 3);
    if (!headers.length) {
      // no dates in the header? try weekday names (SUN MON TUE ...)
      const wk = findWeekdayHeader(lines, dated, ref, opts.weekOf);
      if (wk) {
        headers = [wk];
        if (!wk.certain) { out.datesAssumed = true; out.weekStart = wk.dates[0].date; }
      }
    }
    if (headers.length) {
      out.layout = 'grid';
      const codes = legendOutside(findLegend(lines), lines, headers);
      const tables = headers.map((h) => headerColumns(h, out));
      const rows = mergeRows(headers.flatMap((h, i) => {
        const nextY = i + 1 < headers.length ? headers[i + 1].line.yc : Infinity;
        return parseGrid(lines.filter((l) => l.yc < nextY), h.line, tables[i].cols, tables[i].spacing, names, codes, h.numberLine)
          .map((r) => Object.assign(r, { table: i }));
      }));
      // the days the schedule covers come from its own columns only, never from a title above it
      cover(tables.flatMap((t) => t.cols.map((c) => c.date).filter(Boolean)));
      const match = useSeries(rows);
      if (match) cellsToShifts(match.cells, codes, out, uses24h(rows.flatMap((r) => r.cells)));
      return finish(out);
    }
    if (!dated.length) return out;

    // lines that START with a date (only a weekday or row number may come before it)
    const dateLines = dated.map(({ line, dates }) => ({ line, d: dates[0] }))
      .filter(({ line, d }) => line.words.slice(0, d.wi0).every((w) => WEEKDAY.test(w.text) || !/\p{L}/u.test(w.text)));
    if (!dateLines.length) return out;

    // transposed: a date row carries several people's shifts
    // (most date rows must carry several shifts: one split shift in a personal list is not a staff table)
    const multiRows = dateLines.filter(({ line, d }) => {
      const rest = joinWords(line.words.filter((w, i) => i > d.wi1));
      return (rest.match(new RegExp(TIME_RANGE.source, 'gi')) || []).length >= 2;
    }).length;
    const multi = multiRows >= Math.max(2, Math.ceil(dateLines.length / 2));
    if (multi) {
      out.layout = 'transposed';
      const cols = mergeRows(parseTransposed(lines, dateLines, names));
      const side = dateLines.map((dl, k) => ({ date: dl.d.date, k, raw: dl.line.text.slice(dl.d.a, dl.d.b + 1) }));
      checkDateSequence(side, out);
      dateLines.forEach((dl, k) => { if (side[k].date !== dl.d.date) dl.d = Object.assign({}, dl.d, { date: side[k].date }); });
      cover(dateLines.map((dl) => dl.d.date));
      const match = useSeries(cols);
      if (match) cellsToShifts(match.cells, null, out, uses24h(cols.flatMap((c) => c.cells)));
      return finish(out);
    }

    out.layout = 'list';
    const first = lines.indexOf(dateLines[0].line), last = lines.indexOf(dateLines[dateLines.length - 1].line);
    cover(parseList(lines, dateLines, out, uses24h(lines.slice(first, last + 3).map((l) => ({ words: l.words })))));
    // "01/02, 05/06, 03/04": nothing says which number is the month, and one reading gives days months
    // apart. The user must check the dates.
    const days = dateLines.map((dl) => dayNumber(dl.d.date));
    const slashed = dateLines.some((dl) => /^\d{1,2}\s?\/\s?\d{1,2}$/.test(dl.line.text.slice(dl.d.a, dl.d.b + 1)));
    if (slashed && !order.decided && (Math.max(...days) - Math.min(...days) > 31 || days.some((d, i) => i && d < days[i - 1]))) out.datesAssumed = true;
    return finish(out);
  }

  function finish(out) {
    out.shifts.sort((a, b) => (a.date + a.start).localeCompare(b.date + b.start));
    return out;
  }

  // ------------------------------------------------------------------ calendar export (.ics)
  // Text from the user (workplace name) must never start a new calendar line:
  // any line break becomes "\n" text, and other control characters are dropped.
  const icsEscape = (s) => String(s)
    .replace(/\\/g, '\\\\').replace(/;/g, '\\;').replace(/,/g, '\\,')
    .replace(/\r\n|\r|\n/g, '\\n')
    .replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f]/g, '');
  /**
   * RFC 5545: a line is at most 75 OCTETS (UTF-8 bytes), not characters. Korean text is 3 bytes a
   * character, so folding by character count made lines that Outlook may reject. A long line continues
   * on the next line after one space (which counts toward that line's 75), never splitting a character.
   */
  const utf8Bytes = (ch) => {
    const cp = ch.codePointAt(0);
    return cp < 0x80 ? 1 : cp < 0x800 ? 2 : cp < 0x10000 ? 3 : 4;
  };
  function icsFold(line) {
    const parts = [];
    let cur = '', size = 0;
    for (const ch of line) {
      const b = utf8Bytes(ch);
      if (size + b > 75) {
        parts.push(cur);
        cur = ' ';
        size = 1;
      }
      cur += ch;
      size += b;
    }
    parts.push(cur);
    return parts.join('\r\n');
  }
  const addDays = (isoDate, n) => {
    const [y, m, d] = isoDate.split('-').map(Number);
    const dt = new Date(Date.UTC(y, m - 1, d + n));
    return iso(dt.getUTCFullYear(), dt.getUTCMonth() + 1, dt.getUTCDate());
  };
  const icsLocal = (isoDate, time) => isoDate.replace(/-/g, '') + 'T' + time.replace(':', '') + '00';
  const mins = (t) => +t.slice(0, 2) * 60 + +t.slice(3, 5);
  const pretty = (t) => {
    const h = +t.slice(0, 2), m = t.slice(3, 5);
    return ((h + 11) % 12 + 1) + ':' + m + ' ' + (h < 12 ? 'AM' : 'PM');
  };

  /**
   * Build an .ics calendar (works in Google Calendar, Outlook and Apple Calendar).
   * @param shifts [{date:'YYYY-MM-DD', start:'HH:MM', end:'HH:MM'}]  end <= start means it ends the next day
   * @param opts   {workplace, wakeMinutes?: number, reminderTime?: 'HH:MM' (evening before), now?: Date}
   * Times are "floating" local times: 06:00 means 06:00 wherever the phone is.
   */
  function buildICS(shifts, opts) {
    const workplace = opts.workplace || 'Work';
    const stamp = (opts.now || new Date()).toISOString().replace(/[-:]/g, '').replace(/\.\d+/, '');
    const slug = letters(workplace) || 'work';
    const L = ['BEGIN:VCALENDAR', 'VERSION:2.0', 'PRODID:-//ReadySet//Shift Schedule//EN', 'CALSCALE:GREGORIAN', 'METHOD:PUBLISH'];
    for (const s of shifts) {
      if (!s || !s.date || !s.start || !s.end) continue;   // e.g. "ends at close" with no end time yet: not an event
      const endDate = mins(s.end) <= mins(s.start) ? addDays(s.date, 1) : s.date;
      L.push('BEGIN:VEVENT',
        // same date, start AND end = the same shift (importing again updates it); anything else gets its own UID
        'UID:' + s.date + 'T' + s.start.replace(':', '') + '-' + s.end.replace(':', '') + '-' + slug + '@readyset.local',
        'DTSTAMP:' + stamp,
        'DTSTART:' + icsLocal(s.date, s.start),
        'DTEND:' + icsLocal(endDate, s.end),
        'SUMMARY:' + icsEscape('Work · ' + workplace),
        'DESCRIPTION:' + icsEscape(pretty(s.start) + ' – ' + pretty(s.end) + ' at ' + workplace + '. Added by ReadySet.'));
      if (opts.wakeMinutes > 0) {
        L.push('BEGIN:VALARM', 'ACTION:DISPLAY', 'TRIGGER:-PT' + Math.round(opts.wakeMinutes) + 'M',
          'DESCRIPTION:' + icsEscape('Wake up — ' + workplace + ' at ' + pretty(s.start)), 'END:VALARM');
      }
      if (opts.reminderTime) {
        const before = mins(s.start) + 1440 - mins(opts.reminderTime);   // minutes from "evening before" to shift start
        L.push('BEGIN:VALARM', 'ACTION:DISPLAY', 'TRIGGER:-PT' + before + 'M',
          'DESCRIPTION:' + icsEscape('Tomorrow: ' + workplace + ' at ' + pretty(s.start)), 'END:VALARM');
      }
      L.push('END:VEVENT');
    }
    L.push('END:VCALENDAR');
    return L.map(icsFold).join('\r\n') + '\r\n';
  }

  return { extractShifts, parseShift, parseShifts, scoreName, buildICS, groupLines, findDates, findLegend, NAME_THRESHOLD };
});
"""#
}
