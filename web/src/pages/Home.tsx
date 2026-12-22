import { useCallback, useEffect, useMemo, useRef, useState, type ReactNode } from 'react'
import { api, type CanvasPreset, type ProjectSummary } from '../api'
import { navigate } from '../App'
import { ConfirmDialog, Modal } from '../components/Dialog'
import { PageHeader } from '../components/Shell'
import { Onboarding } from '../components/Onboarding'
import { PlatformPreview, placeholderCover } from '../components/PlatformPreview'
import { PLATFORMS } from '../editor/platforms'

import { locale, shownName, tr } from '../i18n'
/**
 * The home page: a row of canvas sizes to start from (one click creates the
 * project and opens it), then the recent designs with their thumbnails, then
 * the template library. Both lists show two rows until expanded.
 */

/** The platforms each stock size is for, in the iPhone app's order. */
const DOMESTIC = ['douyin-3-4', 'xhs-3-4', 'xhs-1-1', 'xhs-4-3', 'bili-16-9', 'wx-9-16', 'mp-900-383']
const OVERSEAS = ['yt-16-9', 'tiktok-9-16', 'ig-reels-9-16', 'ig-4-5']

/** The platform a stock size is made for, if any. */
function platformFor(key: string): string | undefined {
  return PLATFORMS.find((p) => p.presets.includes(key))?.id
}

function groupPresets(presets: CanvasPreset[]) {
  const pick = (keys: string[]) => keys.map((k) => presets.find((p) => p.key === k)).filter((p): p is CanvasPreset => !!p)
  const known = new Set([...DOMESTIC, ...OVERSEAS])
  const groups: { label: string; presets: CanvasPreset[]; custom?: boolean }[] = [
    { label: tr('国内平台'), presets: pick(DOMESTIC) },
    { label: tr('海外平台'), presets: pick(OVERSEAS) },
    { label: tr('其他'), presets: presets.filter((p) => !known.has(p.key)), custom: true },
  ]
  return groups.filter((g) => g.presets.length || g.custom)
}

