// The in-page button and panel (content-overlay.js): stylesheet rules that keep the design from
// breaking, and where the button sits on the video.
import { test } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { createRequire } from 'node:module';

const Policy = createRequire(import.meta.url)('../shared/policy.js');
const source = readFileSync(new URL('../shared/content-overlay.js', import.meta.url), 'utf8');
const css = (() => {
  const start = source.indexOf('style.textContent = `');
  assert.ok(start > 0, 'stylesheet found');
  const body = source.slice(start + 'style.textContent = `'.length);
  return body.slice(0, body.indexOf('`'));
})();

/** Innermost `selector { declarations }` blocks (rules inside @media included). */
function rules(text) {
  const out = [];
  for (const m of text.matchAll(/([^{}]+)\{([^{}]*)\}/g)) out.push({ selector: m[1].trim(), body: m[2] });
  return out;
}
const rule = (selector) => rules(css).find((r) => r.selector === selector);
const px = (body, prop) => {
  const m = new RegExp('(?:^|[;\\s])' + prop + ':\\s*(\\d+(?:\\.\\d+)?)px').exec(body);
  return m ? Number(m[1]) : NaN;
};

test('Overlay style: resets have zero specificity, so component rules always win', () => {
  // `.chip button { all: unset }` (0,1,1) used to beat `.btn { padding }` and `.x { width }` (0,1,0):
  // the label ran into the separator and the × was squeezed.
  const resets = rules(css).filter((r) => /(^|[;\s])all:/.test(r.body));
  assert.ok(resets.length >= 2, 'the controls are reset');
  for (const r of resets) {
    assert.ok(r.selector === ':host' || /^:where\([^()]*\)$/.test(r.selector),
      'a reset must be :host or wrapped in :where(): ' + r.selector);
  }
});

test('Overlay style: the dismiss control is a comfortable target and nothing in the button wraps', () => {
  const x = rule('.x');
  assert.ok(x, '.x rule');
  assert.ok(px(x.body, 'width') >= 24 && px(x.body, 'height') >= 24, '× target at least 24 × 24 px');
  assert.match(rule('.chip').body, /white-space:\s*nowrap/);
  assert.match(rule('.btn .label').body, /text-overflow:\s*ellipsis/, 'a too-narrow window shortens the label instead of overlapping the ×');
  assert.match(rule('.title').body, /-webkit-line-clamp:\s*2/, 'long titles stop at two lines');
  for (const sel of ['.name', '.sub']) assert.match(rule(sel).body, /text-overflow:\s*ellipsis/, sel);
});

test('Overlay style: no required motion, and the panel follows the system appearance', () => {
  const reduced = /@media \(prefers-reduced-motion: reduce\) \{([\s\S]*?)\}\s*\}/.exec(css);
  assert.ok(reduced, 'reduced-motion block');
  assert.match(reduced[1], /animation:\s*none/);
  assert.match(reduced[1], /transition:\s*none/);
  assert.match(css, /@media \(prefers-color-scheme: dark\)/);
  assert.doesNotMatch(css, /url\(|@import|@font-face/, 'self-contained: no external fonts or images');
});

test('Overlay button: its real width keeps it inside the video\'s top-right corner', () => {
  const video = { top: 100, right: 1000, left: 200, bottom: 550 };
  const pos = Policy.overlayButtonPosition(video, 1280, 'video', 208);
  assert.equal(pos.left + 208, 1000 - 10, 'right edge 10 px inside the video');
  assert.equal(pos.top, 110);
  assert.equal(Policy.overlayButtonPosition(video, 1280, 'video').left, 1000 - 170 - 10, 'unknown width: 170 px');
  const edge = Policy.overlayButtonPosition({ top: 0, right: 1280, left: 600, bottom: 400 }, 1280, 'video', 208);
  assert.ok(edge.left + 208 <= 1280 - 8, 'stays on screen');
  const narrow = Policy.overlayButtonPosition({ top: 48, right: 360, left: 0, bottom: 250 }, 360, 'video', 208);
  assert.ok(narrow.left >= 8 && narrow.left + 208 <= 360 - 8, '360 px window');
});

test('Overlay button: small players get the icon-only button, with the same accessible name', () => {
  const limit = /const COMPACT_BELOW = (\d+);/.exec(source);
  assert.ok(limit && Number(limit[1]) >= 240 && Number(limit[1]) <= 360, 'a sensible player width limit');
  assert.match(rule('.chip.compact .btn .label').body, /display:\s*none/, 'the label hides');
  assert.ok(px(rule('.chip.compact .btn').body, 'width') >= 24, 'the icon button stays a comfortable target');
  // The class is set before the chip is measured, so the compact width is what positions it.
  const place = source.slice(source.indexOf('function place()'), source.indexOf('function placePanel()'));
  const toggled = place.indexOf("chip.classList.toggle('compact'");
  const measured = place.indexOf('chip.getBoundingClientRect()');
  assert.ok(toggled >= 0 && measured > toggled, 'compact is decided before the chip is measured');
  assert.match(source, /setAttribute\('aria-label', audio \? 'Download this audio with Nexus' : 'Download this video with Nexus'\)/,
               'the accessible name never depends on the visible label');
});

test('Overlay: right-to-left titles, high-contrast edge, pressed main row, hover keeps the button', () => {
  assert.match(source, /main\.dir = 'auto'/, 'page titles follow their own direction');
  assert.match(source, /n\.dir = 'auto'/, 'row names too');
  assert.match(rule('.title, .name').body, /text-align:\s*start/);
  assert.match(css, /@media \(forced-colors: active\) \{ \.chip, \.panel \{ outline: 1px solid CanvasText; \}/);
  assert.ok(rule('.item.primary:active'), 'the main row has a pressed state');
  assert.match(source, /chip\.matches\(':hover'\)/, 'the hide timer never moves a hovered button');
});
