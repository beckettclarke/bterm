// bterm homepage. No framework: the demo terminal, themes, the command palette and
// the motion samples. The download page still uses site.js.

const $ = (s, el = document) => el.querySelector(s);
const $$ = (s, el = document) => [...el.querySelectorAll(s)];
const esc = (s) => s.replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const icon = (n, c = '') => `<svg class="ic ${c}" aria-hidden="true"><use href="#i-${n}"/></svg>`;
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;
const EASE = 'cubic-bezier(.22, 1, .36, 1)';
const BREW = 'brew install --cask beckettclarke/tap/bterm';
const REPO = 'https://github.com/beckettclarke/bterm';

function toast(text) {
  const el = $('.toast');
  el.textContent = text;
  el.classList.add('on');
  clearTimeout(toast.t);
  toast.t = setTimeout(() => el.classList.remove('on'), 2000);
}

async function copy(text) {
  try { await navigator.clipboard.writeText(text); } catch {
    const t = Object.assign(document.createElement('textarea'), { value: text });
    document.body.append(t); t.select(); document.execCommand('copy'); t.remove();
  }
  toast('Copied. Paste it into your terminal.');
}

/* ===[ Themes ]================================================ */

const THEMES = { vercel: 'Vercel', github: 'GitHub Dark', supabase: 'Supabase', 'vercel-light': 'Vercel Light', 'github-light': 'GitHub Light' };
const themeNow = () => document.documentElement.dataset.theme;

function setTheme(id, { keep = true } = {}) {
  if (!THEMES[id]) return;
  document.documentElement.dataset.theme = id;
  if (keep) try { localStorage.setItem('bterm-theme', id); } catch { /* private window */ }
  $$('[data-theme-label]').forEach((el) => { el.textContent = THEMES[id]; });
  $$('[data-theme-pick]').forEach((b) => {
    const on = b.dataset.themePick === id;
    b.setAttribute('aria-checked', String(on));
    b.tabIndex = on ? 0 : -1;
  });
  $('meta[name="theme-color"]').content = getComputedStyle(document.documentElement).getPropertyValue('--chrome').trim();
  // The screenshots are the real app, one per theme
  $$('[data-shot]').forEach((img) => {
    const src = `assets/shots/${img.dataset.shot}-${id}.png`;
    if (img.getAttribute('src') !== src) img.src = src;
  });
}

function initThemes() {
  const chips = $$('[data-theme-pick]');
  chips.forEach((b, i) => {
    b.addEventListener('click', () => setTheme(b.dataset.themePick));
    b.addEventListener('keydown', (e) => {
      const d = { ArrowRight: 1, ArrowDown: 1, ArrowLeft: -1, ArrowUp: -1 }[e.key];
      if (!d) return;
      e.preventDefault();
      const n = chips[(i + d + chips.length) % chips.length];
      n.focus();
      setTheme(n.dataset.themePick);
    });
  });
  $('[data-cycle]').addEventListener('click', () => {
    const ids = Object.keys(THEMES);
    setTheme(ids[(ids.indexOf(themeNow()) + 1) % ids.length]);
  });
  setTheme(themeNow(), { keep: false });
}

/* ===[ Suggestions, shared by the demo and the list below it ]= */

