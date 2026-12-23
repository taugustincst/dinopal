#!/usr/bin/env node
/* Copies the game's files into ios/www for the iOS app, the way
   android/play/build.gradle copies them into the Android app. The game keeps
   one source; nothing here is edited by hand and ios/www is not checked in.

   The only changes on the way: "Google Play" becomes "App Store" (Apple turns
   down apps that name another store), the More games list, whose links go to
   Google Play, stays hidden, and the page may not be zoomed by a tap on a
   text box, and the privacy page gets a way back. The script then fails if any file still names Google or Android
   where a player could read it.

     node tools/ios-web.cjs */
'use strict';
const fs = require('fs'), path = require('path');
const repo = path.join(__dirname, '..'), ios = path.join(repo, 'ios');
const { web } = JSON.parse(fs.readFileSync(path.join(ios, 'game.json'), 'utf8'));
const from = path.join(repo, web.root), to = path.join(ios, 'www');

function walk(dir, rel = '') {
  return fs.readdirSync(path.join(dir, rel), { withFileTypes: true }).flatMap(e => {
    const r = path.posix.join(rel, e.name);
    return e.isDirectory() ? walk(dir, r) : [r];
  });
}

// "Google Play" with the words around it, in the languages the games speak.
const RULES = [
  [/https:\/\/play\.google\.com\/store\/apps\/details\?id=com\.taugustincst\./g, 'https://apps.apple.com/app/'],
  [/, under Google(?:'s|&#39;s|’s) own privacy policy/g, ", under Apple's own privacy policy"],
  [/Google Play handles (that purchase and its payment|buying)/g, 'Apple handles $1'],
  [/The only connection it uses is the Google Play app on your phone, for the purchase above\./g, "The only connection it uses is Apple's App Store, for the purchase above."],
  [/Only the Google Play app on your phone talks to Google about the purchase\./g, 'Only the App Store part of iOS talks to Apple about the purchase.'],
  [/in the app from Google Play/g, 'in the app from the App Store'],
  [/the Google account/g, 'the Apple account'],
  [/Google Play (edition|version|app)\b/g, 'App Store $1'],
  // German
  [/\b(bei|auf) Google Play(?= anzusehen| öffnen)/g, 'im App Store'], [/\bbei Google Play/g, 'im App Store'],
  [/\büber Google Play/g, 'über den App Store'], [/\bvon Google Play/g, 'vom App Store'],
  [/\bdurch Google Play/g, 'durch den App Store'], [/\bauf Google Play(?= gewartet)/g, 'auf den App Store'],
  [/Google Play (?=ist |bestätigt |zeigt |wird )/g, 'Der App Store '],
  [/\bhat Google Play\b/g, 'hat der App Store'],
  // French, Spanish, Portuguese
  [/\b(sur|via|de|par|à) Google Play/g, "$1 l’App Store"], [/Google Play (?=est |n’|confirme )/g, 'L’App Store '],
  [/\b(en|de|con|a través de|que) Google Play/g, '$1 la App Store'], [/\ba Google Play/g, 'a la App Store'],
  [/Google Play (?=no |aún )/g, 'La App Store '],
  [/\bno Google Play/g, 'na App Store'], [/\bpelo Google Play/g, 'pela App Store'], [/\bdo Google Play/g, 'da App Store'],
  [/\bao Google Play/g, 'à App Store'], [/\bO Google Play/g, 'A App Store'], [/\bo Google Play/g, 'a App Store'],
  // Japanese (no article, so it goes before the English rules)
  [/Google Play(?=[ ]?[\u3040-\u30ff\u4e00-\u9fff])/g, 'App Store'], [/([\u3040-\u30ff\u4e00-\u9fff（][ ]?)Google Play/g, '$1App Store'],
  [/(class(?:Name)?=["']more-store["'];? ?>?|textContent = ')Google Play/g, '$1App Store'],
  // English: "The App Store" at the start of a sentence, "the App Store" inside one.
  [/(^|["'`>]|[.;:!?] )Google Play/gm, '$1The App Store'], [/Google Play/g, 'the App Store'],
  // Code comments and leftovers.
  [/\bthe the App Store/g, 'the App Store']
].concat((web.replace || []).map(([a, b]) => [a, b]));

function forIOS(file, text) {
  if (file === 'index.html') {
    text = text.replace(/(<meta name="viewport" content=")([^"]*)"/, (m, a, v) =>
      /maximum-scale/.test(v) ? m : `${a}${v}, maximum-scale=1"`);
  }
  if (file === 'privacy.html') {   // an iPhone has no Back button
    text = text.replace(/<body[^>]*>/, m => m + '\n<p style="padding-top:env(safe-area-inset-top)"><a href="index.html" ' +
      'style="display:inline-block;padding:10px 0;font-size:1.1rem">&lsaquo; Back to the game</a></p>');
  }
  for (const [a, b] of RULES) text = typeof a === 'string' ? text.split(a).join(b) : text.replace(a, b);
  // The More games list: every title off until it has an App Store page.
  if (/var CATALOG = \[/.test(text)) text = text.replace(/\blive: true\b/g, 'live: false');
  return text;
}

// Names a player must never meet. Comments and the bridge's own name do not count.
function leftovers(file, text) {
  const seen = text.replace(/\/\*[\s\S]*?\*\//g, '').replace(/<!--[\s\S]*?-->/g, '').replace(/(^|\s)\/\/.*$/gm, '')
    .replace(/AndroidBilling|appassets\.androidplatform\.net/g, '');
  return (seen.match(/.{0,50}(?:\bGoogle|Android|Play Store|Play Console).{0,50}/g) || []).map(s => `${file}: ${s.trim()}`);
}

fs.rmSync(to, { recursive: true, force: true });
const wanted = web.include.map(p => new RegExp('^' + p.replace(/[.]/g, '\\.').replace(/\*\*/g, '.+').replace(/(?<!\.)\*/g, '[^/]*') + '$'));
const files = walk(from).filter(f => !/^(node_modules|\.git|ios|android)\//.test(f) && !f.startsWith('icons/more/') && wanted.some(w => w.test(f)));
let problems = [];
// Pages that exist only for iOS, or replace the game's own, live in ios/web.
const own = path.join(ios, 'web');
if (fs.existsSync(own)) for (const f of walk(own)) if (!files.includes(f)) files.push(f);
for (const f of files) {
  const out = path.join(to, f);
  fs.mkdirSync(path.dirname(out), { recursive: true });
  const over = path.join(own, f);
  const src = fs.existsSync(over) ? over : path.join(from, f);
  if (/\.(html|js|mjs|css|webmanifest|json)$/.test(f)) {
    const text = forIOS(f, fs.readFileSync(src, 'utf8'));
    problems = problems.concat(leftovers(f, text));
    fs.writeFileSync(out, text);
  } else fs.copyFileSync(src, out);
}
if (!/privacy\.html/.test(fs.readFileSync(path.join(to, 'index.html'), 'utf8'))) problems.push('the game has no link to its privacy policy (Apple requires one)');
if (!files.includes('index.html')) problems.push('index.html was not copied');
if (problems.length) {
  console.error('Not fit for the App Store build:\n  ' + problems.join('\n  '));
  process.exit(1);
}
console.log(`ios/www: ${files.length} files`);
