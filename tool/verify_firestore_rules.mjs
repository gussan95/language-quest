import fs from 'node:fs';
import path from 'node:path';

const rulesPath = path.resolve('firestore.rules');
const content = fs.readFileSync(rulesPath, 'utf8');

const checks = [
  ['rules_version v2', /rules_version\s*=\s*'2'/],
  ['default deny all', /match\s*\/\{document=\*\*\}\s*\{[\s\S]*?allow\s+read,\s*write:\s*if\s+false;/],
  ['owner auth helper', /function\s+isOwner\(uid\)\s*\{[\s\S]*?request\.auth\.uid\s*==\s*uid/],
  ['meta/profile denies client entitlement write', /!?\(\s*'entitlement'\s+in\s+request\.resource\.data\s*\)/],
  ['meta/profile denies entitlement update diff', /affectedKeys\(\)\.hasAny\(\['entitlement'\]\)/],
  ['chunks id pattern validation', /chunkId\.matches\('\^\(f\|w\|q\)_\[0-9\]\{2\}\$'\)/],
  ['chunks entries size limit', /request\.resource\.data\.entries\.size\(\)\s*<=\s*800/],
  ['syncOperations immutable update denied', /match\s+\/syncOperations\/\{opId\}[\s\S]*?allow\s+update:\s*if\s+false;/],
  ['dailyStats date key format check', /dateKey\.matches\('\^\[0-9\]\{4\}-\[0-9\]\{2\}-\[0-9\]\{2\}\$'\)/],
  ['eventBuckets size limit', /get\('events',\s*\[\]\)\.size\(\)\s*<=\s*250/],
  ['no open allow read/write true', /(?!)/],
];

let failed = 0;
for (const [label, regex] of checks) {
  if (label === 'no open allow read/write true') {
    const bad = /allow\s+(read|write|create|update|delete)\s*:\s*if\s+true\s*;/.test(content);
    if (bad) {
      console.error(`FAIL: ${label}`);
      failed++;
    } else {
      console.log(`PASS: ${label}`);
    }
    continue;
  }
  if (!regex.test(content)) {
    console.error(`FAIL: ${label}`);
    failed++;
  } else {
    console.log(`PASS: ${label}`);
  }
}

// 括弧バランスの簡易構文検査
let depth = 0;
for (const ch of content) {
  if (ch === '{') depth++;
  if (ch === '}') depth--;
  if (depth < 0) {
    console.error('FAIL: brace balance negative');
    failed++;
    break;
  }
}
if (depth !== 0) {
  console.error(`FAIL: unclosed braces (depth=${depth})`);
  failed++;
} else {
  console.log('PASS: brace balance');
}

if (failed > 0) {
  process.exit(1);
}
console.log('All firestore.rules static policy checks passed.');