const BRANCHES = [['hover-previews', '3 days ago'], ['main', '3 days ago'], ['theme-import', '3 days ago']];
const TAGS = [['v1.7.0', '3 days ago'], ['v1.6.0', '5 days ago'], ['v1.5.0', '2 weeks ago'], ['v1.4.2', '3 weeks ago']];
const FILES = {
  '': [['Resources/'], ['Sources/'], ['scripts/'], ['site/'], ['CHANGELOG.md', '4 KB'], ['LICENSE', '1 KB'], ['Package.swift', '530 bytes'], ['README.md', '16 KB'], ['build.sh', '4 KB']],
  'Sources/': [['bterm/']],
  'Sources/bterm/': [['BTermView.swift', '29 KB'], ['CommandPalette.swift', '18 KB'], ['PaneView.swift', '31 KB'], ['Session.swift', '7 KB'], ['Settings.swift', '11 KB'], ['StatusBarView.swift', '9 KB'], ['TabBarView.swift', '32 KB'], ['Theme.swift', '6 KB'], ['main.swift', '21 KB']],
  'Resources/': [['Info.plist', '3 KB'], ['dmg/'], ['licenses/']],
  'scripts/': [['cask.sh', '2 KB'], ['make-icon.swift', '5 KB'], ['package.sh', '3 KB']],
  'site/': [['assets/'], ['download/'], ['index.html', '24 KB']],
};
const it = (title, detail, ic, color, extra = {}) => ({ title, detail, ic, color, ...extra });
const DATA = {
  branch: (cur = 'main') => [
    ...BRANCHES.map(([n, d]) => (n === cur ? it(n, `current · ${d}`, 'branch', 'c2') : it(n, d, 'branch', 'c5'))),
    ...TAGS.map(([n, d]) => it(n, `tag · ${d}`, 'tag', 'c3'))],
  changed: () => [
    it('Sources/bterm/Theme.swift', 'modified', null, 'c3', { badge: 'M' }),
    it('Sources/bterm/Settings.swift', 'staged', null, 'c2', { badge: 'M' }),
    it('site/index.html', 'modified', null, 'c3', { badge: 'M' }),
    it('scripts/shots.sh', 'untracked', null, 'c4', { badge: '?' })],
  folders: () => [
    it('bterm', '~/Developer/bterm', 'clock', 'c4', { slash: true }), it('homebrew-tap', '~/Developer/homebrew-tap', 'clock', 'c4', { slash: true }),
    it('Downloads', '~/Downloads', 'clock', 'c4', { slash: true }), it('Sources', null, 'folder', 'c4', { slash: true }), it('site', null, 'folder', 'c4', { slash: true })],
  scripts: () => [
    it('dev', 'vite', 'play', 'c2'), it('build', 'tsc && vite build', 'play', 'c2'), it('test', 'vitest', 'play', 'c2'),
    it('lint', 'eslint .', 'play', 'c2'), it('preview', 'vite preview', 'play', 'c2')],
  hosts: () => [
    it('homelab', 'admin@192.168.1.20', 'network', 'c6'), it('vps', 'deploy@203.0.113.10', 'network', 'c6'),
    it('pi', 'pi@raspberrypi.local', 'network', 'c6'), it('github.com', 'known_hosts', 'network', 'd')],
  procs: () => [
    it('node', 'pid 4821 · vite --port 5173', 'cpu', 'c1', { insert: '4821' }), it('postgres', 'pid 912', 'cpu', 'c1', { insert: '912' }),
    it('python3', 'pid 7730 · manage.py runserver', 'cpu', 'c1', { insert: '7730' }), it('swift-build', 'pid 8104', 'cpu', 'c1', { insert: '8104' })],
  flags: () => [
    it('--amend', 'Amend the previous commit', 'switch', 'c6'), it('--no-edit', 'Keep the previous commit message', 'switch', 'c6'),
    it('--no-verify', 'Skip pre-commit and commit-msg hooks', 'switch', 'c6'), it('--fixup', 'Construct a fixup commit for autosquash', 'switch', 'c6'),
    it('--allow-empty', 'Create a commit with no changes', 'switch', 'c6')],
  env: () => [
    it('$EDITOR', 'vim', 'dollar', 'c2'), it('$HOME', '/Users/you', 'dollar', 'c2'), it('$LANG', 'en_CA.UTF-8', 'dollar', 'c2'),
    it('$PATH', '/opt/homebrew/bin:/usr/bin:/bin', 'dollar', 'c2'), it('$SHELL', '/bin/zsh', 'dollar', 'c2')],
  files: (dir) => (FILES[dir] || []).map(([n, d]) => (n.endsWith('/')
    ? it(n.slice(0, -1), null, 'folder', 'c4', { slash: true }) : it(n, d, 'file', n.endsWith('.swift') ? 'c1' : 'd'))),
};

// Prefix first, then a run of letters anywhere, then letters in order with gaps
function match(q, name) {
  if (!q) return { rank: 0, idx: [] };
  const a = q.toLowerCase(), b = name.toLowerCase();
  const at = b.indexOf(a);
  if (at >= 0) return { rank: at === 0 ? 3 : 2, idx: [...a].map((_, i) => at + i) };
  const idx = [];
  for (let i = 0, j = 0; i < a.length; i++, j++) {
    j = b.indexOf(a[i], j);
    if (j < 0) return null;
    idx.push(j);
  }
  return { rank: 1, idx };
}

// What the word under the cursor could be: { items, typed } or null
function suggest(line, branch) {
  const words = line.split(' ');
  const typed = words.at(-1);
  const [cmd, sub] = words;
  if (words.length < 2) return null;
  let pool, part = typed;
  if (typed.startsWith('$')) pool = DATA.env();
  else if (cmd === 'git' && words.length > 2) {
    if (typed.startsWith('-')) { if (sub === 'commit') pool = DATA.flags(); }
    else if (['switch', 'checkout', 'merge', 'rebase'].includes(sub)) pool = DATA.branch(branch);
    else if (['add', 'diff', 'restore'].includes(sub)) pool = DATA.changed();
  } else if (cmd === 'npm' && sub === 'run' && words.length > 2) pool = DATA.scripts();
  else if (cmd === 'ssh') pool = DATA.hosts();
  else if (cmd === 'kill') pool = DATA.procs();
  else if (cmd === 'cd' && !typed.includes('/')) pool = DATA.folders();
  else if (cmd === 'theme') pool = Object.entries(THEMES).map(([id, n]) => it(id, n, 'theme', 'c4'));
  else if (['ls', 'cat', 'vim', 'open', 'cd'].includes(cmd)) {
    const cut = typed.lastIndexOf('/') + 1;
    pool = DATA.files(typed.slice(0, cut));
    part = typed.slice(cut);
  }
  if (!pool) return null;
  const items = pool.map((x) => ({ ...x, m: match(part, x.title) })).filter((x) => x.m)
    .sort((a, b) => b.m.rank - a.m.rank).slice(0, 8);
  // Nothing left to complete
  if (!items.length || (items.length === 1 && items[0].title === part && !items[0].slash)) return null;
  return { items, typed: part };
}

