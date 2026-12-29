const menu = document.querySelector('.toggle');
menu.hidden = false;
function setMenu(open) {
  menu.setAttribute('aria-expanded', String(open));
}
document.querySelector('header').addEventListener('focusout', event => {
  if (event.relatedTarget && !event.currentTarget.contains(event.relatedTarget)) setMenu(false);
});
menu.addEventListener('click', () => setMenu(menu.getAttribute('aria-expanded') !== 'true'));
document.addEventListener('click', event => {
  if (!menu.contains(event.target)) setMenu(false);
});
document.addEventListener('keydown', event => {
  if (event.key === 'Escape' && menu.getAttribute('aria-expanded') === 'true') {
    setMenu(false);
    menu.focus();
  }
});

const gallery = document.querySelector('.gallery');
const panels = [...gallery.querySelectorAll('.panel')];
const captions = gallery.querySelectorAll('.captions > div > div');
const previous = gallery.querySelector('.previous');
const next = gallery.querySelector('.next');
let current = 1;

function showPanel(index) {
  current = (index + panels.length) % panels.length;
  panels.forEach((panel, i) => {
    const offset = (i - current + panels.length) % panels.length;
    panel.dataset.place = ['center', 'right', 'left'][offset];
    panel.setAttribute('aria-pressed', String(i === current));
    captions[i].hidden = i !== current;
  });
}
panels.forEach((panel, i) => {
  panel.disabled = false;
  panel.addEventListener('click', () => showPanel(i));
});
previous.hidden = next.hidden = false;
previous.addEventListener('click', () => showPanel(current - 1));
next.addEventListener('click', () => showPanel(current + 1));
gallery.addEventListener('keydown', event => {
  if (!event.target.matches('.panel, .previous, .next')) return;
  if (event.key !== 'ArrowLeft' && event.key !== 'ArrowRight') return;
  event.preventDefault();
  showPanel(current + (event.key === 'ArrowLeft' ? -1 : 1));
  if (panels.includes(event.target)) panels[current].focus({ preventScroll: true });
});

function choices(selector, change) {
  const buttons = document.querySelectorAll(selector + ' button');
  for (const button of buttons) {
    button.disabled = false;
    button.addEventListener('click', () => {
      for (const item of buttons) item.setAttribute('aria-pressed', String(item === button));
      change(button);
    });
  }
}

// Only sample data is shown. These commands never run.
const examples = {
  'git switch': ['branch', '', ['hover-previews', '2 hours ago'], ['theme-import', 'yesterday'], ['fix/tab-order', '3 days ago'], ['main', 'current']],
  'npm run': ['play', '#62d79b', ['dev', 'vite'], ['build', 'tsc && vite build'], ['test', 'vitest'], ['lint', 'eslint .']],
  'cd': ['folder', '#69b8ff', ['Sources/', ''], ['Resources/', ''], ['scripts/', ''], ['site/', '']],
  'ssh': ['globe', '#7fdce9', ['homelab', 'admin@home.local'], ['staging', 'deploy@staging'], ['pi', 'pi@raspberrypi.local'], ['github.com', 'known_hosts']]
};
const list = document.querySelector('.suggestions');
choices('.examples', button => {
  const command = button.textContent;
  const [icon, tint, ...rows] = examples[command];
  document.querySelector('#command').textContent = command;
  list.style.setProperty('--tint', tint);
  list.style.setProperty('--offset', 19.5 + command.length * 1.65 + 'cqw');
  rows.forEach(([label, detail], i) => {
    const row = list.children[i];
    row.querySelector('use').setAttribute('href', '#' + icon);
    row.querySelector('span').textContent = label;
    row.querySelector('small').textContent = detail;
  });
  document.querySelector('#result').textContent = 'Suggestions for ' + command + ' include ' + rows.map(row => row[0]).join(', ');
});

const shortcut = document.querySelector('.key-preview img');
choices('.keys', button => {
  shortcut.parentElement.classList.toggle('settings', button.value === 'settings');
  shortcut.src = '../site/assets/shots/' + button.value + '-supabase.png';
  shortcut.alt = button.querySelector('span').textContent + ' in bterm';
});
const preview = document.querySelector('.themes img');
choices('.swatches', button => {
  preview.src = '../site/assets/shots/stage-' + button.value + '.png';
  preview.alt = 'bterm in the ' + button.title + ' theme';
  document.querySelector('.themes strong').textContent = button.title;
});

const copy = document.querySelector('.brew button');
const code = document.querySelector('.brew code');
copy.hidden = false;
let reset;
copy.addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(code.textContent);
    copy.textContent = 'Copied';
  } catch {
    window.getSelection().selectAllChildren(code);
    copy.textContent = 'Press ⌘C';
  }
  clearTimeout(reset);
  reset = setTimeout(() => { copy.textContent = 'Copy'; }, 2400);
});
