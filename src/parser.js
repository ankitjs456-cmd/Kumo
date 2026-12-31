// Turns "call mom at 5pm" into {title, due}, plus link and repeats when there are any.
// "focus 45 min on X" gives {focus, title}. Returns null when no time is found,
// or {problem} when it can tell what you meant but can't do it.
var NUM = {a:1, an:1, one:1, two:2, three:3, four:4, five:5, six:6, seven:7, eight:8, nine:9, ten:10,
  fifteen:15, twenty:20, thirty:30, forty:40, "forty-five":45, sixty:60};
var DAYS = ["sunday","monday","tuesday","wednesday","thursday","friday","saturday"];
function num(s) { s = s.toLowerCase(); return NUM[s] !== undefined ? NUM[s] : parseFloat(s); }

var LINK = /(?:https?:\/\/|www\.)\S+|(?:[a-z0-9-]+\.)+[a-z]{2,}\/\S*/i;
var DAY = "(?:sun|mon|tues?|wed(?:nes)?|thu(?:rs?)?|fri|sat(?:ur)?)(?:day)?s?";
var VAGUE = ["networking", "network", "job search", "job hunt", "job hunting", "jobs", "applications", "job applications",
  "linkedin", "email", "emails", "admin", "study", "studying", "research", "reading", "cv", "cover letter", "work", "interview prep", "consulting", "marketing"];

function parseReminder(text, nowMs) {
  var link = null, lm = LINK.exec(text);
  if (lm) {
    link = lm[0].replace(/[)\]>.,;!?'"]+$/, "");
    text = text.slice(0, lm.index) + " " + text.slice(lm.index + link.length);
    if (!/^https?:/i.test(link)) link = "https://" + link;
  }
  var r = readWords(text, nowMs, link);
  if (r && r.due && link) r.link = link;
  if (r && r.due && VAGUE.indexOf(r.title.toLowerCase()) >= 0) r.vague = true;
  return r;
}