function rows(items, sel) {
  return items.map((x, i) => {
    const hit = new Set(x.m?.idx || []);
    const name = [...x.title].map((c, j) => (hit.has(j) ? `<b>${esc(c)}</b>` : esc(c))).join('');
    const mark = x.badge ? `<span class="badge ${x.color}">${x.badge}</span>` : icon(x.ic, x.color);
    return `<div class="row${i === sel ? ' sel' : ''}" data-i="${i}">${mark}<span class="nm">${name}${x.slash ? '<s>/</s>' : ''}</span>${
      x.detail ? `<span class="dt">${esc(x.detail)}</span>` : ''}${i === sel ? `<kbd${x.detail ? '' : ' class="r"'}>⇥</kbd>` : ''}</div>`;
  }).join('');
}

/* ===[ The demo terminal ]===================================== */

function initTerminal() {
  const term = $('#term'), scroll = $('.scroll', term), out = $('.out', term), now = $('.now', term);
  const input = $('.tin', term), pop = $('.pop', term), caret = $('.caret', term);
  const ps = $('.ps', now), pre = $('.pre', now), mark = $('.mark', now), post = $('.post', now), ghost = $('.ghost', now);
  const st = { cwd: 'bterm', branch: 'main', sug: null, sel: 0, ghost: '', busy: false, demo: true, seen: false,
    hist: ['git status', 'git log --oneline -5', 'git switch theme-import', './build.sh --universal', './build.sh'], at: -1 };

  const prompt = () => `<span class="c4">${esc(st.cwd)}</span> <span class="d">on</span> <span class="c5">${esc(st.branch)}</span> <span class="c2">❯</span> `;
  const print = (html, animate = true) => {
    const d = document.createElement('div');
    d.className = animate && !reduced ? 'ln in' : 'ln';
    d.innerHTML = html;
    out.append(d);
    while (out.childElementCount > 200) out.firstElementChild.remove();
  };
  const cursor = () => {
    const box = scroll.getBoundingClientRect(), m = mark.getBoundingClientRect();
    return { x: m.left - box.left + scroll.scrollLeft, y: m.top - box.top + scroll.scrollTop };
  };

  function draw({ open = false } = {}) {
    const v = input.value, s = input.selectionStart ?? v.length;
    now.style.visibility = st.busy ? 'hidden' : '';
    caret.style.visibility = st.busy ? 'hidden' : '';
    ps.innerHTML = prompt();
    pre.textContent = v.slice(0, s);
    post.textContent = v.slice(s);
    if (open) {
      const next = s === v.length ? suggest(v, st.branch) : null;
      const kept = st.sug && next && st.sug.items[st.sel]?.title;
      st.sel = Math.max(0, kept ? next.items.findIndex((x) => x.title === kept) : 0);
      st.sug = next;
      const past = !next && v.length > 1 && s === v.length && st.hist.findLast((h) => h.startsWith(v) && h !== v);
      st.ghost = past ? past.slice(v.length) : '';
    }
    ghost.textContent = st.ghost;
    scroll.scrollTop = scroll.scrollHeight;
    const c = cursor();
    caret.style.transform = `translate(${c.x}px, ${c.y + 2}px)`;
    pop.hidden = !st.sug;
    if (!st.sug) return;
    pop.innerHTML = rows(st.sug.items, st.sel);
    // Names line up under the text they complete; the list goes above when there's no room
    const ch = $('.nm', pop).getBoundingClientRect().left - pop.getBoundingClientRect().left;
    const cw = v.length ? pre.getBoundingClientRect().width / v.length : 8;
    const top = c.y - scroll.scrollTop, x = c.x - st.sug.typed.length * cw - ch;
    pop.style.left = `${Math.max(8, Math.min(x, term.clientWidth - pop.offsetWidth - 8))}px`;
    pop.style.top = `${top + 28 + pop.offsetHeight > term.clientHeight - 8 ? top - pop.offsetHeight - 4 : top + 28}px`;
  }
  const close = () => { st.sug = null; st.ghost = ''; draw(); };
  const set = (v, open) => { input.value = v; input.setSelectionRange(v.length, v.length); draw({ open }); };

  function accept(i = st.sel) {
    const x = st.sug.items[i], base = input.value.slice(0, input.value.length - st.sug.typed.length);
    st.sug = null;
    set(base + (x.insert || x.title) + (x.slash ? '/' : ' '), !!x.slash);
  }

  const busy = (on, name) => {
    st.busy = on;
    $('.statusbar').classList.toggle('busy', on);
    $('[data-proc]').textContent = on ? name : 'zsh';
    draw();
  };

  // Output that arrives over time, a line every so often
  async function stream(name, lines) {
    busy(true, name);
    for (const [ms, html] of lines) { if (!reduced) await sleep(ms); print(html); scroll.scrollTop = scroll.scrollHeight; }
    busy(false);
  }

  async function run(line) {
    print(prompt() + esc(line), false);
    st.sug = null; st.ghost = ''; st.at = -1;
    caret.style.transition = 'none';
    input.value = '';
    const cmd = line.trim().replace(/\s+/g, ' ');
    if (cmd) { st.hist = st.hist.filter((h) => h !== cmd); st.hist.push(cmd); }
    const [a, b, c] = cmd.split(' ');
    const err = (t) => print(`<span class="d">${esc(t)}</span>`);
    if (!cmd) { /* just a new prompt */ }
    else if (cmd === 'clear') out.replaceChildren();
    else if (a === 'help') {
      print('Try one of these. The suggestions work like they do in the app.');
      [['git switch', 'switch branches'], ['./build.sh', 'build bterm, sort of'], ['ls, cat, cd', 'look around'],
        ['theme', 'repaint this page (only here, not a real command)'], ['brew install', 'copy the install command'], ['clear', 'start over']]
        .forEach(([x, y]) => print(`  <span class="c4">${x.padEnd(14)}</span><span class="d">${y}</span>`));
    } else if (a === 'theme') {
      if (THEMES[b]) { setTheme(b); print(`Now wearing ${THEMES[b]}.`); } else print(Object.keys(THEMES).join('  '));
    } else if (a === './build.sh') {
      await stream('build.sh', [[350, '› compiling (release)'], [1100, '› icon'], [350, `<span class="c2">› built build/bterm.app 1.7.0 (3.9M, arm64)</span>`]]);
    } else if (a === 'git') {
      const known = [...BRANCHES, ...TAGS].map(([n]) => n);
      if ((b === 'switch' || b === 'checkout') && c) {
        if (c === st.branch) print(`Already on '${esc(c)}'`);
        else if (known.includes(c)) { st.branch = c; print(`Switched to branch '${esc(c)}'`); }
        else err(`fatal: invalid reference: ${c}`);
      } else if (b === 'status') { print(`On branch ${esc(st.branch)}`); print('nothing to commit, working tree clean'); }
      else if (b === 'branch') BRANCHES.forEach(([n]) => print(n === st.branch ? `* <span class="c2">${n}</span>` : `  ${n}`));
      else if (b === 'log') {
        [['dc800eb', 'Release 1.7.0'], ['4fe6b40', 'Stop Ctrl-C from lagging behind buffered output floods'], ['135a119', 'Add a contributing guide'],
          ['ea2c901', 'Make status bar segments interactive'], ['d6404cc', 'Add clickable file:line paths and Command-hover previews']]
          .forEach(([h, m]) => print(`<span class="c3">${h}</span> ${m}`));
      } else err('That one needs the real app.');
    } else if (a === 'ls') {
      const dir = b ? b.replace(/\/?$/, '/') : '';
      const list = FILES[dir];
      if (list) print(list.map(([n]) => (n.endsWith('/') ? `<span class="c4">${n}</span>` : n)).join('  ')); else err(`ls: ${b}: No such file or directory`);
    } else if (a === 'cat') {
      if (b === 'README.md') { print('# bterm'); print('A small, fast, native terminal for macOS, with tabs, splits, a command palette and five themes.'); }
      else if (b === 'LICENSE') print('MIT License. Copyright (c) 2026 Beckett Clarke');
      else err(b ? `cat: ${b}: open it on GitHub instead` : 'usage: cat file');
    } else if (a === 'cd') { st.cwd = (b || '~').replace(/\/$/, '').split('/').pop() || '~'; }
    else if (a === 'pwd') print(`/Users/you/Developer/${esc(st.cwd)}`);
    else if (a === 'echo') print(esc(cmd.slice(5)));
    else if (a === 'date') print(new Date().toString());
    else if (a === 'whoami') print('someone about to download bterm');
    else if (a === 'brew') { copy(BREW); print('Copied the install command. Paste it into the terminal you have now.'); }
    else if (a === 'exit') print('This one lives in your browser. Close the tab to quit.');
    else if (['vim', 'ssh', 'kill', 'npm', 'open', 'htop', 'tmux'].includes(a)) err(`${a} needs the real app.`);
    else err(`zsh: command not found: ${a}`);
    draw();
    requestAnimationFrame(() => { caret.style.transition = ''; });
  }

  // The demo plays once, then waits. Touching the terminal hands it over.
  const live = () => st.demo;
  const stop = () => { st.demo = false; };
  async function type(text, ms = 70) {
    for (const ch of text) { if (!live()) return; await sleep(ms + Math.random() * 40); if (!live()) return; set(input.value + ch, true); }
  }
  async function play() {
    if (reduced) { set('git switch ', true); return; }
    await sleep(900);
    await type('./bu'); await sleep(900); if (!live()) return;
    set('./build.sh', false); st.ghost = ''; draw(); await sleep(450); if (!live()) return;
    await run('./build.sh'); await sleep(500); if (!live()) return;
    await type('git switch '); await sleep(1100); if (!live()) return;
    st.sel = 2; draw(); await sleep(700); if (!live()) return;
    accept(); await sleep(500); if (!live()) return;
    await run('git switch theme-import'); await sleep(700); if (!live()) return;
    await type('git add ');
  }

  input.addEventListener('focus', () => { stop(); term.classList.add('focus'); });
  input.addEventListener('blur', () => { term.classList.remove('focus'); if (st.seen) close(); });
  input.addEventListener('input', () => {
    if (st.busy) { input.value = ''; return; }
    st.seen = true;
    term.classList.add('typing');
    clearTimeout(st.t);
    st.t = setTimeout(() => term.classList.remove('typing'), 500);
    draw({ open: true });
  });
  document.addEventListener('selectionchange', () => { if (document.activeElement === input) draw(); });
  input.addEventListener('keydown', (e) => {
    if (e.isComposing || (e.metaKey && e.key !== 'k')) return;
    const eat = () => e.preventDefault();
    if (st.busy) { if (e.key !== 'Tab') eat(); return; }
    const end = input.selectionStart === input.value.length;
    if (e.ctrlKey && e.key === 'c') { eat(); print(`${prompt()}${esc(input.value)}^C`, false); set('', false); close(); }
    else if ((e.ctrlKey && e.key === 'l') || (e.metaKey && e.key === 'k')) { eat(); out.replaceChildren(); draw(); }
    else if (e.key === 'Enter') { eat(); st.seen = true; run(input.value); }
    else if (e.key === 'Tab' && !e.shiftKey && st.sug) { eat(); accept(); }
    else if (e.key === 'ArrowRight' && end && st.ghost) {
      eat();
      const word = e.altKey ? st.ghost.match(/^\s*\S+/)[0] : st.ghost;
      set(input.value + word, e.altKey);
      if (!e.altKey) close();
    } else if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      eat();
      const d = e.key === 'ArrowDown' ? 1 : -1;
      if (st.sug && !(d < 0 && st.sel === 0)) { st.sel = Math.min(st.sel + d, st.sug.items.length - 1); draw(); return; }
      if (!st.hist.length) return;
      st.sug = null; st.ghost = '';
      st.at = Math.max(-1, Math.min(st.at - d, st.hist.length - 1));
      set(st.at < 0 ? '' : st.hist.at(-1 - st.at), false);
    } else if (e.key === 'Escape') { eat(); if (st.sug || st.ghost) close(); else input.blur(); }
  });
  pop.addEventListener('pointerdown', (e) => {
    const r = e.target.closest('.row');
    e.preventDefault();
    if (r) { stop(); st.seen = true; accept(+r.dataset.i); input.focus({ preventScroll: true }); }
  });
  term.addEventListener('click', (e) => { if (!e.target.closest('.pop') && !String(getSelection())) input.focus({ preventScroll: true }); });

  print('<span class="d">A demo of bterm, running in your browser. Click and type, or try </span>help<span class="d">.</span>', false);
  draw();
  document.fonts?.ready.then(() => draw());
  new ResizeObserver(() => draw()).observe(term);
  play();
}

