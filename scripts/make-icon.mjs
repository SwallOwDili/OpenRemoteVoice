// 生成应用图标 Resources/AppIcon.icns（设计见 design/merged/mockup.html 的图标卡）：
// 白底超椭圆，中间一支石墨遥控器，方向环「上」一段亮琥珀。32 pt 及以下删掉细节，只留机身、方向环和音量条。
// 用法：node scripts/make-icon.mjs（需要 rsvg-convert；改了图标设计才需要重新跑）
import { execFileSync } from 'node:child_process';
import { mkdtempSync, writeFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');

/** 超椭圆（|x|^n + |y|^n = 1），比圆角矩形更像 macOS 图标的外形。 */
function squircle(x0, y0, s, n = 5) {
  const pts = [];
  for (let i = 0; i < 240; i++) {
    const t = (i / 240) * 2 * Math.PI, c = Math.cos(t), si = Math.sin(t);
    pts.push([x0 + s / 2 + Math.sign(c) * Math.abs(c) ** (2 / n) * s / 2, y0 + s / 2 + Math.sign(si) * Math.abs(si) ** (2 / n) * s / 2]);
  }
  return 'M' + pts.map(p => p[0].toFixed(1) + ',' + p[1].toFixed(1)).join('L') + 'Z';
}

/** 方向环的一段（角度：右 0、下 90、左 180、上 -90）。 */
function sector(cx, cy, r0, r1, a0, a1) {
  const p = (r, a) => [cx + r * Math.cos(a * Math.PI / 180), cy + r * Math.sin(a * Math.PI / 180)].map(v => v.toFixed(2));
  const [x0, y0] = p(r1, a0), [x1, y1] = p(r1, a1), [x2, y2] = p(r0, a1), [x3, y3] = p(r0, a0);
  return `M${x0},${y0}A${r1},${r1} 0 0 1 ${x1},${y1}L${x2},${y2}A${r0},${r0} 0 0 0 ${x3},${y3}Z`;
}

function icon(small) {
  // 设计稿的超椭圆是 900 宽；macOS 图标网格是 1024 里留 100 边、主体 824，所以整体缩到 824/900。
  const k = 824 / 900, sq = squircle(62, 62, 900), cx = 512;
  const seg = a => sector(cx, 372, 50, 112, a - 45 + 2.2, a + 45 - 2.2);
  const key = '#4b4b51';
  let s = `<svg width="1024" height="1024" viewBox="0 0 1024 1024" xmlns="http://www.w3.org/2000/svg">
  <defs>
   <linearGradient id="bg" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#ffffff"/><stop offset="1" stop-color="#d6d9e0"/></linearGradient>
   <linearGradient id="bd" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#3d3d42"/><stop offset="1" stop-color="#18181a"/></linearGradient>
   <linearGradient id="hl" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="#fff" stop-opacity=".9"/><stop offset=".35" stop-color="#fff" stop-opacity="0"/></linearGradient>
   <filter id="bl" x="-80%" y="-80%" width="260%" height="260%"><feGaussianBlur stdDeviation="22"/></filter>
   <filter id="sh" x="-30%" y="-10%" width="160%" height="130%"><feGaussianBlur stdDeviation="16"/></filter>
   <filter id="plate" x="-10%" y="-10%" width="120%" height="125%"><feGaussianBlur stdDeviation="10"/></filter>
  </defs>
  <g transform="translate(512 512) scale(${k}) translate(-512 -512)">
  <path d="${sq}" transform="translate(0 14)" fill="#000" opacity=".22" filter="url(#plate)"/>
  <path d="${sq}" fill="url(#bg)"/><path d="${sq}" fill="url(#hl)"/>
  <path d="${sq}" fill="none" stroke="#fff" stroke-opacity=".8" stroke-width="3"/>`;
  if (!small) s += `<rect x="380" y="212" width="264" height="680" rx="132" fill="#000" opacity=".28" filter="url(#sh)"/>`;
  s += `<rect x="372" y="166" width="280" height="700" rx="140" fill="url(#bd)"/>
  <rect x="373.5" y="167.5" width="277" height="697" rx="138.5" fill="none" stroke="#fff" stroke-opacity=".16" stroke-width="3"/>`;
  const up = seg(-90);
  if (!small) s += `<path d="${up}" fill="#ff9f0a" filter="url(#bl)" opacity=".8"/>`;
  for (const a of [0, 90, 180]) s += `<path d="${seg(a)}" fill="${key}"/>`;
  s += `<path d="${up}" fill="#ffb340"/><circle cx="${cx}" cy="372" r="38" fill="#2a2a2d"/>`;
  if (!small) {
    s += `<circle cx="${cx}" cy="218" r="9" fill="#09090a"/>`;
    s += `<circle cx="454" cy="560" r="26" fill="${key}"/><circle cx="512" cy="560" r="26" fill="${key}"/><circle cx="570" cy="560" r="26" fill="${key}"/>`;
  }
  s += `<rect x="476" y="${small ? 580 : 636}" width="72" height="${small ? 220 : 168}" rx="36" fill="${key}"/>`;
  if (!small) s += `<path d="M488 720h48" stroke="#fff" stroke-opacity=".16" stroke-width="4" stroke-linecap="round"/>`;
  return s + `</g></svg>`;
}

const work = mkdtempSync(join(tmpdir(), 'openremote-icon-'));
const set = join(work, 'AppIcon.iconset');
execFileSync('mkdir', ['-p', set]);
writeFileSync(join(work, 'full.svg'), icon(false));
writeFileSync(join(work, 'small.svg'), icon(true));
// [点数, 倍率]：32 pt 及以下用简化版
for (const [pt, scale] of [[16, 1], [16, 2], [32, 1], [32, 2], [128, 1], [128, 2], [256, 1], [256, 2], [512, 1], [512, 2]]) {
  const px = pt * scale, name = `icon_${pt}x${pt}${scale === 2 ? '@2x' : ''}.png`;
  execFileSync('rsvg-convert', ['-w', String(px), '-h', String(px), '-o', join(set, name), join(work, pt <= 32 ? 'small.svg' : 'full.svg')]);
}
execFileSync('iconutil', ['-c', 'icns', set, '-o', join(root, 'Resources/AppIcon.icns')]);
execFileSync('cp', [join(set, 'icon_512x512@2x.png'), join(root, 'design/merged/app-icon-1024.png')]);
rmSync(work, { recursive: true });
console.log('Resources/AppIcon.icns');