export function Home() {
  const [projects, setProjects] = useState<ProjectSummary[] | null>(null)
  const [templates, setTemplates] = useState<ProjectSummary[] | null>(null)
  const [presets, setPresets] = useState<CanvasPreset[]>([])
  const [error, setError] = useState('')
  const [busy, setBusy] = useState(false)
  const [query, setQuery] = useState('')
  const [custom, setCustom] = useState(false)
  // A size being previewed on the platforms, before anything is made at it.
  const [previewing, setPreviewing] = useState<{ preset: CanvasPreset; platform: string } | null>(null)
  const [confirmDelete, setConfirmDelete] = useState<ProjectSummary | null>(null)

  const reload = useCallback(async () => {
    try {
      setError('')
      const [p, ps, t] = await Promise.all([api.projects(), api.presets(), api.projects({ kind: 'template' })])
      setProjects(p)
      setPresets(ps)
      setTemplates(t)
    } catch (e: any) {
      setError(e?.message ?? String(e))
    }
  }, [])

  useEffect(() => {
    document.title = 'Polyfork'
    void reload()
  }, [reload])

  async function create(input: { preset?: string; width?: number; height?: number }) {
    setBusy(true)
    try {
      const proj = await api.createProject(input)
      navigate(`/editor/${proj.id}`)
    } catch (e: any) {
      setError(e?.message ?? String(e))
      setBusy(false)
    }
  }

  /** Moves a project between the works and the template library. */
  async function move(p: ProjectSummary, kind: ProjectSummary['kind']) {
    try {
      await api.updateProject(p.id, { kind })
      await reload()
    } catch (e: any) {
      setError(e?.message ?? String(e))
    }
  }

  /** Starts a work as a copy of a template, and opens it. */
  async function useTemplate(t: ProjectSummary) {
    setBusy(true)
    try {
      const p = await api.duplicateProject(t.id)
      navigate(`/editor/${p.id}`)
    } catch (e: any) {
      setError(e?.message ?? String(e))
      setBusy(false)
    }
  }

  async function remove(id: string) {
    setConfirmDelete(null)
    try {
      await api.deleteProject(id)
      await reload()
    } catch (e: any) {
      setError(e?.message ?? String(e))
    }
  }

  // Newest first is the server's order already.
  const shown = useMemo(() => {
    const q = query.trim().toLowerCase()
    return (projects ?? []).filter((p) => !q || p.name.toLowerCase().includes(q))
  }, [projects, query])

  return (
    <div className="relative h-full overflow-y-auto">
      <Onboarding />
      <PageHeader title={tr('作品')}>
        <input aria-label={tr('搜索项目')} placeholder={tr('搜索作品')} value={query} onChange={(e) => setQuery(e.target.value)} className="search-field w-60" />
      </PageHeader>
      <div className="flex flex-col gap-9 px-7 pb-12 pt-2">
        {/* New work: the sizes each platform asks for, grouped the way the iPhone app groups them. */}
        <section className="flex flex-col gap-4" aria-labelledby="new-title">
          <div className="flex items-baseline gap-3">
            <h2 id="new-title" className="m-0 text-[19px] font-semibold text-ink">
              {tr('新建')}
            </h2>
            <span className="text-xs text-faint">{tr('按各平台推荐的尺寸新建空白作品')}</span>
          </div>
          {groupPresets(presets).map((group) => (
            <div key={group.label} className="flex flex-col gap-2">
              <h3 className="m-0 px-1 text-xs font-medium text-muted">{group.label}</h3>
              <div className="flex flex-wrap gap-3">
                {group.presets.map((p) => (
                  <SizeTile
                    key={p.key}
                    name={shortName(p.name)}
                    size={`${p.width} × ${p.height}`}
                    w={p.width}
                    h={p.height}
                    disabled={busy}
                    onClick={() => void create({ preset: p.key })}
                    onPreview={() => setPreviewing({ preset: p, platform: platformFor(p.key) ?? 'all' })}
                  />
                ))}
                {group.custom && <SizeTile name={tr('自定义')} size={tr('任意尺寸')} w={1} h={1} dashed disabled={busy} onClick={() => setCustom(true)} />}
              </div>
            </div>
          ))}
        </section>

        {error && (
          <div role="alert" className="w-full rounded-2xl bg-accent-soft px-5 py-3 text-sm text-accent-dark">
            {error}
          </div>
        )}

        <section className="flex w-full flex-col gap-4">
          <div className="flex items-baseline gap-3">
            <h2 className="m-0 text-[19px] font-semibold text-ink">{tr('最近')}</h2>
            <span className="text-xs text-faint">{projects ? tr('{0} 个设计', projects.length) : ''}</span>
          </div>

          {projects === null && <p className="text-sm text-faint">{tr('载入中……')}</p>}
          {projects?.length === 0 && (
            <p className="rounded-2xl border border-dashed border-line-strong px-6 py-12 text-center text-sm leading-relaxed text-muted">
              {tr('还没有设计。选上面一个尺寸开始，')}
              <br />
              {tr('或者在 Claude Code 里用')} <code className="rounded bg-paper-deep px-1.5 py-0.5 text-xs">{tr('polyfork new \"封面\"')}</code> {tr('创建。')}
            </p>
          )}
          {projects !== null && projects.length > 0 && shown.length === 0 && <p className="text-sm text-faint">{tr('没有名字里带「{0}」的设计。', query)}</p>}

          {/* A search shows every match; otherwise two rows until expanded. */}
          <CollapsibleGrid key={query ? 'search' : 'all'} expanded={!!query} label={tr('设计')}>
            {shown.map((p) => (
              <ProjectTile
                key={p.id}
                project={p}
                subtitle={when(p.updatedAt)}
                actions={[
                  { label: tr('移到模板库'), icon: ICON_TEMPLATE, onClick: () => void move(p, 'template') },
                  { label: tr('删除'), icon: ICON_TRASH, danger: true, onClick: () => setConfirmDelete(p) },
                ]}
              />
            ))}
          </CollapsibleGrid>
        </section>

        <section className="flex w-full flex-col gap-4">
          <div className="flex items-baseline gap-3">
            <h2 className="m-0 text-[19px] font-semibold text-ink">{tr('模板库')}</h2>
            <span className="text-xs text-faint">{templates ? tr('{0} 个模板', templates.length) : ''}</span>
            <div className="flex-1" />
            <a
              href="/templates"
              className="text-[13px] text-muted no-underline hover:text-accent"
              onClick={(e) => {
                e.preventDefault()
                navigate('/templates')
              }}
            >
              {tr('打开模板库 →')}
            </a>
          </div>
          {templates?.length === 0 && (
            <p className="rounded-2xl border border-dashed border-line-strong px-6 py-12 text-center text-sm leading-relaxed text-muted">
              {tr('还没有模板。把喜欢的封面')}
              <a
                href="/templates"
                className="text-accent"
                onClick={(e) => {
                  e.preventDefault()
                  navigate('/templates')
                }}
              >
                {tr('存进模板库')}
              </a>
              {tr('，或者把自己的作品移进来（卡片右上角的 ☆）。')}
            </p>
          )}
          <CollapsibleGrid label={tr('模板')}>
            {(templates ?? []).map((t) => (
              <ProjectTile
                key={t.id}
                project={t}
                subtitle={t.tags.length ? t.tags.map((x) => `#${x}`).join(' ') : when(t.updatedAt)}
                actions={[
                  { label: tr('用这个模板新建'), icon: ICON_COPY, onClick: () => void useTemplate(t) },
                  { label: tr('移回作品'), icon: ICON_UNTEMPLATE, onClick: () => void move(t, 'design') },
                  { label: tr('删除'), icon: ICON_TRASH, danger: true, onClick: () => setConfirmDelete(t) },
                ]}
              />
            ))}
          </CollapsibleGrid>
        </section>
      </div>

      {confirmDelete && (
        <ConfirmDialog
          title={tr('删除「{0}」？', confirmDelete.name)}
          message={(confirmDelete.kind === 'template' ? tr('模板和它的全部图层都会被删除，此操作不能撤销。') : tr('项目和它的全部图层都会被删除，此操作不能撤销。'))}
          confirmLabel={tr('删除')}
          danger
          onConfirm={() => void remove(confirmDelete.id)}
          onCancel={() => setConfirmDelete(null)}
        />
      )}
      {previewing && (
        <PlatformPreview
          canvas={previewing.preset}
          cover={placeholderCover(previewing.preset.width, previewing.preset.height)}
          title={shortName(previewing.preset.name)}
          platformID={previewing.platform}
          onPlatform={(platform) => setPreviewing({ ...previewing, platform })}
          onClose={() => setPreviewing(null)}
          action={{ label: tr('用这个尺寸新建'), disabled: busy, onClick: () => void create({ preset: previewing.preset.key }) }}
        />
      )}
      {custom && <CustomSize busy={busy} onClose={() => setCustom(false)} onCreate={(width, height) => void create({ width, height })} />}
    </div>
  )
}

