// Answers a plain "Are you 18?" question on a page. Runs only after the user has confirmed their age in AliSpi.
// Returns the text of the button it pressed, or null. It never touches a real age check (documents, face, card),
// a date-of-birth form, a sign-in, a CAPTCHA or a cookie notice: those are left to the user.
(() => {
  const clean = s => (s || '').replace(/\s+/g, ' ').trim();
  const aboutAge = /\b(18|21)\b|\b(18|21)\s*\+|over eighteen|adults? only|of legal age|age.?restricted|совершеннолет|возраст|взрослы/i;
  // No word boundaries here: neighbouring elements often stick together, and refusing too often is the safe mistake
  const realCheck = /verify (your )?identity|photo id|id card|government id|yoti|veriff|ageid|agego|facial|passport|driver.?s licen[cs]e|identity|credit card|face scan|selfie|captcha|robot|паспорт|удостоверени|документ|селфи|банковск|капч|госуслуг|egov/i;
  const account = /password|sign in|log ?in|sign up|register|e-?mail|парол|логин|регистрац|почт/i;
  const yes = /^(yes\b.*|enter\b.*|i('| a)m (over |at least )?(18|21)\b.*|i am of legal age.*|(over|at least) (18|21).*|(18|21)\s*\+.*|i('| a)m an adult.*|i agree.*(18|21).*|да\b.*|да[,. ].*|да|мне (уже )?(есть |больше |исполнилось )?(18|21).*|я (старше|совершеннолет).*|старше (18|21).*|войти|вход|подтверждаю.*)$/i;
  const no = /\b(no|not|under|exit|leave|cancel|decline|younger|below|settings)\b|(^|\s)(нет|не|выйти|покинуть|уйти|отмена|младше|меньше|настройки)(\s|$|,)/i;

  const seen = el => {
    const r = el.getBoundingClientRect();
    const st = getComputedStyle(el);
    return r.width > 20 && r.height > 12 && st.visibility !== 'hidden' && st.display !== 'none' && +st.opacity > 0.1;
  };
  const sameSite = a => {
    if (!a.href || /^(javascript:|#)/i.test(a.getAttribute('href') || '')) return true;
    const site = h => h.split('.').slice(-2).join('.');
    try { return /^https?:$/.test(new URL(a.href).protocol) && site(new URL(a.href).hostname) === site(location.hostname); }
    catch (e) { return false; }
  };

  for (const el of document.querySelectorAll('button, a, [role=button], input[type=button], input[type=submit]')) {
    const label = clean(el.innerText || el.value || el.getAttribute('aria-label'));
    if (!label || label.length > 60 || !yes.test(label) || no.test(label) || !seen(el)) continue;
    if (el.tagName === 'A' && !sameSite(el)) continue;
    // The question itself: the smallest block around the button that talks about age
    let box = el.parentElement;
    while (box && box !== document.body && !aboutAge.test(clean(box.innerText).replace(label, ''))) box = box.parentElement;
    if (!box) continue;
    const text = clean(box.innerText);
    if (!aboutAge.test(text.replace(label, '')) || text.length > 2500) continue;
    if (realCheck.test(text) || account.test(text)) continue;
    if (box.querySelector('input:not([type=button]):not([type=submit]):not([type=hidden]):not([type=checkbox]), select, iframe')) continue;
    el.click();
    return label;
  }
  return null;
})()