/* ===[ Hero: headline ghost text and the divider ]============= */

function initHero() {
  const h1 = $('h1');
  const take = () => h1.classList.add('done');
  $('.h-key').addEventListener('click', take);
  addEventListener('keydown', (e) => {
    if (e.key === 'ArrowRight' && !e.metaKey && !e.altKey && !e.target.closest?.('input, button, a, [role="separator"], dialog')) take();
  });

  const hero = $('.hero'), bar = $('.divider'), term = $('#term'), read = $('.readout', term);
  const probe = Object.assign(document.createElement('span'), { textContent: '0'.repeat(50) });
  probe.style.cssText = 'position:absolute;visibility:hidden';
  term.append(probe);
  let t;
  const move = (pct) => {
    const v = Math.max(30, Math.min(65, pct));
    hero.style.setProperty('--split', `${v}%`);
    bar.setAttribute('aria-valuenow', Math.round(v));
    const cols = Math.floor((term.clientWidth - 48) / (probe.getBoundingClientRect().width / 50)), n = Math.floor((term.clientHeight - 44) / 24);
    read.textContent = `${cols} × ${n}`;
    read.classList.add('on');
    clearTimeout(t);
    t = setTimeout(() => read.classList.remove('on'), 700);
  };
  bar.addEventListener('pointerdown', (e) => { bar.setPointerCapture(e.pointerId); bar.classList.add('drag'); e.preventDefault(); });
  bar.addEventListener('pointermove', (e) => { if (bar.classList.contains('drag')) move((e.clientX / hero.clientWidth) * 100); });
  ['pointerup', 'pointercancel'].forEach((n) => bar.addEventListener(n, () => bar.classList.remove('drag')));
  bar.addEventListener('dblclick', () => move(46));
  bar.addEventListener('keydown', (e) => {
    const d = { ArrowLeft: -2, ArrowRight: 2 }[e.key];
    if (d) { e.preventDefault(); move(+bar.getAttribute('aria-valuenow') + d); }
  });
}