const svg = (d: string) => (
  <svg width="15" height="15" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.8" strokeLinecap="round" strokeLinejoin="round">
    <path d={d} />
  </svg>
)
const ICON_TRASH = svg('M4 7h16M10 11v6M14 11v6M6 7l1 13h10l1-13M9 7V4h6v3')
const ICON_TEMPLATE = svg('M12 3l2.6 5.6 6 .7-4.5 4.1 1.2 6L12 16.4 6.7 19.4l1.2-6L3.4 9.3l6-.7z')
const ICON_UNTEMPLATE = svg('M9 14l-4-4 4-4M5 10h10a4 4 0 0 1 0 8h-3')
const ICON_COPY = svg('M9 9h11v11H9zM5 15H4V4h11v1')

/**
 * A project on the home page — a work or a template, they are the same kind
 * of thing: its thumbnail opens the editor, and the actions show on hover.
 */
function ProjectTile({
  project: p,
  subtitle,
  actions,
}: {
  project: ProjectSummary
  subtitle: string
  actions: { label: string; icon: ReactNode; danger?: boolean; onClick: () => void }[]
}) {
  return (
    <div className="group relative flex flex-col gap-2.5" data-testid={p.kind === 'template' ? 'template-tile' : 'project-tile'}>
      <a
        href={`/editor/${p.id}`}
        className="flex flex-col gap-2.5 no-underline"
        onClick={(e) => {
          e.preventDefault()
          navigate(`/editor/${p.id}`)
        }}
      >
        <div className="flex aspect-square items-center justify-center rounded-2xl bg-card p-5 shadow-[var(--shadow-card)] transition-shadow group-hover:shadow-[var(--shadow-float)]">
          <Thumbnail project={p} />
        </div>
        <span className="flex flex-col gap-0.5 px-1">
          <span className="truncate text-[13px] font-semibold text-ink">{shownName(p.name)}</span>
          <span className="truncate text-xs text-faint">{subtitle}</span>
        </span>
      </a>
      <div className="absolute right-2 top-2 flex gap-1.5 opacity-0 transition-opacity focus-within:opacity-100 group-hover:opacity-100">
        {actions.map((a) => (
          <button
            key={a.label}
            onClick={a.onClick}
            title={a.label}
            aria-label={`${a.label}「${shownName(p.name)}」`}
            className={`icon-btn h-8 w-8 bg-card/90 text-muted shadow-[var(--shadow-float)] ${a.danger ? 'hover:!bg-accent-soft hover:text-accent' : 'hover:text-ink'}`}
          >
            {a.icon}
          </button>
        ))}
      </div>
    </div>
  )
}