function readWords(text, nowMs, link) {
  var a, f, back;
  // "applied to Acme for Consultant" becomes a follow-up, five days later unless you say when
  if ((a = /^\s*(?:i(?:'ve|’ve| have)? )?(?:just )?applied (to|at|with|for) (.+)$/i.exec(text))) {
    var rest = a[2].replace(/\s(?:today|just now|this (?:morning|afternoon|evening)|yesterday)(?=[\s,.!]|$)/i, "").replace(/\bfollow up\b/i, "");
    var given = readWhen(rest, nowMs, link);
    if (given && given.problem) return given;
    var who = (given ? given.title : rest).replace(/\s+/g, " ").trim().replace(/[\s,.!]+$/, "").replace(/^the /i, "");
    if (!who || who === "Reminder") return {problem: "Who did you apply to? Try “applied to Acme”"};
    var role = null, p;
    if (a[1].toLowerCase() === "for" && (p = /^(.+?) (?:at|with) (.+)$/i.exec(who))) { role = p[1]; who = p[2]; }
    else if ((p = /^(.+?) (?:for|as) (?:an? |the )?(.+)$/i.exec(who))) { who = p[1]; role = p[2]; }
    var when = given ? given.due : null;
    if (when === null) {
      var n = new Date(nowMs), d = new Date(n.getFullYear(), n.getMonth(), n.getDate() + 5, 10, 0);
      while (d.getDay() === 0 || d.getDay() === 6) d = new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1, 10, 0);
      when = d.getTime();
    }
    var out = {title: "Follow up with " + who[0].toUpperCase() + who.slice(1) + (role ? " (" + role + ")" : ""), due: when, followUp: true,
      company: who[0].toUpperCase() + who.slice(1), role: role || ""};
    if (given && given.repeats) out.repeats = given.repeats;
    return out;
  }
  // "focus 45 min on Acme application", "focus on Acme application"
  if ((f = /^\s*focus(?: for)? (\d+(?:\.\d+)?) ?(m|mins?|minutes?|h|hrs?|hours?)?(?:\s+(?:(?:on|for) )?(.+?))?\s*$/i.exec(text)) ||
      ((back = /^\s*focus on (.+?)(?: for (\d+(?:\.\d+)?) ?(m|mins?|minutes?|h|hrs?|hours?))?\s*$/i.exec(text)) && !readWhen(text, nowMs, link) && (f = [0, back[2] || "45", back[3], back[1]]))) {
    var mins = Math.round(parseFloat(f[1]) * (/^h/i.test(f[2] || "") ? 60 : 1));
    if (mins < 1 || mins > 240) return {problem: "Focus can run from 1 minute to 4 hours"};
    var t = (f[3] || "").trim();
    return {focus: mins, title: t ? t[0].toUpperCase() + t.slice(1) : ""};
  }
  return readWhen(text, nowMs, link);
}

function readWhen(text, nowMs, link) {
  var s = " " + text.replace(/\s+/g, " ").trim() + " ";
  var now = new Date(nowMs), m, due = null, day = null, clock = null, usedDay = false;
  function cut() { s = s.slice(0, m.index) + " " + s.slice(m.index + m[0].length); }

  // every day, every weekday, every mon and thu, every 2 hours
  var on = null, each = null;
  if ((m = /\s(?:every|each) (?:(\d+|half an|an?) )?(minutes?|mins?|hours?|hrs?|half hour)(?=[\s,.!])/i.exec(s))) {
    var q = !m[1] ? 1 : /half/i.test(m[1]) ? 0.5 : num(m[1]);
    each = Math.round(/^m/i.test(m[2]) ? q : /half/i.test(m[2]) ? 30 : q * 60); cut();
    if (each < 5) return {problem: "The shortest repeat is every 5 minutes"};
    return done(new Date(nowMs + each * 6e4), "each:" + each);
  }
  if ((m = /\s(?:(?:every|each) (?:week ?day|working day|work day)s?|(?:on )?weekdays)(?=[\s,.!])/i.exec(s))) { cut(); on = [1, 2, 3, 4, 5]; }
  else if ((m = /\s(?:(?:every|each) weekend|(?:on )?weekends)(?=[\s,.!])/i.exec(s))) { cut(); on = [6, 0]; }
  else if ((m = /\s(?:(?:every|each) ?day|daily)(?=[\s,.!])/i.exec(s))) { cut(); on = [0, 1, 2, 3, 4, 5, 6]; }
  else if ((m = /\s(?:every|each) (morning|afternoon|evening|night)(?=[\s,.!])/i.exec(s))) {
    s = s.slice(0, m.index) + (m[1].toLowerCase() === "night" ? " tonight" : " in the " + m[1]) + s.slice(m.index + m[0].length);
    on = [0, 1, 2, 3, 4, 5, 6];
  }
  else if ((m = new RegExp("\\s(?:every|each) (" + DAY + "(?:(?:,? and |, ?| & | )" + DAY + ")*)(?=[\\s,.!])", "i").exec(s))) {
    on = []; cut();
    m[1].toLowerCase().split(/[^a-z]+/).forEach(function (w) {
      for (var i = 0; i < 7; i++) if (w && w !== "and" && DAYS[i].slice(0, 3) === w.slice(0, 3) && on.indexOf(i) < 0) on.push(i);
    });
  }
  else if (/\s(?:every|each) (?:other|second|\d+|two|three|month|year|week|fortnight|quarter)(?=[\s,.!])/i.test(s) || /\s(?:monthly|weekly|fortnightly)(?=[\s,.!])/i.test(s))
    return {problem: "I can repeat every day, weekdays, weekends or set days, like “every Monday”"};

  // half an hour
  if ((m = /\sin (?:half an hour|half hour|a half hour)(?=[\s,.!])/i.exec(s))) { cut(); return done(new Date(nowMs + 18e5)); }
  if ((m = /\sin (an|one|\d+) (?:hours? and a half)(?=[\s,.!])/i.exec(s))) { cut(); return done(new Date(nowMs + (num(m[1]) + 0.5) * 36e5)); }

  // in 20 min, in 1h 30m, in 2 days
  var word = "\\d+(?:\\.\\d+)?|" + Object.keys(NUM).sort(function (a, b) { return b.length - a.length; }).join("|");
  var unit = "seconds?|secs?|s|minutes?|mins?|m|hours?|hrs?|hr|h|days?|d|weeks?|w";
  var rel = new RegExp("\\sin (" + word + ")\\s?(" + unit + ")(?:(?: and)? ?(\\d+)\\s?(minutes?|mins?|m))?(?=[\\s,.!])", "i");
  if (!on && (m = rel.exec(s))) {
    var n = num(m[1]), u = m[2][0].toLowerCase(); cut();
    if (u === "d" || u === "w") { day = Math.round(n) * (u === "w" ? 7 : 1); usedDay = true; }
    else {
      var ms = n * {s: 1e3, m: 6e4, h: 36e5}[u] + (m[3] ? +m[3] * 6e4 : 0);
      if (!(ms > 0)) return null;
      return done(new Date(nowMs + ms));
    }
  }

  // which day
  if (day === null && !on) {
    if ((m = /\s(?:on )?(?:tomorrow|tmrw|tmr)(?=[\s,.!])/i.exec(s))) { cut(); day = 1; usedDay = true; }
    else if ((m = /\stoday(?=[\s,.!])/i.exec(s))) { cut(); day = 0; }
    else if ((m = /\s(?:(?:on|this|next) (sunday|monday|tuesday|wednesday|thursday|friday|saturday|sun|mon|tues?|wed|thurs?|thu|fri|sat)|(sunday|monday|tuesday|wednesday|thursday|friday|saturday))(?=[\s,.!])/i.exec(s))) {
      var k = (m[1] || m[2]).toLowerCase().slice(0, 3); cut();
      for (var i = 0; i < 7; i++) if (DAYS[i].slice(0, 3) === k) day = (i - now.getDay() + 7) % 7 || 7;
      usedDay = true;
    }
  }

  // what time
  if ((m = /\s(?:at )?(\d{1,2})(?:[:.](\d{2}))? ?(am|pm|a\.m\.|p\.m\.)(?=[\s,.!])/i.exec(s))) {
    var h = +m[1]; if (h < 1 || h > 12 || +(m[2] || 0) > 59) return null;
    clock = [h % 12 + (m[3][0].toLowerCase() === "p" ? 12 : 0), +(m[2] || 0)]; cut();
  } else if ((m = /\sat (\d{1,2})[:.](\d{2})(?=[\s,.!])/i.exec(s)) || (m = /\s(\d{1,2}):(\d{2})(?=[\s,.!])/.exec(s))) {
    if (+m[1] > 23 || +m[2] > 59) return null;
    clock = [+m[1], +m[2]]; clock.loose = +m[1] >= 1 && +m[1] <= 12 && m[1][0] !== "0"; cut();
  } else if ((m = /\sat (\d{1,2})(?: o'?clock)?(?=[\s,.!])/i.exec(s))) {
    if (+m[1] > 23) return null;
    clock = [+m[1], 0]; clock.loose = +m[1] >= 1 && +m[1] <= 12; cut();
  } else if ((m = /\s(?:at )?(noon|midday|midnight)(?=[\s,.!])/i.exec(s))) {
    clock = [m[1].toLowerCase() === "midnight" ? 24 : 12, 0]; cut();
  }
  if ((m = /\s(?:(?:in the )?(morning|afternoon|evening)|(tonight))(?=[\s,.!])/i.exec(s)) && (clock || day !== null || m[2] || /in the/i.test(m[0]))) {
    var part = (m[1] || "tonight").toLowerCase(); cut();
    if (!clock) clock = {morning: [9, 0], afternoon: [14, 0], evening: [19, 0], tonight: [20, 0]}[part];
    else if (clock.loose) { clock[0] = clock[0] % 12 + (part === "morning" ? 0 : 12); clock.loose = false; }
  }
  if (!clock && !usedDay && !on) return null;
  if (!clock) clock = [9, 0];

  if (on) {
    if (clock.loose && clock[0] < 7) clock[0] += 12;
    var rep = "days:" + on.slice().sort().join(",") + "@" + clock[0] % 24 + ":" + (clock[1] < 10 ? "0" : "") + clock[1];
    return done(new Date(nextRepeat(rep, nowMs)), rep);
  }

  function at(d, h, mi) { return new Date(now.getFullYear(), now.getMonth(), now.getDate() + d, h, mi); }
  if (day !== null) {
    if (clock.loose && clock[0] < 7) clock[0] += 12;             // "tomorrow at 5" means the afternoon
    due = at(day, clock[0], clock[1]);
    if (day === 0 && due <= now && clock.loose && clock[0] < 12) due = at(0, clock[0] + 12, clock[1]);
    if (due <= now) return null;
  } else if (clock.loose) {                                       // "at 5" means the next 5 o'clock
    var h12 = clock[0] % 12, c = [at(0, h12, clock[1]), at(0, h12 + 12, clock[1]), at(1, h12, clock[1])];
    for (var j = 0; j < 3 && !due; j++) if (c[j] > now) due = c[j];
    if (due.getHours() < 7 && !(now.getHours() < 7)) due = new Date(due.getTime() + 12 * 36e5);
  } else {
    due = at(0, clock[0], clock[1]);
    if (due <= now) due = at(1, clock[0], clock[1]);
  }
  return done(due);

  function done(d, repeats) {
    var t = s.replace(/\s+/g, " ").trim()
      .replace(/^(?:please )?(?:remind me|reminder|remember)(?: to| that| about)?(?=\s|$|:):?\s*/i, "")
      .replace(/^to /i, "").replace(/\s+([,.!?])/g, "$1").replace(/^[\s,.]+|[\s,]+$/g, "");
    if (!t) t = link ? "Open " + link.replace(/^https?:\/\/(?:www\.)?/i, "").split(/[\/?#]/)[0] : "Reminder";
    var out = {title: t[0].toUpperCase() + t.slice(1), due: d.getTime()};
    if (repeats) out.repeats = repeats;
    return out;
  }
}

// "Tonight" on the snooze buttons: 8pm, or 10pm if it's already evening, else 0 (button hidden).
function tonight(nowMs) {
  var n = new Date(nowMs), h = n.getHours() + n.getMinutes() / 60;
  if (h >= 21.5) return 0;
  return new Date(n.getFullYear(), n.getMonth(), n.getDate(), h < 19.5 ? 20 : 22).getTime();
}

// The next time a repeating reminder is due, strictly after afterMs
function nextRepeat(rep, afterMs) {
  var e = /^each:(\d+)$/.exec(rep), d = /^days:([\d,]+)@(\d+):(\d+)$/.exec(rep);
  if (e) return afterMs + e[1] * 6e4;
  if (!d) return 0;
  var on = d[1].split(",").map(Number), a = new Date(afterMs);
  for (var i = 0; i < 9; i++) {
    var c = new Date(a.getFullYear(), a.getMonth(), a.getDate() + i, +d[2], +d[3]);
    if (c.getTime() > afterMs && on.indexOf(c.getDay()) >= 0) return c.getTime();
  }
  return 0;
}

// If your Mac was off, don't bring a pile of old ones: jump to the latest, and drop
// yesterday's when it is due again today.
function catchUp(rep, dueMs, nowMs) {
  if (!/^days:/.test(rep) || dueMs > nowMs) return dueMs;
  var n = new Date(nowMs), today = new Date(n.getFullYear(), n.getMonth(), n.getDate()).getTime(), next;
  while ((next = nextRepeat(rep, dueMs)) && next <= nowMs) dueMs = next;
  if (dueMs < today && next && next < new Date(n.getFullYear(), n.getMonth(), n.getDate() + 1).getTime()) dueMs = next;
  return dueMs;
}

function repeatText(rep) {
  var e = /^each:(\d+)$/.exec(rep), d = /^days:([\d,]+)@(\d+):(\d+)$/.exec(rep);
  if (e) return +e[1] % 60 ? "Every " + e[1] + " min" : +e[1] === 60 ? "Every hour" : "Every " + e[1] / 60 + " hours";
  if (!d) return "";
  var names = {"0,1,2,3,4,5,6": "Every day", "1,2,3,4,5": "Every weekday", "0,6": "Every weekend"}[d[1]];
  if (!names) names = "Every " + d[1].split(",").map(function (i) { return DAYS[i][0].toUpperCase() + DAYS[i].slice(1, 3); }).join(", ");
  return names + " at " + (d[2].length < 2 ? "0" : "") + d[2] + ":" + d[3];
}