/* ===[ Tab bar and status bar ]================================ */

function initChrome() {
  const tabs = $$('.tab'), line = $('.tab-line'), label = $('[data-dir-label]');
  const secs = $$('main [data-dir]');
  let cur;
  const update = (force) => {
    const mid = innerHeight * 0.4;
    const at = secs.findLast((s) => s.getBoundingClientRect().top <= mid);
    if (at === cur && force !== true) return;
    cur = at;
    let on;
    tabs.forEach((t) => {
      const yes = !!at && t.hash === `#${at.id}`;
      t.classList.toggle('on', yes);
      if (yes) { t.setAttribute('aria-current', 'true'); on = t; } else t.removeAttribute('aria-current');
    });
    line.style.opacity = on ? 1 : 0;
    if (on) line.style.transform = `translateX(${on.offsetLeft + 12}px) scaleX(${on.offsetWidth - 28})`;
    label.textContent = at ? `~/bterm/${at.dataset.dir}` : '~/bterm';
  };
  let tick = false;
  addEventListener('scroll', () => { if (!tick) { tick = true; requestAnimationFrame(() => { tick = false; update(); }); } }, { passive: true });
  const size = () => { $('[data-grid]').textContent = `${Math.floor(innerWidth / 8.4)} × ${Math.floor(innerHeight / 22)}`; update(true); };
  addEventListener('resize', size);
  document.fonts?.ready.then(size);
  size();
}

