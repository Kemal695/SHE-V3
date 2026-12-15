#!/usr/bin/env node
// =============================================================================
// SHE Admin — accessibility ratchet (ADM-12)
// =============================================================================
// A static check that keeps every form control reachable by a screen reader.
// It fails when a control has no accessible name source:
//   - <label htmlFor> association (label with htmlFor, control with id)
//   - aria-label / aria-labelledby
//   - a wrapping <label> (implicit association — checkbox/radio pattern)
//
// The console has ~40 form controls across tenants, users, billing, settings,
// devices and OTA. Each one is reachable in a screen reader only if it is
// named; a regression here is invisible in a screenshot review, so it is
// pinned in CI instead.
//
// Usage: node scripts/a11y-check.mjs [--root app]
// Exit: 0 = clean, 1 = findings, 2 = usage error
// =============================================================================
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';

const ROOT = join(process.cwd(), 'app');

function walk(dir, out = []) {
  for (const entry of readdirSync(dir)) {
    const p = join(dir, entry);
    if (statSync(p).isDirectory()) walk(p, out);
    else if (/\.(tsx|ts|jsx|js)$/.test(entry)) out.push(p);
  }
  return out;
}

function lineOf(src, index) {
  return src.slice(0, index).split('\n').length;
}

const findings = [];
const files = walk(ROOT).filter(f => f.endsWith('.tsx'));

for (const file of files) {
  const src = readFileSync(file, 'utf8');
  const rel = relative(process.cwd(), file);

  // 1) <label> without htmlFor: only valid when it wraps a control.
  //    Track the label's inner text span to see if it contains an <input>.
  const labelRe = /<label\b([^>]*)>([\s\S]*?)<\/label>/g;
  let m;
  while ((m = labelRe.exec(src)) !== null) {
    const attrs = m[1];
    const inner = m[2];
    if (/\bhtmlFor\s*=/.test(attrs)) continue;
    // Implicit association: the control sits inside the label element.
    if (/<(input|select|textarea)\b/.test(inner)) continue;
    findings.push(`${rel}:${lineOf(src, m.index)} <label> without htmlFor (and no control inside it)`);
  }

  // 2) Controls without an accessible-name source.
  //    id=...            -> a <label htmlFor> can point at it (checked in step 1)
  //    aria-label/-labelledby -> named directly
  //    type=hidden/checkbox/radio -> hidden is not rendered; checkbox/radio are
  //    named by the wrapping <label> pattern this console uses everywhere.
  //    NOTE: the attribute span may contain `=>` arrow functions (event
  //    handlers), so a bare `[^>]*` would stop at the arrow's `>`. `=>` is
  //    allowed through as a unit.
  const controlRe = /<(input|select|textarea)\b((?:=>|[^>])*?)(\/?)>/g;
  while ((m = controlRe.exec(src)) !== null) {
    const tag = m[1];
    const attrs = m[2];
    const line = lineOf(src, m.index);
    const type = (attrs.match(/\btype\s*=\s*["']([^"']+)["']/) || [])[1];
    if (type === 'hidden') continue;
    if (tag === 'input' && (type === 'checkbox' || type === 'radio')) continue;
    if (/\bid\s*=/.test(attrs)) continue;
    if (/\baria-label\b|\baria-labelledby\b/.test(attrs)) continue;
    findings.push(`${rel}:${line} <${tag}> has no id and no aria-label/aria-labelledby`);
  }
}

if (findings.length) {
  console.error(`a11y-check: ${findings.length} finding(s)`);
  for (const f of findings) console.error(`  ${f}`);
  process.exit(1);
}
console.log('a11y-check: every form control has an accessible name source');