/** Tile width the home grids aim for, and the gap between tiles (gap-5). */
const TILE_MIN = 180
const TILE_GAP = 20

/**
 * The home page's tile grid: as many 180px-or-wider columns as fit, showing
 * the first two rows until 展开.
 */
function CollapsibleGrid({ children, label, expanded: startExpanded = false }: { children: ReactNode[]; label: string; expanded?: boolean }) {
  const box = useRef<HTMLDivElement>(null)
  const [cols, setCols] = useState(0)
  const [expanded, setExpanded] = useState(startExpanded)

  useEffect(() => {
    const el = box.current
    if (!el) return
    const measure = () => setCols(Math.max(1, Math.floor((el.clientWidth + TILE_GAP) / (TILE_MIN + TILE_GAP))))
    measure()
    const ro = new ResizeObserver(measure)
    ro.observe(el)
    return () => ro.disconnect()
  }, [])

  const limit = cols * 2
  const overflows = cols > 0 && children.length > limit
  const visible = overflows && !expanded ? children.slice(0, limit) : children

  return (
    <div className="flex flex-col gap-4">
      <div ref={box} className="grid gap-5" style={{ gridTemplateColumns: `repeat(auto-fill, minmax(${TILE_MIN}px, 1fr))` }}>
        {visible}
      </div>
      {overflows && !startExpanded && (
        <div className="flex justify-center">
          <button className="chip" onClick={() => setExpanded((v) => !v)}>
            {expanded ? tr('收起') : tr('展开更多{0}（还有 {1} 个）', label, children.length - limit)}
          </button>
        </div>
      )}
    </div>
  )
}

/** A size to start from: its proportions drawn as an outline, as in the iPhone app. */
function SizeTile({
  name,
  size,
  w,
  h,
  dashed,
  disabled,
  onClick,
  onPreview,
}: {
  name: string
  size: string
  w: number
  h: number
  dashed?: boolean
  disabled?: boolean
  onClick: () => void
  /** Shows the size on the platforms before making anything. */
  onPreview?: () => void
}) {
  // Fit the aspect ratio inside a 56×48 box.
  const k = Math.min(56 / w, 48 / h)
  const tile = (
    <button disabled={disabled} onClick={onClick} className="size-tile" data-testid="size-tile" aria-label={tr('新建{0}，{1}', name, size)}>
      <span className="flex h-12 items-center justify-center">
        <span
          className={`flex items-center justify-center rounded-[4px] border-[1.5px] ${dashed ? 'border-dashed border-ghost text-muted' : 'border-accent'}`}
          style={{ width: Math.max(Math.round(w * k), 14), height: Math.max(Math.round(h * k), 10) }}
        >
          {dashed && <span className="text-base leading-none">+</span>}
        </span>
      </span>
      <span className="flex flex-col items-center gap-0.5">
        <span className="max-w-full truncate text-[13px] font-semibold text-ink">{name}</span>
        <span className="text-[11px] tabular-nums text-faint">{size}</span>
      </span>
    </button>
  )
  if (!onPreview) return tile
  return (
    <div className="group/tile relative">
      {tile}
      <button
        className="size-tile-preview"
        title={tr('在平台上预览{0}', name)}
        aria-label={tr('在平台上预览{0}', name)}
        onClick={onPreview}
        data-testid="size-preview"
      >
        <svg width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
          <rect x="6.5" y="2.5" width="11" height="19" rx="2.5" />
          <path d="M10.5 18.5h3" />
        </svg>
      </button>
    </div>
  )
}

