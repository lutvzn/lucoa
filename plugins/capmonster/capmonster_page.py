"""Scripts run in the Camofox page (main frame) through the browser page backend's ``evaluate``.

Each is a JavaScript expression: Playwright's ``page.evaluate`` runs it and, for a promise, waits for
the value. Arguments are spliced in with ``json.dumps``, never string formatting of raw values.
"""

from __future__ import annotations

import json
from typing import Any

# What is on the page: reCAPTCHA (widgets, anchor iframes, v3 render scripts, ___grecaptcha_cfg
# clients), Turnstile (widgets, iframes), hCaptcha and Cloudflare's full-page challenge (both only
# reported), plus the page URL and the browser's user agent.
DETECT = r"""
(() => {
  const out = {url: location.href, userAgent: navigator.userAgent, recaptcha: [], turnstile: [],
               hcaptcha: false, cloudflareChallenge: false, iframes: 0};
  const add = (list, item) => {
    if (!item.siteKey) return;
    const same = list.find(x => x.siteKey === item.siteKey);
    if (!same) { list.push(item); return; }
    for (const [k, v] of Object.entries(item)) if (v && !same[k]) same[k] = v;
  };
  const param = (src, name) => { try { return new URL(src, location.href).searchParams.get(name) || ''; } catch (e) { return ''; } };
  for (const el of document.querySelectorAll('.g-recaptcha, [data-sitekey]')) {
    const key = el.getAttribute('data-sitekey') || '';
    const cls = el.getAttribute('class') || '';
    if (/cf-turnstile/.test(cls) || /h-captcha/.test(cls)) continue;
    if (!/g-recaptcha/.test(cls) && !el.hasAttribute('data-callback') && !el.querySelector('iframe[src*="recaptcha"]')) continue;
    add(out.recaptcha, {siteKey: key, version: 'v2', invisible: el.getAttribute('data-size') === 'invisible',
                        dataS: el.getAttribute('data-s') || '', action: el.getAttribute('data-action') || '',
                        callback: el.getAttribute('data-callback') || '', enterprise: false});
  }
  for (const f of document.querySelectorAll('iframe[src*="/recaptcha/"]')) {
    const src = f.getAttribute('src') || '';
    if (!/\/anchor\b/.test(src)) continue;
    add(out.recaptcha, {siteKey: param(src, 'k'), version: 'v2', invisible: param(src, 'size') === 'invisible',
                        enterprise: /\/recaptcha\/enterprise\//.test(src), apiDomain: (() => { try { return new URL(src, location.href).hostname; } catch (e) { return ''; } })(),
                        dataS: param(src, 's')});
  }
  // A v3 key is loaded as api.js?render=KEY; its badge is an invisible anchor iframe, already
  // listed above as v2, so the script's evidence wins.
  for (const s of document.querySelectorAll('script[src*="recaptcha"]')) {
    const src = s.getAttribute('src') || '';
    const render = param(src, 'render');
    if (render && render !== 'explicit' && render !== 'onload') {
      add(out.recaptcha, {siteKey: render, version: 'v3', enterprise: /enterprise\.js/.test(src),
                          apiDomain: (() => { try { return new URL(src, location.href).hostname; } catch (e) { return ''; } })()});
      const r = out.recaptcha.find(x => x.siteKey === render);
      r.version = 'v3'; r.invisible = false;
      if (/enterprise\.js/.test(src)) r.enterprise = true;
    }
  }
  try {
    const clients = (window.___grecaptcha_cfg || {}).clients || {};
    const seen = new Set();
    const walk = (o, depth) => {
      if (!o || typeof o !== 'object' || depth > 5 || seen.has(o) || (typeof Node !== 'undefined' && o instanceof Node)) return;
      seen.add(o);
      if (typeof o.sitekey === 'string') {
        add(out.recaptcha, {siteKey: o.sitekey, version: 'v2',
                            invisible: o.size === 'invisible', action: typeof o.action === 'string' ? o.action : '',
                            hasCallback: typeof o.callback === 'function' || typeof o.callback === 'string'});
      }
      for (const v of Object.values(o)) walk(v, depth + 1);
    };
    for (const c of Object.values(clients)) walk(c, 0);
  } catch (e) {}
  if (window.grecaptcha && window.grecaptcha.enterprise) for (const r of out.recaptcha) r.enterprise = true;
  for (const el of document.querySelectorAll('.cf-turnstile, [data-sitekey^="0x"]')) {
    add(out.turnstile, {siteKey: el.getAttribute('data-sitekey') || '', action: el.getAttribute('data-action') || '',
                        cData: el.getAttribute('data-cdata') || '', callback: el.getAttribute('data-callback') || ''});
  }
  for (const f of document.querySelectorAll('iframe[src*="challenges.cloudflare.com"]')) {
    const m = (f.getAttribute('src') || '').match(/\/(0x[0-9A-Za-z_-]{8,})\//);
    if (m) add(out.turnstile, {siteKey: m[1]});
  }
  out.hcaptcha = !!document.querySelector('.h-captcha, iframe[src*="hcaptcha.com"], script[src*="hcaptcha.com"]');
  out.cloudflareChallenge = !!(window._cf_chl_opt && document.querySelector('#challenge-form, #challenge-stage, .cf-browser-verification, #cf-challenge-running'));
  out.iframes = document.querySelectorAll('iframe').length;
  out.recaptchaResponseFields = document.querySelectorAll('textarea[name="g-recaptcha-response"], textarea[id^="g-recaptcha-response"]').length;
  out.turnstileResponseFields = document.querySelectorAll('input[name="cf-turnstile-response"]').length;
  return out;
})()
"""