/* ===[ Kinds of suggestion ]=================================== */

function initKinds() {
  const show = $('#kshow'), btns = $$('.klist button');
  const kinds = [
    ['git switch ', () => DATA.branch(), ''], ['git add ', DATA.changed, ''], ['cd ', DATA.folders, ''], ['npm run ', DATA.scripts, ''],
    ['ssh ', DATA.hosts, ''], ['kill ', DATA.procs, ''], ['git commit --', DATA.flags, '--'], ['echo $', DATA.env, '$']];
  const pick = (i, focus) => {
    btns.forEach((b, j) => { b.setAttribute('aria-selected', String(i === j)); b.tabIndex = i === j ? 0 : -1; });
    if (focus) btns[i].focus();
    const [line, items, typed] = kinds[i];
    const list = items().map((x) => ({ ...x, m: match(typed, x.title) }));
    show.setAttribute('aria-labelledby', btns[i].id);
    show.innerHTML = `<div class="ln"><span class="c2">❯</span> ${esc(line)}<span class="cb"></span></div><div class="pop">${rows(list, 0)}</div>`;
    const lead = 2 + line.length - typed.length;
    $('.pop', show).style.marginLeft = `calc(${lead}ch - 36px)`;
    if (!reduced) $('.pop', show).animate([{ transform: 'translateY(-4px)', opacity: 0 }, { transform: 'none', opacity: 1 }], { duration: 180, easing: EASE });
  };
  btns.forEach((b, i) => {
    b.addEventListener('click', () => pick(i));
    b.addEventListener('keydown', (e) => {
      const d = { ArrowDown: 1, ArrowUp: -1 }[e.key];
      if (d) { e.preventDefault(); pick((i + d + btns.length) % btns.length, true); }
    });
  });
  pick(0);
}

/* ===[ Hover previews ]======================================== */

function initHover() {
  const card = $('.hcard'), toks = $$('.tok');
  const when = new Date(1766883600 * 1000).toLocaleString('en-CA', { dateStyle: 'medium', timeStyle: 'short' });
  const days = Math.round((Date.now() / 1000 - 1766883600) / 86400);
  const ago = days < 1 ? 'today' : days < 45 ? `${days} days ago` : days < 540 ? `${Math.round(days / 30)} months ago` : `${Math.round(days / 365)} years ago`;
  const body = {
    file: `<div class="fh"><span>Theme.swift:97</span><small>6 KB</small></div><div class="cl"><span class="d">96</span></div><div class="cl t"><span class="d">97</span>  <span class="c5">static let</span> vercel = Theme(</div><div class="cl"><span class="d">98</span>      id: <span class="c2">"vercel"</span>, name: <span class="c2">"Vercel"</span>,</div>`,
    color: '<div class="sw"><i></i><span><b>#3ecf8e</b><small class="mono">rgb(62, 207, 142)</small></span></div>',
    time: `<div class="sw">${icon('clock')}<span><b>${when}</b><small>${ago}</small></span></div>`,
  };
  const show = (t) => {
    toks.forEach((x) => x.classList.toggle('on', x === t));
    card.innerHTML = body[t.dataset.hov];
    card.hidden = false;
    if (!reduced) card.animate([{ opacity: 0 }, { opacity: 1 }], { duration: 120 });
  };
  toks.forEach((t) => ['pointerenter', 'focus', 'click'].forEach((n) => t.addEventListener(n, () => show(t))));
  show(toks[0]);
}

/* ===[ Motion samples ]======================================== */