/** "小红书封面 3:4" → "小红书封面": the ratio is shown on its own line. */
function shortName(source: string): string {
  // The server sends the Chinese name; the dictionary carries its translation.
  const name = tr(source)
  return name.replace(/\s*\d+\s*:\s*\d+\s*$/, '').trim() || name
}

/** "刚刚", "5 分钟前", "昨天" … for the card's second line. */
function when(iso: string): string {
  const t = new Date(iso).getTime()
  const s = (Date.now() - t) / 1000
  if (s < 60) return tr('刚刚')
  if (s < 3600) return tr('{0} 分钟前', Math.floor(s / 60))
  if (s < 86400) return tr('{0} 小时前', Math.floor(s / 3600))
  if (s < 172800) return tr('昨天')
  const d = new Date(t)
  return d.getFullYear() === new Date().getFullYear() ? tr('{0} 月 {1} 日', d.getMonth() + 1, d.getDate()) : d.toLocaleDateString(locale)
}

/**
 * The saved thumbnail, letterboxed to the tile. A project no editor has saved
 * yet has none; it shows its size instead.
 */
function Thumbnail({ project }: { project: ProjectSummary }) {
  const [failed, setFailed] = useState(false)
  if (failed) {
    const k = Math.min(120 / project.width, 160 / project.height)
    return (
      <span
        className="flex items-center justify-center rounded-sm bg-white text-xs text-faint shadow-[var(--shadow-pop)]"
        style={{ width: Math.round(project.width * k), height: Math.round(project.height * k) }}
      >
        {project.width}×{project.height}
      </span>
    )
  }
  return (
    <img
      src={api.thumbnailURL(project)}
      alt=""
      loading="lazy"
      className="max-h-full max-w-full rounded-sm object-contain shadow-[var(--shadow-pop)]"
      onError={() => setFailed(true)}
    />
  )
}

function CustomSize({ busy, onClose, onCreate }: { busy: boolean; onClose: () => void; onCreate: (w: number, h: number) => void }) {
  const [w, setW] = useState('1242')
  const [h, setH] = useState('1656')
  const W = Math.round(Number(w))
  const H = Math.round(Number(h))
  const ok = W >= 1 && H >= 1 && W <= 20000 && H <= 20000
  return (
    <Modal onClose={onClose} label={tr('自定义尺寸')}>
      <form
        className="flex flex-col gap-5 p-6"
        onSubmit={(e) => {
          e.preventDefault()
          if (ok) onCreate(W, H)
        }}
      >
        <h2 className="text-lg font-semibold text-ink">{tr('自定义尺寸')}</h2>
        <div className="flex items-center gap-3">
          <label className="flex h-10 flex-1 items-center gap-2 rounded-[10px] bg-paper px-3">
            <span className="text-xs text-muted">{tr('宽')}</span>
            <input autoFocus type="number" min={1} max={20000} value={w} onChange={(e) => setW(e.target.value)} className="w-full bg-transparent text-right text-sm tabular-nums outline-none" />
          </label>
          <span className="text-faint">×</span>
          <label className="flex h-10 flex-1 items-center gap-2 rounded-[10px] bg-paper px-3">
            <span className="text-xs text-muted">{tr('高')}</span>
            <input type="number" min={1} max={20000} value={h} onChange={(e) => setH(e.target.value)} className="w-full bg-transparent text-right text-sm tabular-nums outline-none" />
          </label>
        </div>
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-ghost" onClick={onClose}>
            {tr('取消')}
          </button>
          <button type="submit" className="btn-primary" disabled={!ok || busy}>
            {tr('创建')}
          </button>
        </div>
      </form>
    </Modal>
  )
}
