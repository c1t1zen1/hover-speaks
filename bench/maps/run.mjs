// Holo on the real Google Maps and Google Earth, in Chrome without a window. The prompt, the notes, the tools and the
// reasoning are the app's (`GeneralBench`); the mouse and the keyboard are Playwright's. The address of the page is the judge.
//   bench/general/live.sh --build-only && node bench/maps/run.mjs [--holdout] [--only earth] [--rounds 2] [--bridge FILE]
import { chromium } from '../general/node_modules/playwright/index.mjs'
import { spawn } from 'node:child_process'
import { createInterface } from 'node:readline'
import { mkdir, writeFile } from 'node:fs/promises'
import { fileURLToPath, pathToFileURL } from 'node:url'
import { parseArgs } from 'node:util'
import { dev, holdout, view } from './tasks.mjs'

const root = fileURLToPath(new URL('../..', import.meta.url))
const { values: flags } = parseArgs({
  options: {
    holdout: { type: 'boolean' },
    tasks: { type: 'string' },
    only: { type: 'string' },
    rounds: { type: 'string', default: '1' },
    workers: { type: 'string', default: '6' },
    turns: { type: 'string', default: '25' },
    bridge: {
      type: 'string',
      default: root + '.build/swiftc/debug/GeneralBench',
    },
    name: { type: 'string', default: 'last' },
  },
})
const out = `${root}build/maps/${flags.name}/`
await mkdir(out, { recursive: true })
const [width, height] = [1280, 800]

function holo() {
  const proc = spawn(flags.bridge, [], {
    cwd: root,
    stdio: ['pipe', 'pipe', 'inherit'],
  })
  const lines = createInterface({ input: proc.stdout })[Symbol.asyncIterator]()
  return {
    close: () => proc.kill(),
    async decide(input) {
      proc.stdin.write(JSON.stringify(input) + '\n')
      const { value } = await lines.next()
      const result = JSON.parse(value ?? '{"error":"closed"}')
      if (result.error) throw Error(result.error)
      return result
    },
  }
}

const names = {
  return: 'Enter',
  enter: 'Enter',
  space: 'Space',
  escape: 'Escape',
  esc: 'Escape',
  tab: 'Tab',
  backspace: 'Backspace',
  delete: 'Delete',
  up: 'ArrowUp',
  down: 'ArrowDown',
  left: 'ArrowLeft',
  right: 'ArrowRight',
  cmd: 'Meta',
  ctrl: 'Control',
  alt: 'Alt',
  option: 'Alt',
  shift: 'Shift',
  pageup: 'PageUp',
  pagedown: 'PageDown',
  home: 'Home',
  end: 'End',
}
const chord = (keys) =>
  String(keys)
    .toLowerCase()
    .split('+')
    .map((k) => names[k.trim()] ?? k.trim())
    .join('+')

async function act(page, { name, args: a }) {
  const at = (x = a.x, y = a.y) => [(Number(x ?? 500) * width) / 1000, (Number(y ?? 500) * height) / 1000]
  const wheel = async (steps) => {
    await page.mouse.move(...at())
    for (let i = 0; i < Math.abs(steps); i++) {
      await page.mouse.wheel(0, Math.sign(steps) * 100)
      await page.waitForTimeout(60)
    }
  }
  switch (name) {
    case 'click':
    case 'double_click':
    case 'right_click':
      await page.mouse.move(...at(), { steps: 4 })
      await page.mouse.click(...at(), {
        clickCount: name === 'double_click' ? 2 : 1,
        button: name === 'right_click' ? 'right' : 'left',
      })
      return 'OK'
    case 'move_to':
      await page.mouse.move(...at(), { steps: 4 })
      return 'OK'
    case 'drag_and_drop':
      await page.mouse.move(...at(a.x1, a.y1))
      await page.mouse.down()
      await page.mouse.move(...at(a.x2, a.y2), { steps: 12 })
      await page.mouse.up()
      return 'OK'
    case 'write':
      if (a.x != null && a.y != null) await page.mouse.click(...at())
      await page.waitForTimeout(150)
      await page.keyboard.press('Meta+a')
      await page.keyboard.type(String(a.text ?? ''), { delay: 5 })
      if (a.submit) await page.keyboard.press('Enter')
      return 'OK'
    case 'hotkey':
      await page.keyboard.press(chord(a.keys ?? a.key))
      return 'OK'
    case 'press_keys':
      for (const key of [a.keys].flat().slice(0, 12)) await page.keyboard.press(chord(key))
      return 'OK'
    case 'zoom':
      await wheel((a.direction === 'out' ? 1 : -1) * Math.min(10, Math.max(1, Number(a.steps ?? 3))))
      return 'OK'
    case 'scroll':
      await wheel((a.direction === 'up' ? -1 : 1) * Math.min(8, Number(a.amount ?? 5)))
      return 'OK'
    case 'go_to_url': {
      const url = /^https?:/.test(a.url) ? a.url : 'https://' + a.url
      await page.goto(url, { waitUntil: 'load', timeout: 20000 })
      return 'OK. sent to Google Chrome'
    }
    case 'wait':
      await page.waitForTimeout(1000 * Math.min(5, Number(a.seconds ?? 1)))
      return 'OK'
    case 'open_app':
      return 'OK. Google Chrome is frontmost'
    default:
      return `${name} is not available here`
  }
}