function initMotion() {
  const win = $('.mw'), tabs = $('.mw-tabs', win), body = $('.mw-body', win), bar = $('.mw-bar', win), line = $('.ml', win), read = $('.readout', win);
  const P = '<span class="c4">bterm</span> <span class="c2">❯</span> ';
  const base = tabs.innerHTML;
  let run = 0;
  const go = (el, frames, duration = 400, o = {}) => el.animate(frames, { duration: reduced ? 1 : duration, easing: EASE, fill: 'both', ...o });
  const ln = (html) => Object.assign(document.createElement('div'), { className: 'ln', innerHTML: html });
  const under = (el, animate) => {
    const to = `translateX(${el.offsetLeft + 12}px) scaleX(${Math.max(1, el.offsetWidth - 24)})`;
    const l = $('.ml', win);
    const from = l.style.transform || to;
    l.style.transform = to;
    if (animate) go(l, [{ transform: from }, { transform: to }], 350, { fill: 'none' });
  };
  const reset = () => {
    win.getAnimations({ subtree: true }).forEach((a) => a.cancel());
    tabs.innerHTML = base;
    body.innerHTML = `<div class="mp"><div class="ln">${P}</div></div>`;
    $('b', bar).textContent = 'zsh';
    $('.dot', bar).className = 'dot';
    $('.r', bar).textContent = '72 × 18';
    read.classList.remove('on');
    under($('.mt.on', win));
    return $('.mp', body);
  };

  const plays = {
    async lines(ok) {
      const p = reset();
      p.innerHTML = `<div class="ln">${P}swift test</div>`;
      for (const t of ['Building for debugging...', 'Build complete! (4.12s)', 'ThemeTests.testImport <i class="c2">passed</i>', 'ThemeTests.testBlend <i class="c2">passed</i>', 'PromptLineTests.testQuotes <i class="c2">passed</i>', 'PromptLineTests.testPipes <i class="c2">passed</i>', 'SessionTests.testRestore <i class="c2">passed</i>', 'Executed 5 tests, with 0 failures', P]) {
        await sleep(reduced ? 0 : 300);
        if (!ok()) return;
        const el = ln(t);
        p.append(el);
        go(el, [{ transform: 'translateY(22px)', opacity: 0 }, { transform: 'none', opacity: 1 }], 260);
      }
    },
    async cursor(ok) {
      const p = reset(), text = 'git commit -m "Glide"';
      p.innerHTML = `<div class="ln">${P}<span class="t">${esc(text)}</span></div><span class="cc"></span>`;
      const t = $('.t', p), cc = $('.cc', p), cw = t.getBoundingClientRect().width / text.length;
      const x0 = t.offsetLeft - 16;
      let x = x0 + text.length * cw;
      cc.style.transform = `translateX(${x}px)`;
      for (const at of [14, 11, 4, 0, text.length]) {
        await sleep(reduced ? 0 : 520);
        if (!ok()) return;
        const nx = x0 + at * cw;
        go(cc, [{ transform: `translateX(${x}px)` }, { transform: `translateX(${nx}px)` }], 180);
        x = nx;
      }
      await sleep(300);
      if (ok() && !reduced) cc.animate([{ opacity: 1 }, { opacity: 0 }, { opacity: 1 }], { duration: 1000, iterations: 3 });
    },
    async tabs(ok) {
      reset();
      const add = Object.assign(document.createElement('span'), { className: 'mt', innerHTML: '<i class="dot"></i>notes' });
      await sleep(400); if (!ok()) return;
      $('.ml', win).before(add);
      const w = add.offsetWidth;
      const sel = (el) => { $$('.mt', win).forEach((m) => m.classList.toggle('on', m === el)); under(el, true); };
      sel(add);
      go(add, [{ width: 0, padding: 0, opacity: 0 }, { width: `${w}px`, padding: '0 16px', opacity: 1 }], 320, { fill: 'none' });
      for (const i of [1, 0, 2]) { await sleep(800); if (!ok()) return; sel($$('.mt', win)[i]); }
      await sleep(800); if (!ok()) return;
      sel($$('.mt', win)[1]);
      const a = go(add, [{ width: `${w}px`, padding: '0 16px', opacity: 1 }, { width: 0, padding: 0, opacity: 0 }], 280);
      a.onfinish = () => { if (ok()) add.remove(); };
    },
    async panes(ok) {
      const p = reset();
      await sleep(400); if (!ok()) return;
      const n = Object.assign(document.createElement('div'), { className: 'mp', innerHTML: `<div class="ln">${P}</div>` });
      body.append(n);
      go(n, [{ transform: 'translateY(16px)', opacity: 0 }, { transform: 'none', opacity: 1 }], 380);
      go(p.firstElementChild, [{ opacity: 1 }, { opacity: 0.45 }], 300);
      $('.r', bar).textContent = '35 × 18';
      await sleep(1300); if (!ok()) return;
      go(p.firstElementChild, [{ opacity: 0.45 }, { opacity: 1 }], 300);
      go(n.firstElementChild, [{ opacity: 1 }, { opacity: 0.45 }], 300);
    },
    async status(ok) {
      const p = reset();
      await sleep(400); if (!ok()) return;
      p.firstElementChild.innerHTML = `${P}swift build`;
      $('b', bar).textContent = 'swift';
      const d = $('.dot', bar);
      d.className = 'dot on';
      go(d, [{ boxShadow: '0 0 0 0 var(--ok)' }, { boxShadow: '0 0 0 9px transparent' }], 700, { fill: 'none' });
      await sleep(1100); if (!ok()) return;
      const b = $$('.mt .dot', win)[1];
      b.className = 'dot blue';
      go(b, [{ transform: 'scale(0)' }, { transform: 'none' }], 250);
      await sleep(1300); if (!ok()) return;
      p.append(ln('Build complete! (2.31s)'), ln(P));
      $('b', bar).textContent = 'zsh';
      d.className = 'dot';
    },
    async resize(ok) {
      reset();
      await sleep(400); if (!ok()) return;
      read.classList.add('on');
      const t0 = performance.now(), D = reduced ? 1 : 1700;
      await new Promise((done) => {
        const f = (t) => {
          if (!ok()) return done();
          const k = Math.min(1, (t - t0) / D), s = Math.sin(k * Math.PI);
          win.style.clipPath = `inset(0 ${s * 24}% ${s * 16}% 0 round 12px)`;
          const size = `${Math.round(72 - 18 * s)} × ${Math.round(18 - 4 * s)}`;
          read.textContent = size;
          $('.r', bar).textContent = size;
          k < 1 ? requestAnimationFrame(f) : done();
        };
        requestAnimationFrame(f);
      });
      win.style.clipPath = '';
      await sleep(600);
      if (ok()) read.classList.remove('on');
    },
  };
  const btns = $$('[data-play]');
  const play = (b) => {
    const me = ++run;
    win.style.clipPath = '';
    btns.forEach((x) => x.setAttribute('aria-pressed', String(x === b)));
    plays[b.dataset.play](() => me === run);
  };
  btns.forEach((b) => b.addEventListener('click', () => play(b)));
  reset();
  new IntersectionObserver(([e], io) => { if (e.isIntersecting) { io.disconnect(); if (!run) play(btns[0]); } }, { threshold: 0.4 }).observe(win);
}

