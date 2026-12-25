const root = document.documentElement;
root.classList.add('js');
const story = document.querySelector('.story');
if (story) {
  const $ = (q, el = story) => el.querySelector(q), $$ = (q, el = story) => [...el.querySelectorAll(q)];
  const still = matchMedia('(prefers-reduced-motion: reduce)');
  const clamp = (x, a = 0, b = 1) => Math.max(a, Math.min(b, x));
  const part = (q, a, b) => clamp((q - a) / (b - a));
  const ease = x => x < .5 ? 4 * x ** 3 : 1 - (-2 * x + 2) ** 3 / 2;
  const scenes = $$('.scene'), apps = $$('.app'), jumps = $$('.jump button'), live = $('.live');

  // Each spoken word lights up on its own.
  $$('.say').forEach(p => {
    const words = p.textContent.trim().split(/\s+/);
    p.replaceChildren(...words.flatMap(w => { const s = document.createElement('span'); s.textContent = w; return [s, ' ']; }));
  });
  const speak = (p, x) => { const w = $$('span', p); w.forEach((s, i) => s.classList.toggle('on', x * w.length > i)); return x > 0 && x < 1; };

  const board = $('.keys');
  ['qwertyuiop', 'asdfghjkl', 'zxcvbnm', ' '].forEach(row => {
    const line = document.createElement('div');
    [...row].forEach(c => { const b = document.createElement('b'); b.dataset.k = c; b.textContent = c === ' ' ? 'space' : c; if (c === ' ') b.className = 'space'; line.append(b); });
    board.append(line);
  });
  const text = 'I’m ten minutes late', field = $('.field'), typed = $('.field span'), sent = $('.me');
  const touch = (el, on) => el.classList.toggle('on', on);

  const play = [
    q => {
      const talking = speak($('.say', scenes[0]), part(q, .02, .26));
      const n = Math.round(part(q, .34, .68) * text.length), gone = q > .76;
      typed.textContent = gone ? '' : text.slice(0, n);
      field.classList.toggle('full', n > 0 && !gone);
      const key = n && n < text.length ? text[n - 1].toLowerCase().replace('’', '') : '';
      $$('b', board).forEach(b => b.classList.toggle('hit', b.dataset.k === key));
      touch($('.tap', apps[0]), q > .71 && q < .79);
      sent.classList.toggle('wait', !gone);
      return talking;
    },
    q => {
      const talking = speak($('.say', scenes[1]), part(q, .02, .26));
      const list = $('.trips'), goal = list.children[2].offsetTop - list.children[0].offsetTop;
      const y = goal * (.5 * ease(part(q, .32, .46)) + .5 * ease(part(q, .5, .64)));
      list.style.transform = `translateY(${-y}px)`;
      touch($('.tap', apps[1]), q > .7 && q < .78);
      $('i', list.children[2]).classList.toggle('saved', q > .75);
      return talking;
    },
    q => {
      const [a, b] = $$('.say', scenes[2]);
      const talking = [speak(a, part(q, .02, .22)), speak(b, part(q, .56, .66))].some(Boolean);
      const keys = ['4', '7', '×', '2', '9', '=', '+', '1', '0', '='], at = [.27, .305, .34, .375, .41, .45, .7, .735, .77, .81];
      const shown = ['0', '4', '47', '47', '2', '29', '1,363', '1,363', '1', '10', '1,373'], over = ['', '', '', '47 ×', '47 ×', '47 ×', '47 × 29', '1,363 +', '1,363 +', '1,363 +', '1,363 + 10'];
      const n = at.filter(t => q >= t).length;
      $('.sum').textContent = shown[n]; $('.was').textContent = over[n];
      const now = n && q - at[n - 1] < .028 ? keys[n - 1] : '';
      $$('.pad b').forEach(k => k.classList.toggle('hit', k.textContent === now));
      return talking;
    }
  ];

  let shown = -1, eased = null, frame = 0;
  const draw = x => {
    const i = Math.min(play.length - 1, Math.floor(x)), q = still.matches ? 1 : x - i;
    if (i !== shown) {
      shown = i;
      scenes.forEach((s, k) => s.classList.toggle('on', k === i));
      apps.forEach((s, k) => s.classList.toggle('on', k === i));
      jumps.forEach((s, k) => s.setAttribute('aria-pressed', String(k === i)));
    }
    live.classList.toggle('talking', play[i](q));
  };
  const goal = () => clamp(-story.getBoundingClientRect().top / (story.offsetHeight - innerHeight)) * play.length;
  const tick = () => {
    const g = goal();
    eased = eased === null || still.matches || Math.abs(g - eased) > 1 ? g : eased + (g - eased) * .2;
    if (Math.abs(g - eased) < .001) eased = g;
    draw(eased);
    frame = eased === g ? 0 : requestAnimationFrame(tick);
  };
  const wake = () => { frame ||= requestAnimationFrame(tick); };
  addEventListener('scroll', wake, { passive: true });
  addEventListener('resize', wake);
  jumps.forEach((b, i) => b.addEventListener('click', () => {
    const top = story.getBoundingClientRect().top + scrollY, run = story.offsetHeight - innerHeight;
    scrollTo({ top: top + run * (i + .92) / play.length, behavior: still.matches ? 'auto' : 'smooth' });
  }));
  tick();
}
