import { en } from './i18n.en'

/**
 * The interface language. Chinese is the source: every string in the code is
 * the Chinese text, and `tr()` swaps in the English for English readers.
 *
 * Chosen once at load:
 *   1. `?lang=en` / `?lang=zh` in the address (remembered), for testing;
 *   2. the language remembered from that;
 *   3. inside the Mac app, Chinese: its native windows are not translated yet,
 *      and a page in another language than the window around it reads as broken;
 *   4. with no page at all (tests, the server-side renderer), Chinese;
 *   5. otherwise the browser's (or the iPhone app's) first language: Chinese
 *      for any zh-*, English for everything else.
 */
export type Lang = 'zh' | 'en'

const STORAGE_KEY = 'polyfork.lang'

function detect(): Lang {
  try {
    const asked = new URLSearchParams(location.search).get('lang')
    if (asked === 'en' || asked === 'zh') {
      localStorage.setItem(STORAGE_KEY, asked)
      return asked
    }
  } catch {}
  try {
    const kept = localStorage.getItem(STORAGE_KEY)
    if (kept === 'en' || kept === 'zh') return kept
  } catch {}
  // No page (tests, the server-side renderer): stay with the source text.
  if (typeof document === 'undefined' || typeof navigator === 'undefined') return 'zh'
  if (document.documentElement?.classList.contains('native-mac')) return 'zh'
  const first = (navigator.languages?.length ? navigator.languages : [navigator.language]).find(Boolean)
  return !first || first.toLowerCase().startsWith('zh') ? 'zh' : 'en'
}

export const lang: Lang = detect()

/** The locale for dates and numbers, matching `lang`. */
export const locale = lang === 'en' ? 'en-US' : 'zh-CN'

if (typeof document !== 'undefined' && document.documentElement) document.documentElement.lang = lang === 'en' ? 'en' : 'zh-CN'

/**
 * The text in the interface language. `zh` is the Chinese source; `{0}`, `{1}`…
 * in it are filled with `args`, in either language, so a translation may move them.
 * A translation written "one|other" picks by its first argument: "1 design", "2 designs".
 */
export function tr(zh: string, ...args: (string | number)[]): string {
  let text = lang === 'en' ? (en[zh] ?? zh) : zh
  if (text.includes('|') && text !== zh) {
    const [one, other] = text.split('|')
    text = args[0] === 1 ? one : other
  }
  return args.length ? text.replace(/\{(\d+)\}/g, (m, i) => (+i < args.length ? String(args[+i]) : m)) : text
}

/**
 * Names the Mac gives things by default, in Chinese: a new work, a new template,
 * the starter library categories, a new board. They are stored as written, and
 * things look them up by those names (the command line finds 「人像」, the
 * library drawer finds 「背景」), so they are translated only where shown.
 * A name someone typed is shown as it is.
 */
const DEFAULT_NAMES = new Set(['未命名设计', '未命名模板', '人像', '背景', 'APP Logo', '装饰元素'])

export function shownName(name: string): string {
  if (DEFAULT_NAMES.has(name)) return tr(name)
  const board = /^画板 ?(\d+)$/.exec(name)
  return board ? tr('画板 {0}', board[1]) : name
}