# The image under ``selector`` (img, canvas, input[type=image], or an element with a CSS
# background image) as base64 without the data: prefix. A canvas copy keeps the exact pixels shown;
# a cross-origin image taints the canvas, so the bytes are fetched again with the page's cookies.
_CAPTURE_IMAGE = r"""
(async (selector) => {
  const el = document.querySelector(selector);
  if (!el) return {error: 'no element matches ' + selector};
  const strip = (url) => url.slice(url.indexOf(',') + 1);
  const viaFetch = async (src) => {
    const r = await fetch(src, {credentials: 'include'});
    if (!r.ok) throw new Error('HTTP ' + r.status);
    const blob = await r.blob();
    return await new Promise((ok, bad) => { const fr = new FileReader(); fr.onload = () => ok(strip(fr.result)); fr.onerror = () => bad(fr.error); fr.readAsDataURL(blob); });
  };
  try {
    if (el instanceof HTMLCanvasElement) return {body: strip(el.toDataURL('image/png'))};
    let src = '';
    if (el instanceof HTMLImageElement || (el instanceof HTMLInputElement && el.type === 'image')) src = el.currentSrc || el.src;
    else { const m = getComputedStyle(el).backgroundImage.match(/url\(["']?(.*?)["']?\)/); if (m) src = m[1]; }
    if (!src) return {error: 'the element is not an image, canvas, or element with a background image'};
    if (src.startsWith('data:')) return {body: strip(src)};
    if (el instanceof HTMLImageElement && el.complete && el.naturalWidth) {
      try {
        const c = document.createElement('canvas'); c.width = el.naturalWidth; c.height = el.naturalHeight;
        c.getContext('2d').drawImage(el, 0, 0);
        return {body: strip(c.toDataURL('image/png'))};
      } catch (e) { /* tainted: fetch it */ }
    }
    return {body: await viaFetch(src)};
  } catch (e) { return {error: String(e && e.message || e).slice(0, 200)}; }
})
"""

