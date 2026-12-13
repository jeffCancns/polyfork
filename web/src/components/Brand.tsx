import { navigate } from '../App'

import { tr } from '../i18n'
/**
 * The polyfork mark (three colour swatches fanned from one rivet) and the
 * lockup with its serif wordmark. The artwork lives in web/public, rendered
 * from docs/brand/polyfork-mark.svg.
 */
export function Mark({ size = 28, className = '' }: { size?: number; className?: string }) {
  // The artwork is a little taller than it is wide (517×561); size is its height.
  return <img src="/logo-mark.png" alt="" draggable={false} style={{ height: size, width: 'auto' }} className={className} />
}

/** Mark + wordmark, as a link home. */
export function Lockup({ size = 32 }: { size?: number }) {
  return (
    <a
      href="/"
      aria-label={tr('polyfork 首页')}
      className="flex items-center gap-2 no-underline"
      onClick={(e) => {
        e.preventDefault()
        navigate('/')
      }}
    >
      <Mark size={size} />
      <span className="font-serif font-black tracking-tight text-ink" style={{ fontSize: Math.round(size * 0.72) }}>
        polyfork
      </span>
    </a>
  )
}
