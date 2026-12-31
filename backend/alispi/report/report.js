(() => {
  const app = window.webkit?.messageHandlers?.alispi;
  const $ = (s, root = document) => [...root.querySelectorAll(s)];
  const finds = $('.find').map(el => ({ el, text: el.textContent.toLowerCase() }));
  const input = document.querySelector('.search input');
  const filters = $('nav button');

  const show = () => {
    const words = input.value.toLowerCase().split(/\s+/).filter(Boolean);
    const kind = filters.find(b => b.getAttribute('aria-pressed') === 'true')?.dataset.kind;
    let any = false;
    for (const { el, text } of finds) {
      const fits = (!kind || el.closest('.kind').dataset.kind === kind) && words.every(w => text.includes(w));
      el.hidden = !fits;
      any ||= fits;
    }
    for (const section of $('.kind')) section.hidden = !section.querySelector('.find:not([hidden])');
    for (const table of $('.wide')) table.hidden = words.length > 0;
    const points = document.querySelector('.points');
    if (points) points.hidden = Boolean(kind || words.length);
    document.querySelector('.empty').hidden = any;
  };
  input.addEventListener('input', show);
  for (const button of filters) button.addEventListener('click', () => {
    const on = button.getAttribute('aria-pressed') !== 'true';
    filters.forEach(b => b.setAttribute('aria-pressed', String(b === button && on)));
    show();
  });

  const pdf = document.querySelector('.pdf');
  pdf.addEventListener('click', () => print());
  pdf.hidden = Boolean(app);  // AliSpi has this button above the page

  for (const button of $('.copy')) button.addEventListener('click', async () => {
    const text = (button.parentElement.querySelector('pre, p')).textContent;
    const label = button.textContent;
    try { await navigator.clipboard.writeText(text); }
    catch (e) {  // pages opened from a folder may not use the clipboard directly
      const area = Object.assign(document.createElement('textarea'), { value: text });
      document.body.append(area); area.select(); document.execCommand('copy'); area.remove();
    }
    button.textContent = document.documentElement.lang === 'ru' ? 'Скопировано' : 'Copied';
    setTimeout(() => { button.textContent = label; }, 1600);
  });

  // Inside AliSpi the page opens at the passage the find was taken for
  if (app) for (const link of $('a[data-passage]')) link.addEventListener('click', () => app.postMessage({ url: link.href, passage: link.dataset.passage }));

  // A link from the main points may lead to a find that the filter has hidden
  for (const ref of $('.ref, table a')) ref.addEventListener('click', () => {
    filters.forEach(b => b.setAttribute('aria-pressed', 'false')); input.value = ''; show();
  });
})();
