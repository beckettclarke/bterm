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
  toast('Copied');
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

/* ===[ Suggestions, shared by the hero and the demo ]========= */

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

function rows(items, sel, key = '⇥') {
  return items.map((x, i) => {
    const hit = new Set(x.m?.idx || []);
    const name = [...x.title].map((c, j) => (hit.has(j) ? `<b>${esc(c)}</b>` : esc(c))).join('');
    const mark = x.badge ? `<span class="badge ${x.color}">${x.badge}</span>` : x.ic ? icon(x.ic, x.color) : '';
    return `<div class="row${i === sel ? ' sel' : ''}" data-i="${i}">${mark}<span class="nm">${name}${x.slash ? '<s>/</s>' : ''}</span>${
      x.detail ? `<span class="dt">${esc(x.detail)}</span>` : ''}${i === sel && key ? `<kbd${x.detail ? '' : ' class="r"'}>${key}</kbd>` : ''}</div>`;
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
      print('These work in the demo:');
      [['git switch', 'switch branches'], ['./build.sh', 'pretend to build bterm'], ['ls, cat, cd', 'look around'],
        ['theme', 'change the page theme (not a real command)'], ['brew install', 'copy the install command'], ['clear', 'start over']]
        .forEach(([x, y]) => print(`  <span class="c4">${x.padEnd(14)}</span><span class="d">${y}</span>`));
    } else if (a === 'theme') {
      if (THEMES[b]) { setTheme(b); print(`Theme set to ${THEMES[b]}.`); } else print(Object.keys(THEMES).join('  '));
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
      } else err('Not in the demo.');
    } else if (a === 'ls') {
      const dir = b ? b.replace(/\/?$/, '/') : '';
      const list = FILES[dir];
      if (list) print(list.map(([n]) => (n.endsWith('/') ? `<span class="c4">${n}</span>` : n)).join('  ')); else err(`ls: ${b}: No such file or directory`);
    } else if (a === 'cat') {
      if (b === 'README.md') { print('# bterm'); print('A small, fast, native terminal for macOS, with tabs, splits, a command palette and five themes.'); }
      else if (b === 'LICENSE') print('MIT License. Copyright (c) 2026 Beckett Clarke');
      else err(b ? `cat: ${b}: not in the demo` : 'usage: cat file');
    } else if (a === 'cd') { st.cwd = (b || '~').replace(/\/$/, '').split('/').pop() || '~'; }
    else if (a === 'pwd') print(`/Users/you/Developer/${esc(st.cwd)}`);
    else if (a === 'echo') print(esc(cmd.slice(5)));
    else if (a === 'date') print(new Date().toString());
    else if (a === 'whoami') print('you');
    else if (a === 'brew') { copy(BREW); print('Copied the install command.'); }
    else if (a === 'exit') print('Close the browser tab instead.');
    else if (['vim', 'ssh', 'kill', 'npm', 'open', 'htop', 'tmux'].includes(a)) err(`${a}: not in the demo`);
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

  print('<span class="d">Browser demo. Click to type, or try </span>help<span class="d">.</span>', false);
  draw();
  document.fonts?.ready.then(() => draw());
  new ResizeObserver(() => draw()).observe(term);
  new IntersectionObserver(([e], io) => { if (e.isIntersecting) { io.disconnect(); if (live()) play(); } }, { threshold: 0.5 }).observe(term);
}

/* ===[ Hero: a chip for each feature ]========================= */