/** Like Hover, which answers a cookie banner by itself. */
async function refuse(page) {
  const button = page.getByRole('button', { name: /^(Reject all|Tout refuser)$/ }).first()
  if (await button.isVisible().catch(() => false)) {
    await button.click()
    await page.waitForLoadState('load')
  }
}
/** What a screen reader is told: the words of Google Earth are drawn, and written nowhere else. */
const words = (page) =>
  page.evaluate(() => {
    document.querySelector('flt-semantics-placeholder')?.dispatchEvent(new MouseEvent('click', { bubbles: true }))
    return [...document.querySelectorAll('flt-semantics-host *')]
      .map((e) => e.getAttribute('aria-label') ?? e.textContent)
      .join('\n')
  })
async function settle(page) {
  let last
  for (let i = 0; i < 12; i++) {
    const now = await page.screenshot({ type: 'jpeg', quality: 72 })
    if (last && Math.abs(now.length - last.length) < last.length * 0.004) return now
    last = now
    await page.waitForTimeout(250)
  }
  return last
}

async function trial(browser, bridge, [id, request, start, check, before], round) {
  const context = await browser.newContext({
    viewport: { width, height },
    locale: 'en-US',
  })
  const page = await context.newPage()
  const row = { id, round, request, actions: [], ms: 0, pass: false }
  try {
    if (start) {
      await page.goto(start, { waitUntil: 'load' })
      await page.waitForTimeout(6000)
      // The user has closed what Earth shows on a first visit.
      await page.keyboard.press('Escape')
      await page.waitForTimeout(500)
    }
    const seen = new Set()
    page.on('framenavigated', () => seen.add(page.url()))
    const began = Date.now()
    let outputs = []
    let answer = ''
    for (let turn = 0; turn < Number(flags.turns) && !answer; turn++) {
      await refuse(page)
      const image = await settle(page)
      seen.add(page.url())
      await writeFile(`${out}${id}-${round}-${turn}.jpg`, image)
      const title = (await page.title()) || 'New Tab'
      const d = await bridge.decide({
        image: image.toString('base64'),
        evidence: true,
        thinking: true,
        turns: Number(flags.turns),
        outputs,
        request: turn ? undefined : request,
        title,
        address: page.url(),
        context: `Now: ${new Date().toDateString()}\nFrontmost app: Google Chrome. Window: ${title.slice(0, 80)}.`,
      })
      row.ms += d.ms
      outputs = []
      if (!d.actions.length) break
      for (const action of d.actions) {
        row.actions.push(action.name + ' ' + JSON.stringify({ ...action.args, element: undefined }))
        if (action.name === 'answer') answer = String(action.args.content ?? ' ')
        outputs.push(
          action.invalid ??
            (action.name === 'answer' ? 'OK' : await act(page, action).catch((e) => '✗ ' + e.message.slice(0, 120)))
        )
      }
      row.turns = turn + 1
    }
    row.seconds = Math.round((Date.now() - began) / 1000)
    // The camera of Earth flies there, then its address follows.
    for (let i = 0; i < 12 && !row.pass; i++) {
      row.address = page.url()
      row.pass =
        !!answer &&
        check(view(row.address), answer, await words(page)) &&
        [before ?? []].flat().every((was) => [...seen].some((u) => u.startsWith('http') && was(view(u))))
      if (!row.pass) await page.waitForTimeout(500)
    }
    row.answer = answer
    await writeFile(`${out}${id}-${round}-end.jpg`, await settle(page))
  } catch (e) {
    row.error = e.message.slice(0, 200)
  } finally {
    await context.close()
  }
  return row
}

const tasks = (
  flags.tasks ? (await import(pathToFileURL(flags.tasks).href)).default : flags.holdout ? holdout : dev
).filter(([id]) => !flags.only || flags.only.split(',').some((o) => id.includes(o)))
const queue = Array.from({ length: Number(flags.rounds) }, (_, r) => tasks.map((t) => [t, r + 1])).flat()
const rows = []
const browser = await chromium.launch({ channel: 'chrome' })
await Promise.all(
  Array.from({ length: Math.min(Number(flags.workers), queue.length) }, async () => {
    const bridge = holo()
    for (let next; (next = queue.shift()); ) {
      const row = await trial(browser, bridge, ...next)
      rows.push(row)
      console.log(row.pass ? 'pass' : 'FAIL', row.id, '·', row.turns, 'turns ·', row.seconds, 's', row.error ?? '')
    }
    bridge.close()
  })
)
await browser.close()
rows.sort((a, b) => a.id.localeCompare(b.id) || a.round - b.round)
await writeFile(out + 'results.json', JSON.stringify(rows, null, 1))
const mean = (key) => (rows.reduce((n, r) => n + (r[key] ?? 0), 0) / rows.length).toFixed(1)
console.log(
  `${rows.filter((r) => r.pass).length} of ${rows.length} · ${mean('turns')} turns · ${mean('seconds')} s on average`
)