/* ===[ Command palette ]======================================= */

function initPalette() {
  const dlg = $('.palette'), input = $('input', dlg), list = $('.p-list', dlg);
  const jump = (id) => () => $(id).scrollIntoView();
  const visit = (u) => () => { location.href = u; };
  const all = [
    ['Download bterm', 'Install', 'down', visit('download/')],
    ['Copy Homebrew Command', 'Install', 'copy', () => copy(BREW)],
    ...Object.entries(THEMES).map(([id, n]) => [`Theme: ${n}`, 'Appearance', 'theme', () => setTheme(id), id]),
    ...$$('.tab').map((t) => [`Go to ${t.textContent.trim()}`, 'Navigate', 'arrow', jump(t.hash)]),
    ['Try the Demo Terminal', 'Navigate', 'play', () => { scrollTo(0, 0); $('.tin').focus({ preventScroll: true }); }],
    ['View Source on GitHub', 'Project', 'branch', visit(REPO)],
    ['Release Notes', 'Project', 'tag', visit(`${REPO}/releases`)],
    ['Report a Bug', 'Project', 'bug', visit(`${REPO}/issues`)],
  ];
  let shown = [], sel = 0, before;
  const draw = (scroll) => {
    list.innerHTML = shown.map(([t, g, ic], i) => `<div class="p-row" role="option" id="p${i}" data-i="${i}" aria-selected="${i === sel}">${icon(ic)}${esc(t)}<span>${g}</span></div>`).join('') || '<div class="p-none">No matching commands</div>';
    input.setAttribute('aria-activedescendant', shown.length ? `p${sel}` : '');
    if (scroll) $(`#p${sel}`, list)?.scrollIntoView({ block: 'nearest' });
    // Themes preview as you arrow through them, like in the app
    setTheme(shown[sel]?.[4] || before, { keep: false });
  };
  const filter = () => {
    shown = all.map((c) => [c, match(input.value.trim(), c[0])]).filter(([, m]) => m).sort((a, b) => b[1].rank - a[1].rank).map(([c]) => c);
    sel = 0;
    draw();
  };
  const open = () => { if (dlg.open) return dlg.close(); before = themeNow(); input.value = ''; dlg.showModal(); filter(); list.scrollTop = 0; input.focus(); };
  const pick = (i) => { const c = shown[i]; if (!c) return; if (c[4]) before = c[4]; dlg.close(); c[3](); };

  $$('[data-palette]').forEach((b) => b.addEventListener('click', open));
  addEventListener('keydown', (e) => { if ((e.metaKey || e.ctrlKey) && !e.shiftKey && !e.altKey && e.key === 'p') { e.preventDefault(); open(); } });
  input.addEventListener('input', filter);
  input.addEventListener('keydown', (e) => {
    const d = { ArrowDown: 1, ArrowUp: -1 }[e.key];
    if (d && shown.length) { e.preventDefault(); sel = (sel + d + shown.length) % shown.length; draw(true); }
    else if (e.key === 'Enter') { e.preventDefault(); pick(sel); }
  });
  list.addEventListener('click', (e) => { const r = e.target.closest('.p-row'); if (r) pick(+r.dataset.i); });
  dlg.addEventListener('click', (e) => { if (e.target === dlg) dlg.close(); });
  // Closing without choosing puts the theme back
  dlg.addEventListener('close', () => setTheme(before, { keep: false }));
}

/* ===[ The rest ]============================================== */

// The markup carries the version at the time of writing; GitHub knows the latest.
async function checkVersion() {
  try {
    const r = await fetch('https://api.github.com/repos/beckettclarke/bterm/releases/latest', { headers: { Accept: 'application/vnd.github+json' } });
    const { tag_name: tag } = r.ok ? await r.json() : {};
    if (tag) $$('[data-version]').forEach((el) => { el.textContent = tag; });
  } catch { /* offline or rate limited */ }
}

$$('[data-copy]').forEach((b) => b.addEventListener('click', () => {
  copy(b.dataset.copy);
  b.classList.add('copied');
  clearTimeout(b._t);
  b._t = setTimeout(() => b.classList.remove('copied'), 1800);
}));
$$('[data-year]').forEach((el) => { el.textContent = new Date().getFullYear(); });
initThemes();
initChrome();
initTerminal();
initHero();
initKinds();
initHover();
initMotion();
initPalette();
checkVersion();