function initHero() {
  const hero = $('.hero'), line = $('.b-line'), ghost = $('.b-ghost'), big = $('.big'), show = $('#hshow'), chips = $$('.feats button');
  const list = (items, key) => `<div class="pop${key === '' ? ' ui' : ''}">${rows(items, 0, key)}</div>`;
  const sugg = (cmd, items, typed, note, key) => ({ line: cmd, note, html: () => list(items().slice(0, 5).map((x) => ({ ...x, m: match(typed, x.title) })), key) });
  const plain = (cmd, items, note, o = {}) => ({ line: cmd, note, html: () => list(items, ''), ...o });
  const out = (cmd, html, note, o = {}) => ({ line: cmd, note, html: () => `<div class="card out">${html}</div>`, ...o });
  const SW = { vercel: '#0a0a0a;--sa:#ededed', github: '#0d1117;--sa:#f78166', supabase: '#171717;--sa:#3ecf8e', 'vercel-light': '#fff;--sa:#171717', 'github-light': '#fff;--sa:#fd8c73' };
  const P = '<span class="c4">bterm</span> <span class="c2">❯</span> ';
  const FEATS = {
    branches: sugg('git switch ', () => DATA.branch(), '', 'Branches and tags, newest first.'),
    changed: sugg('git add ', DATA.changed, '', 'Files you changed, with their status.'),
    folders: sugg('cd ', DATA.folders, '', 'The folders you use most come first.'),
    scripts: sugg('npm run ', DATA.scripts, '', 'Works for make, just, cargo and swift too.'),
    hosts: sugg('ssh ', DATA.hosts, '', 'Hosts from your SSH config.'),
    procs: sugg('kill ', DATA.procs, '', 'Pick a process by name and get its pid.'),
    flags: sugg('git commit --', DATA.flags, '--', 'Each flag says what it does.'),
    env: sugg('echo $', DATA.env, '$', 'Environment variables, with their values.'),
    history: { ...sugg('./bu', () => ['./build.sh', 'swift build', './build.sh --install', 'open build/bterm.app', './build.sh --universal'].map((t) => it(t, null, 'clock', 'd')), 'bu', 'Past commands fill in grey. → accepts, and ⇧⌘R searches them all.', '↩'), ghost: 'ild.sh' },
    palette: plain('⌘P', [it('New Tab', '⌘T'), it('Open Settings…', '⌘,'), it('Reopen Closed Tab', '⇧⌘T'), it('Split Right', '⌘D'), it('New Window', '⌘N')], 'Search commands, themes and fonts.'),
    splits: { line: '⌘D', note: '⇧⌘D splits down, and ⇧⌘↩ zooms one pane.', html: () => `<div class="card panes"><div>${P}npm run dev<br><span class="d">ready on :5173</span></div><div>${P}</div></div>` },
    previews: out('Theme.swift:97', '<div class="cl"><span class="d">96</span></div><div class="cl t"><span class="d">97</span>  <span class="c5">static let</span> vercel = Theme(</div><div class="cl"><span class="d">98</span>      id: <span class="c2">"vercel"</span>,</div><div class="cl"><span class="d">99</span>      bg: <span class="c5">0x0a0a0a</span>,</div>', 'Hold ⌘ over a path, colour or timestamp. ⌘-click opens the file.', { link: true }),
    notify: { line: './build.sh', note: 'For commands of 5 seconds or more in a pane you’re not looking at.', html: () => '<div class="note"><img src="assets/img/icon-512.png" alt="" width="56" height="56"><span><b>bterm</b><span>build.sh finished · 42s</span></span><time>now</time></div>' },
    status: plain('swift build', [it('swift build', 'what’s running', 'play', 'c2'), it('~/Developer/bterm', 'click to go up', 'folder', 'c4'), it('main*', 'click to switch', 'branch', 'c5'), it('12s', 'time so far', 'clock', 'd')], 'All of this sits along the bottom of the window.'),
    restore: plain('open -a bterm', ['Windows', 'Tabs', 'Splits', 'Folders', 'Scrollback'].map((t) => it(t, 'restored', 'check', 'c2')), 'Even after a force quit.'),
    themes: { line: '⌘P theme', note: 'Pick one to try it on this page. You can import iTerm2 schemes too.', html: () => `<div class="pop ui">${Object.entries(THEMES).map(([id, n]) => `<button type="button" class="row" data-set-theme="${id}" aria-pressed="${id === themeNow()}"><span class="swatch" style="--sw:${SW[id]}"></span><span class="nm">${n}</span></button>`).join('')}</div>` },
    paste: { line: '⌘V', note: 'It asks when each line would run as a command.', html: () => '<div class="card ask"><b>Paste 4 lines?</b><span>This shell would run each line as a command.</span><div aria-hidden="true"><span>Cancel</span><span>Paste</span></div></div>' },
    size: out('du -s --si bterm.app', '7.5M    bterm.app', 'It’s a native AppKit app with no Electron. The download is 6.3 MB.'),
    notarized: out('spctl -a -vv bterm.app', 'bterm.app: <span class="c2">accepted</span>\nsource=Notarized Developer ID', 'Apple checks each release for malware before you get it.'),
  };
  const ids = chips.map((b) => b.dataset.feat);
  let run = 0, at = 0;

  async function pick(i, { focus = false, slow = false } = {}) {
    const me = ++run, f = FEATS[ids[i]];
    at = i;
    chips.forEach((b, j) => { b.setAttribute('aria-selected', String(i === j)); b.tabIndex = i === j ? 0 : -1; });
    // Keep the chip in view on phones, where the row scrolls, without moving the page
    const row = chips[i].parentElement;
    if (row.scrollWidth > row.clientWidth) row.scrollTo({ left: chips[i].offsetLeft - row.offsetLeft - 40, behavior: reduced ? 'auto' : 'smooth' });
    if (focus) chips[i].focus({ preventScroll: true });
    show.setAttribute('aria-labelledby', chips[i].id);
    big.style.setProperty('--n', Math.max(11, f.line.length + (f.ghost || '').length + 1));
    line.classList.toggle('link', !!f.link);
    ghost.textContent = '';
    const fill = () => {
      ghost.textContent = f.ghost || '';
      show.innerHTML = `${f.html()}<p>${f.note}</p>`;
      if (!reduced) show.firstElementChild.animate([{ transform: 'translateY(-6px)', opacity: 0 }, { transform: 'none', opacity: 1 }], { duration: 200, easing: EASE });
    };
    if (reduced || !slow) { line.textContent = f.line; fill(); return; }
    show.firstElementChild?.animate([{ opacity: 1 }, { opacity: 0 }], { duration: 120, fill: 'forwards' });
    line.textContent = '';
    for (const c of f.line) { await sleep(38); if (me !== run) return; line.textContent += c; }
    await sleep(120);
    if (me === run) fill();
  }

  // Goes through every feature once, then rests on the first. Any click or key stops it,
  // and it waits while you're pointing at the hero or have scrolled past it.
  let auto = !reduced, hover = false, seen = true;
  const stop = () => { auto = false; };
  hero.addEventListener('pointerenter', (e) => { if (e.pointerType === 'mouse') hover = true; });
  hero.addEventListener('pointerleave', () => { hover = false; });
  hero.addEventListener('focusin', stop);
  hero.addEventListener('pointerdown', stop);
  new IntersectionObserver(([e]) => { seen = e.isIntersecting; }, { threshold: 0.3 }).observe(hero);
  (async () => {
    for (let i = 1; i <= ids.length; i++) {
      for (let t = 0; t < 3000; t += 100) { await sleep(100); if (!auto) return; if (hover || !seen || document.hidden) t = Math.min(t, 1500); }
      pick(i % ids.length, { slow: true });
    }
  })();

  chips.forEach((b, i) => {
    b.addEventListener('click', () => { stop(); pick(i, { slow: true }); });
    b.addEventListener('keydown', (e) => {
      const to = { ArrowRight: i + 1, ArrowDown: i + 1, ArrowLeft: i - 1, ArrowUp: i - 1, Home: 0, End: chips.length - 1 }[e.key];
      if (to === undefined) return;
      e.preventDefault();
      pick((to + chips.length) % chips.length, { focus: true });
    });
  });
  show.addEventListener('click', (e) => {
    const b = e.target.closest('[data-set-theme]');
    if (!b) return;
    setTheme(b.dataset.setTheme);
    $$('[data-set-theme]', show).forEach((x) => x.setAttribute('aria-pressed', String(x === b)));
  });
  pick(at);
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
    ['Try the Demo Terminal', 'Navigate', 'play', () => { $('#suggestions').scrollIntoView(); $('.tin').focus({ preventScroll: true }); }],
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
initHover();
initMotion();
initPalette();
checkVersion();
