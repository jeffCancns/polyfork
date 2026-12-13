import { useEffect, useState } from 'react'
import { api, type ProjectSummary } from '../api'
import { navigate } from '../App'
import { PaletteBrowser } from '../components/PaletteParts'

import { tr } from '../i18n'
export function Palettes({ id }: { id?: string }) {
  const [projects, setProjects] = useState<ProjectSummary[]>([])
  const [project, setProject] = useState(() => new URLSearchParams(location.search).get('project') ?? '')
  const [error, setError] = useState('')
  const [board, setBoard] = useState(() => new URLSearchParams(location.search).get('board') ?? undefined)
  useEffect(() => {
    document.title = tr('配色 · Polyfork')
    void api.projects({ kind: 'all' }).then((ps) => { setProjects(ps); setProject((p) => p || ps.find((x) => x.kind === 'design')?.id || '') })
      .catch((e: Error) => setError(e.message))
  }, [])
  return (
    <div className="flex h-full flex-col bg-paper">
      <header className="flex min-h-[76px] shrink-0 flex-wrap items-center gap-3 px-7 pt-3">
        {id ? <a href={`/palettes${location.search}`} className="chip" onClick={(e) => { e.preventDefault(); navigate(`/palettes${location.search}`) }}>{tr('‹ 配色')}</a> : <h1 className="m-0 text-[26px] font-bold tracking-tight text-ink">{tr('配色')}</h1>}
        <div className="flex-1" />
        {projects.length > 0 && <select aria-label={tr('应用配色的项目')} value={project} className="field-capsule min-w-0 max-w-[min(15rem,50vw)]" onChange={(e) => {
          setProject(e.target.value); setBoard(undefined)
          const url = new URL(location.href); url.searchParams.set('project', e.target.value); url.searchParams.delete('board'); history.replaceState(null, '', url)
        }}>
          <option value="" disabled>{tr('选择项目')}</option>
          {projects.map((p) => <option key={p.id} value={p.id}>{p.name}</option>)}
        </select>}
      </header>
      {error && <p role="alert" className="mx-5 text-sm text-accent">{error}</p>}
      <div className="flex min-h-0 w-full flex-1 px-3 pb-3">
        <PaletteBrowser selectedID={id} onSelect={(next) => navigate(`/palettes${next ? `/${encodeURIComponent(next)}` : ''}${location.search}`)} onApply={project ? async (palette) => { await api.applyPalette(project, palette, board) } : undefined} />
      </div>
    </div>
  )
}