# Put a token where the page reads it: every response field, the widget callbacks (data-callback
# and the ___grecaptcha_cfg / Turnstile client callbacks), and for v3 and invisible widgets, a
# grecaptcha.execute / turnstile.getResponse that resolves to the token. The form is not submitted.
_INJECT = r"""
((kind, token, siteKey) => {
  const res = {fieldsSet: 0, callbacksCalled: 0, executePatched: false, errors: []};
  const fire = (el) => { for (const t of ['input', 'change']) el.dispatchEvent(new Event(t, {bubbles: true})); };
  const setField = (el) => { el.value = token; if (el.tagName === 'TEXTAREA') el.textContent = token; fire(el); res.fieldsSet++; };
  const called = new Set();
  const call = (cb) => {
    let fn = cb;
    if (typeof fn === 'string') fn = fn.split('.').reduce((o, k) => (o == null ? undefined : o[k]), window);
    if (typeof fn !== 'function' || called.has(fn)) return;
    called.add(fn);
    try { fn(token); res.callbacksCalled++; } catch (e) { res.errors.push(String(e && e.message || e).slice(0, 200)); }
  };
  const matches = (el) => !siteKey || !el.getAttribute('data-sitekey') || el.getAttribute('data-sitekey') === siteKey;
  if (kind === 'turnstile') {
    for (const el of document.querySelectorAll('input[name="cf-turnstile-response"], textarea[name="g-recaptcha-response"]')) setField(el);
    for (const el of document.querySelectorAll('.cf-turnstile[data-callback], [data-sitekey^="0x"][data-callback]')) if (matches(el)) call(el.getAttribute('data-callback'));
    if (window.turnstile) {
      try { window.turnstile.getResponse = () => token; window.turnstile.isExpired = () => false; res.executePatched = true; } catch (e) {}
    }
    return res;
  }
  for (const el of document.querySelectorAll('textarea[name="g-recaptcha-response"], textarea[id^="g-recaptcha-response"], input[name="g-recaptcha-response"]')) setField(el);
  for (const el of document.querySelectorAll('.g-recaptcha[data-callback], [data-sitekey][data-callback]')) if (matches(el)) call(el.getAttribute('data-callback'));
  try {
    const clients = (window.___grecaptcha_cfg || {}).clients || {};
    const seen = new Set();
    const walk = (o, depth) => {
      if (!o || typeof o !== 'object' || depth > 5 || seen.has(o) || (typeof Node !== 'undefined' && o instanceof Node)) return;
      seen.add(o);
      if (typeof o.sitekey === 'string' && (!siteKey || o.sitekey === siteKey) && o.callback) call(o.callback);
      for (const v of Object.values(o)) walk(v, depth + 1);
    };
    for (const c of Object.values(clients)) walk(c, 0);
  } catch (e) { res.errors.push('grecaptcha config: ' + String(e).slice(0, 120)); }
  const patch = (g) => {
    if (!g) return;
    try { g.execute = () => Promise.resolve(token); g.getResponse = () => token; res.executePatched = true; } catch (e) {}
  };
  if (kind === 'recaptcha_v3' || kind === 'recaptcha_v2_invisible') {
    patch(window.grecaptcha);
    if (window.grecaptcha) patch(window.grecaptcha.enterprise);
  } else if (window.grecaptcha) {
    try { const g = window.grecaptcha.enterprise || window.grecaptcha; g.getResponse = () => token; } catch (e) {}
  }
  return res;
})
"""


def capture_image(selector: str) -> str:
    return f"({_CAPTURE_IMAGE})({json.dumps(selector)})"


def inject(kind: str, token: str, site_key: str) -> str:
    return f"({_INJECT})({json.dumps(kind)}, {json.dumps(token)}, {json.dumps(site_key)})"


def fill_text(selector: str, text: str) -> str:
    """Type an image captcha's answer into ``selector`` (an input or textarea)."""
    return ("((s, t) => { const el = document.querySelector(s); if (!el) return {error: 'no element matches ' + s};"
            " el.focus(); el.value = t; for (const e of ['input', 'change']) el.dispatchEvent(new Event(e, {bubbles: true}));"
            " return {filled: true}; })" f"({json.dumps(selector)}, {json.dumps(text)})")


def as_dict(value: Any) -> dict:
    return value if isinstance(value, dict) else {}
