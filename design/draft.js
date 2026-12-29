const motion = matchMedia('(prefers-reduced-motion: no-preference)');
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
  const target = (index + panels.length) % panels.length;
  if (current === target) return;
  current = target;
  panels.forEach((panel, i) => {
    const offset = (i - current + panels.length) % panels.length;
    if (motion.matches) panel.dataset.from = panel.dataset.place;
    else delete panel.dataset.from;
    panel.dataset.place = ['center', 'right', 'left'][offset];
    panel.setAttribute('aria-pressed', String(i === current));
    captions[i].inert = i !== current;
  });
}
panels.forEach((panel, i) => {
  panel.addEventListener('animationend', event => {
    if (event.animationName === 'bring-forward') delete panel.dataset.from;
  });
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
  const buttons = [...document.querySelectorAll(selector + ' button')];
  for (const button of buttons) {
    button.disabled = false;
    button.addEventListener('click', () => {
      if (button.getAttribute('aria-pressed') === 'true') return;
      for (const item of buttons) item.setAttribute('aria-pressed', String(item === button));
      change(button, buttons.indexOf(button));
    });
  }
}

// Fade the old text before replacing it. A quicker second choice supersedes the first.
function replaceContent(element, update) {
  const opacity = getComputedStyle(element).opacity;
  for (const animation of element.getAnimations()) {
    if (animation.id === 'content') animation.cancel();
  }
  if (!motion.matches) {
    update();
    return;
  }
  const fade = element.animate({ opacity: [opacity, 0] }, { id: 'content', duration: 70 });
  fade.onfinish = () => {
    update();
    if (motion.matches) element.animate({ opacity: [0, 1] }, { id: 'content', duration: 130 });
  };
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
  const prompt = document.querySelector('#command');
  replaceContent(prompt, () => {
    const delta = prompt.textContent.length - command.length;
    prompt.textContent = command;
    if (motion.matches && delta) {
      document.querySelector('.cursor').animate(
        { transform: [`translateX(${delta}ch)`, 'translateX(0)'] },
        { duration: 125, easing: 'ease-out' }
      );
    }
  });
  replaceContent(list, () => {
    list.style.setProperty('--tint', tint);
    list.style.setProperty('--offset', 19.5 + command.length * 1.65 + 'cqw');
    rows.forEach(([label, detail], i) => {
      const row = list.children[i];
      row.querySelector('use').setAttribute('href', '#' + icon);
      row.querySelector('span').textContent = label;
      row.querySelector('small').textContent = detail;
    });
  });
  document.querySelector('#result').textContent = 'Suggestions for ' + command + ' include ' + rows.map(row => row[0]).join(', ');
});

// Keep the last screenshot visible while its replacement loads. Each image
// owns its crop so switching to Settings never resizes the outgoing window.
async function showPreview(container, button, src, alt) {
  const next = new Image();
  next.classList.toggle('settings', button.value === 'settings');
  next.alt = alt;
  next.src = '../site/assets/shots/' + src + '.png';
  try {
    await next.decode();
  } catch {
    return;
  }
  const previous = container.firstElementChild;
  if (button.getAttribute('aria-pressed') !== 'true' || previous.src === next.src) return;
  if (!motion.matches) {
    previous.replaceWith(next);
    return;
  }
  previous.setAttribute('aria-hidden', 'true');
  container.prepend(next);
  const timing = { duration: 200, easing: 'ease-out' };
  if (next.className !== previous.className) next.animate({ opacity: [0, 1] }, timing);
  const fade = previous.animate({ opacity: [1, 0] }, timing);
  fade.onfinish = fade.oncancel = () => previous.remove();
}

const shortcut = document.querySelector('.key-preview');
choices('.keys', button => {
  showPreview(shortcut, button, button.value + '-supabase', button.querySelector('span').textContent + ' in bterm');
});
const preview = document.querySelector('.theme-preview');
const themeName = document.querySelector('.themes strong');
choices('.swatches', (button, index) => {
  button.parentElement.style.setProperty('--swatch-index', index);
  replaceContent(themeName, () => { themeName.textContent = button.title; });
  showPreview(preview, button, 'stage-' + button.value, 'bterm in the ' + button.title + ' theme');
});

const copy = document.querySelector('.brew button');
const code = document.querySelector('.brew code');
copy.hidden = false;
let reset;
function copyLabel(text) {
  replaceContent(copy, () => { copy.textContent = text; });
}
copy.addEventListener('click', async () => {
  try {
    await navigator.clipboard.writeText(code.textContent);
    copyLabel('Copied');
  } catch {
    window.getSelection().selectAllChildren(code);
    copyLabel('Press ⌘C');
  }
  clearTimeout(reset);
  reset = setTimeout(() => copyLabel('Copy'), 2400);
});
