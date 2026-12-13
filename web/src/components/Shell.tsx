import type { ReactNode } from 'react'
import { navigate } from '../App'
import { Lockup } from './Brand'

import { tr } from '../i18n'
export type ShellPage = 'home' | 'templates' | 'library' | 'palettes'

/** Line icons in the spirit of SF Symbols, drawn at 18px. */
const ICONS: Record<ShellPage, ReactNode> = {
  home: <path d="M4 4h6.5v6.5H4zM13.5 4H20v6.5h-6.5zM4 13.5h6.5V20H4zM13.5 13.5H20V20h-6.5z" />,
  templates: (
    <>
      <rect x="6" y="3.5" width="12" height="14" rx="2" />
      <path d="M4 7.5v11a2 2 0 0 0 2 2h9" />
    </>
  ),
  library: (
    <>
      <rect x="3.5" y="5" width="17" height="14" rx="2.5" />
      <circle cx="9" cy="10" r="1.6" />
      <path d="m20.5 16-4.5-4.5L8 19.5" />
    </>
  ),
  palettes: (
    <>
      <path d="M12 3.5a8.5 8.5 0 1 0 0 17c1.2 0 1.8-.8 1.8-1.7 0-1.3-1.2-1.6-1.2-2.8 0-1 .8-1.7 1.9-1.7h2.2a3.8 3.8 0 0 0 3.8-3.8C20.5 6.6 16.7 3.5 12 3.5Z" />
      <circle cx="7.8" cy="11" r="1" />
      <circle cx="10.5" cy="7.4" r="1" />
      <circle cx="15" cy="7.6" r="1" />
    </>
  ),
}

const ITEMS: { page: ShellPage; label: string; href: string }[] = [
  { page: 'home', label: tr('作品'), href: '/' },
  { page: 'templates', label: tr('模板'), href: '/templates' },
  { page: 'library', label: tr('素材'), href: '/library' },
  { page: 'palettes', label: tr('配色'), href: '/palettes' },
]

/**
 * The window frame for everything but the editor, as the iPhone app's tab bar
 * becomes a sidebar on a Mac: a floating Liquid Glass sidebar with the places
 * to go, and the page beside it. On macOS the traffic lights sit in the
 * sidebar's top row (app/main.js places them there).
 */
export function Shell({ page, children }: { page: ShellPage; children: ReactNode }) {
  return (
    <div className="flex h-full bg-paper">
      <aside className="sidebar m-3 mr-0 flex w-[208px] shrink-0 flex-col px-3 pb-4">
        <div className="sidebar-lights h-10 shrink-0" aria-hidden />
        <div className="flex h-12 items-center px-2">
          <Lockup size={24} />
        </div>
        <nav aria-label={tr('导航')} className="mt-2 flex flex-col gap-0.5">
          {ITEMS.map((item) => {
            const current = item.page === page
            return (
              <a
                key={item.page}
                href={item.href}
                aria-current={current ? 'page' : undefined}
                data-testid={`nav-${item.page}`}
                className={`sidebar-item ${current ? 'is-current' : ''}`}
                onClick={(e) => {
                  e.preventDefault()
                  if (!current) navigate(item.href)
                }}
              >
                <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
                  {ICONS[item.page]}
                </svg>
                {item.label}
              </a>
            )
          })}
        </nav>
      </aside>
      <main className="flex min-w-0 flex-1 flex-col">{children}</main>
    </div>
  )
}

/** A page's large title, with its actions on the right, as in the iPhone app. */
export function PageHeader({ title, subtitle, children }: { title: ReactNode; subtitle?: ReactNode; children?: ReactNode }) {
  return (
    <header className="flex min-h-[76px] shrink-0 flex-wrap items-center gap-3 px-7 pt-3">
      <h1 className="m-0 text-[26px] font-bold tracking-tight text-ink">{title}</h1>
      {subtitle && <span className="text-xs text-faint">{subtitle}</span>}
      <div className="flex-1" />
      {children}
    </header>
  )
}
