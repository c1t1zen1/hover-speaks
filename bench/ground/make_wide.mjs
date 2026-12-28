// Renders wide.html at 2560x1440 and 3440x1440 (1x) and writes wide-2560.png, wide-3440.png and wide.json.
// A target is kept only if a click at the middle of its box reaches it, the box is fully on screen and
// inside its clipping parents, at most 60x26 px, and its task text is unique. Any dropped target fails the
// run, and then nothing is written.
// Run from anywhere: node bench/ground/make_wide.mjs (needs Playwright installed, no browser download).
import { createRequire } from 'node:module'
import { writeFile } from 'node:fs/promises'
import path from 'node:path'
import { fileURLToPath, pathToFileURL } from 'node:url'

const require = createRequire(import.meta.url)
const { chromium } = require('playwright')

const dir = path.dirname(fileURLToPath(import.meta.url))
const HEIGHT = 1440
const WIDTHS = [2560, 3440]
const MAX = { w: 60, h: 26 }

// Runs in the page. Returns every target with its box (left, top, right, bottom in pixels) and the reasons
// it fails, if any.
function measure(max) {
  const els = [...document.querySelectorAll('[data-task]')]
  const count = new Map()
  for (const el of els) count.set(el.dataset.task, (count.get(el.dataset.task) || 0) + 1)
  const W = window.innerWidth
  const H = window.innerHeight
  return els.map((el) => {
    const reasons = []
    const task = el.dataset.task
    // A checkbox or radio target covers its own control as well as its label.
    const control = el.matches('input') ? el : el.querySelector('input[type=checkbox], input[type=radio]')
    const rects = [el, control].filter(Boolean).map((e) => e.getBoundingClientRect())
    const left = Math.min(...rects.map((r) => r.left))
    const top = Math.min(...rects.map((r) => r.top))
    const right = Math.max(...rects.map((r) => r.right))
    const bottom = Math.max(...rects.map((r) => r.bottom))
    const w = right - left
    const h = bottom - top
    if (count.get(task) > 1) reasons.push('task text is not unique')
    if (!el.checkVisibility({ visibilityProperty: true, opacityProperty: true })) reasons.push('not visible')
    if (w < 2 || h < 2) reasons.push('empty box')
    if (left < 0 || top < 0 || right > W || bottom > H) reasons.push('not fully on screen')
    if (w > max.w || h > max.h) reasons.push(`box ${w.toFixed(1)}x${h.toFixed(1)} is larger than ${max.w}x${max.h}`)
    for (let p = el.parentElement; p; p = p.parentElement) {
      const s = getComputedStyle(p)
      if (s.overflowX === 'visible' && s.overflowY === 'visible') continue
      const pr = p.getBoundingClientRect()
      if (left < pr.left || top < pr.top || right > pr.right || bottom > pr.bottom) {
        reasons.push(`clipped by ${p.className || p.tagName}`)
      }
    }
    const reaches = (x, y) => {
      const hit = document.elementFromPoint(x, y)
      return !!hit && el.contains(hit)
    }
    const cx = (left + right) / 2
    const cy = (top + bottom) / 2
    if (!reaches(cx, cy)) reasons.push('a click at the middle does not reach it')
    const edges = [
      [cx, top + 2],
      [cx, bottom - 2],
      [left + 2, cy],
      [right - 2, cy],
    ]
    if (!edges.every(([x, y]) => reaches(x, y))) reasons.push('covered at an edge')
    return { task, box: [left, top, right, bottom], reasons }
  })
}

const browser = await chromium.launch()
const drops = []
const entries = []
const shots = []
try {
  for (const width of WIDTHS) {
    const image = `wide-${width}.png`
    const page = await browser.newPage({ viewport: { width, height: HEIGHT }, deviceScaleFactor: 1 })
    await page.goto(pathToFileURL(path.join(dir, 'wide.html')).href)
    await page.evaluate(() => document.fonts.ready)
    for (const t of await page.evaluate(measure, MAX)) {
      if (t.reasons.length) {
        drops.push(`${image}  "${t.task}": ${t.reasons.join('; ')}`)
        continue
      }
      const [x0, y0, x1, y1] = t.box
      entries.push({
        image,
        task: t.task,
        box: [x0 / width, y0 / HEIGHT, x1 / width, y1 / HEIGHT].map((v) => Math.round(v * 1000 * 10) / 10),
        size: [Math.round(x1 - x0), Math.round(y1 - y0)],
      })
    }
    shots.push([image, await page.screenshot({ type: 'png' })])
    await page.close()
  }
} finally {
  await browser.close()
}

if (drops.length) {
  console.error(`${drops.length} target check(s) failed; nothing was written:`)
  for (const d of drops) console.error(`  ${d}`)
  process.exitCode = 1
} else {
  for (const [name, buf] of shots) await writeFile(path.join(dir, name), buf)
  await writeFile(path.join(dir, 'wide.json'), JSON.stringify(entries, null, 1) + '\n')
  for (const [name] of shots) {
    console.log(`${name}: ${entries.filter((e) => e.image === name).length} targets`)
  }
}
