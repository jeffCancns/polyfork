/**
 * Liquid Glass for the floating controls (.island, .menu): real refraction of
 * whatever is behind them — the CanvasKit canvas included — plus a highlight
 * that follows the pointer. Styling lives in styles.css; this module adds the
 * pieces CSS cannot: the SVG refraction filter and the pointer position.
 *
 * Refraction is an SVG displacement filter used inside `backdrop-filter`, which
 * only Chromium (so the Electron app) renders; elsewhere the glass stays a
 * plain blur. The rim bends the backdrop inward over the outer fifth of each
 * edge and leaves the middle untouched, so labels never sit on distorted pixels.
 */

const SVG_NS = 'http://www.w3.org/2000/svg'

/** A ramp across one axis: white at the near edge, mid-grey through the middle, black at the far edge. */
function ramp(axis: 'x' | 'y') {
  const [x2, y2] = axis === 'x' ? [1, 0] : [0, 1]
  const stops: [number, string][] = [[0, '#fff'], [0.07, '#c8c8c8'], [0.14, '#9a9a9a'], [0.2, '#808080'], [0.8, '#808080'], [0.86, '#666'], [0.93, '#383838'], [1, '#000']]
  const svg = `<svg xmlns='${SVG_NS}' width='100' height='100' preserveAspectRatio='none'><defs><linearGradient id='g' x1='0' y1='0' x2='${x2}' y2='${y2}'>${stops
    .map(([o, c]) => `<stop offset='${o}' stop-color='${c}'/>`)
    .join('')}</linearGradient></defs><rect width='100' height='100' fill='url(#g)'/></svg>`
  return `data:image/svg+xml,${encodeURIComponent(svg)}`
}

function filterMarkup(id: string, scale: number) {
  return `<filter id="${id}" x="0" y="0" width="1" height="1" color-interpolation-filters="sRGB">
  <feImage href="${ramp('x')}" preserveAspectRatio="none" x="0" y="0" width="100%" height="100%" result="hx"/>
  <feImage href="${ramp('y')}" preserveAspectRatio="none" x="0" y="0" width="100%" height="100%" result="vy"/>
  <feColorMatrix in="hx" type="matrix" values="1 0 0 0 0  0 0 0 0 0  0 0 0 0 0  0 0 0 0 1" result="r"/>
  <feColorMatrix in="vy" type="matrix" values="0 0 0 0 0  0 1 0 0 0  0 0 0 0 0  0 0 0 0 1" result="g"/>
  <feComposite in="r" in2="g" operator="arithmetic" k2="1" k3="1" result="map"/>
  <feDisplacementMap in="SourceGraphic" in2="map" scale="${scale}" xChannelSelector="R" yChannelSelector="G"/>
</filter>`
}

const media = (q: string) => typeof matchMedia === 'function' && matchMedia(q).matches

export function installLiquidGlass() {
  if (typeof document === 'undefined' || document.getElementById('dv-glass-defs')) return
  const root = document.documentElement
  const chromium = /Chrome\/|Electron\//.test(navigator.userAgent) && CSS.supports('backdrop-filter', 'blur(1px)')
  if (chromium) {
    const holder = document.createElement('div')
    holder.id = 'dv-glass-defs'
    holder.setAttribute('aria-hidden', 'true')
    holder.style.cssText = 'position:absolute;width:0;height:0;overflow:hidden;pointer-events:none'
    // Two strengths: the gentle one for wide bars, the stronger one for small pills and menus.
    holder.innerHTML = `<svg xmlns="${SVG_NS}" width="0" height="0">${filterMarkup('dv-refract', 22)}${filterMarkup('dv-refract-strong', 30)}</svg>`
    document.body.appendChild(holder)
    root.classList.add('glass-refract')
  }

  // The highlight follows the pointer across whichever glass surface it is over.
  let current: HTMLElement | null = null
  let frame = 0
  let last: PointerEvent | null = null
  const paint = () => {
    frame = 0
    if (!last) return
    const glass = (last.target instanceof Element ? last.target.closest<HTMLElement>('.island, .menu') : null) ?? null
    if (glass !== current) {
      current?.removeAttribute('data-glass-hover')
      current = glass
      current?.setAttribute('data-glass-hover', '')
    }
    if (current) {
      const r = current.getBoundingClientRect()
      current.style.setProperty('--glass-x', `${(((last.clientX - r.left) / Math.max(r.width, 1)) * 100).toFixed(1)}%`)
      current.style.setProperty('--glass-y', `${(((last.clientY - r.top) / Math.max(r.height, 1)) * 100).toFixed(1)}%`)
    }
  }
  const onMove = (e: PointerEvent) => {
    if (e.pointerType === 'touch' || media('(prefers-reduced-motion: reduce)') || media('(prefers-reduced-transparency: reduce)')) return
    last = e
    if (!frame) frame = requestAnimationFrame(paint)
  }
  document.addEventListener('pointermove', onMove, { passive: true })
  document.addEventListener('pointerleave', () => {
    current?.removeAttribute('data-glass-hover')
    current = null
  })
}
