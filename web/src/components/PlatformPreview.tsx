import { useEffect, useLayoutEffect, useRef, useState, type CSSProperties, type ReactNode } from 'react'
import type { Board } from '../types'
import { renderBoard } from '../editor/ck'
import { PLATFORMS, SCENES, cropWarning, platformNamed, sceneAspect, type Platform, type SceneID } from '../editor/platforms'
import { Modal } from './Dialog'
import { Switch } from './fields'

import { tr } from '../i18n'
/**
 * The cover as it will look on each platform: a phone screen laid out the way
 * that platform lays it out, with the cover cropped the way it crops it. The
 * board is rendered live, so an edit (by hand or by the AI) shows up at once.
 * The same scenes as the iPhone app's PlatformPreview.swift.
 */

/** A real phone's screen in points; scenes are laid out at this size, then scaled. */
const PHONE = { w: 393, h: 852 }
const ALL = 'all'

export function PlatformPreview({
  board,
  canvas,
  cover: givenCover,
  title,
  platformID,
  onPlatform,
  onClose,
  action,
}: {
  /** The board to show, rendered live. */
  board?: Pick<Board, 'canvas' | 'layers'>
  /** Without a board: the canvas size, and a picture to stand in for the cover. */
  canvas?: { width: number; height: number }
  cover?: string
  title: string
  /** A platform id, or 'all' for every platform side by side. */
  platformID: string
  onPlatform: (id: string) => void
  onClose: () => void
  /** A button at the foot of the sidebar, such as 用这个尺寸新建. */
  action?: { label: string; onClick: () => void; disabled?: boolean }
}) {
  const rendered = useCover(board)
  const cover = givenCover ?? rendered
  const platform = platformNamed(platformID)
  const [scene, setScene] = useState<SceneID>(platform?.scenes[0] ?? 'player')
  const [overlays, setOverlays] = useState(false)
  useEffect(() => {
    if (platform) setScene(platform.scenes[0])
  }, [platform])

  const { width, height } = board?.canvas ?? canvas ?? { width: 1, height: 1 }
  const warning = platform ? cropWarning(platform, scene, width, height) : null

  return (
    <Modal onClose={onClose} label={tr('平台预览')} width="w-[1120px]">
      <div className="flex h-[min(860px,calc(100vh-48px))] overflow-hidden rounded-[20px]">
        {/* Left: where to look. */}
        <aside className="flex w-[244px] shrink-0 flex-col gap-4 border-r border-line p-4">
          <div className="flex items-start justify-between gap-2 pl-1 pt-1">
            <div className="flex flex-col gap-0.5">
              <h2 className="m-0 text-[17px] font-semibold text-ink">{tr('平台预览')}</h2>
              <span className="text-xs text-faint">
                {width} × {height}
                {board ? tr(' · 实时') : ''}
              </span>
            </div>
            <button className="btn-ghost h-[30px] shrink-0 whitespace-nowrap px-3" onClick={onClose}>
              {tr('完成')}
            </button>
          </div>
          <nav aria-label={tr('平台')} className="flex min-h-0 flex-col gap-0.5 overflow-y-auto">
            <PlatformItem current={platformID === ALL} onClick={() => onPlatform(ALL)} icon={ICON_GRID} label={tr('全部平台')} />
            <h3 className="m-0 mt-2 px-2.5 pb-1 text-[11px] font-medium text-faint">{tr('国内平台')}</h3>
            {PLATFORMS.filter((p) => !p.overseas).map((p) => (
              <PlatformItem key={p.id} current={p.id === platformID} onClick={() => onPlatform(p.id)} icon={ICONS[p.id]} label={p.name} />
            ))}
            <h3 className="m-0 mt-2 px-2.5 pb-1 text-[11px] font-medium text-faint">{tr('海外平台')}</h3>
            {PLATFORMS.filter((p) => p.overseas).map((p) => (
              <PlatformItem key={p.id} current={p.id === platformID} onClick={() => onPlatform(p.id)} icon={ICONS[p.id]} label={p.name} />
            ))}
          </nav>
          <div className="flex-1" />
          <div className="flex flex-col gap-3 text-xs leading-relaxed">
            {platform && platform.scenes.length > 1 && (
              <div className="segmented" aria-label={tr('位置')}>
                {platform.scenes.map((s) => (
                  <button key={s} aria-pressed={s === scene} onClick={() => setScene(s)}>
                    {SCENES[s].title}
                  </button>
                ))}
              </div>
            )}
            {(!platform || SCENES[scene].overlays) && (
              <label className="flex items-center justify-between gap-2 text-[13px] text-ink">
                {tr('标出会被遮挡的地方')}
                <Switch label={tr('标出会被遮挡的地方')} on={overlays} onToggle={setOverlays} />
              </label>
            )}
            {warning && <p className="m-0 rounded-xl bg-[#ff9f0a]/12 px-3 py-2 text-[#b25000] dark:text-[#ffb340]">{warning}</p>}
            {platform && <p className="m-0 text-muted">{platform.tip}</p>}
            {action && (
              <button className="btn-primary w-full" disabled={action.disabled} onClick={action.onClick}>
                {action.label}
              </button>
            )}
          </div>
        </aside>

        {/* Right: the phone, or every platform's phone. */}
        <section className="relative flex min-w-0 flex-1 flex-col bg-paper">
          {platform ? (
            <FitPhone>
              {(h) => <Phone height={h} dark={scene === 'player'}><Scene scene={scene} platform={platform} title={title} cover={cover} overlays={overlays} aspect={width / Math.max(height, 1)} /></Phone>}
            </FitPhone>
          ) : (
            <div className="grid min-h-0 flex-1 grid-cols-4 content-center gap-x-5 gap-y-6 overflow-y-auto px-8 py-14">
              {PLATFORMS.map((p) => {
                const s = p.scenes[0]
                const crop = cropWarning(p, s, width, height)
                return (
                  <button key={p.id} className="group flex flex-col items-center gap-2" onClick={() => onPlatform(p.id)} title={tr('只看{0}', p.name)}>
                    <span className="transition-[scale] duration-500 ease-[var(--spring)] group-hover:scale-[1.03]">
                      <Phone height={330} dark={s === 'player'}>
                        <Scene scene={s} platform={p} title={title} cover={cover} overlays={overlays} aspect={width / Math.max(height, 1)} />
                      </Phone>
                    </span>
                    <span className="flex items-center gap-1.5 text-[13px] font-semibold text-ink">
                      {p.name}
                      <span className="font-normal text-faint">{SCENES[s].title}</span>
                    </span>
                    <span className={`text-[11px] ${crop ? 'text-[#b25000] dark:text-[#ffb340]' : 'text-faint'}`}>{crop ? tr('比例不同，会被裁切') : tr('比例合适')}</span>
                  </button>
                )
              })}
            </div>
          )}
        </section>
      </div>
    </Modal>
  )
}

/** The board as a picture, re-rendered (briefly debounced) whenever it changes. */
function useCover(board: Pick<Board, 'canvas' | 'layers'> | undefined): string {
  const [url, setURL] = useState('')
  useEffect(() => {
    if (!board) return
    let live = true
    const t = setTimeout(() => {
      renderBoard(board, { width: 1080 })
        .then((u) => live && setURL(u))
        .catch(() => {})
    }, url ? 250 : 0)
    return () => {
      live = false
      clearTimeout(t)
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [board])
  return url
}

function PlatformItem({ current, onClick, icon, label }: { current: boolean; onClick: () => void; icon: ReactNode; label: string }) {
  return (
    <button className={`sidebar-item w-full ${current ? 'is-current' : ''}`} aria-pressed={current} onClick={onClick}>
      <svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.7" strokeLinecap="round" strokeLinejoin="round" aria-hidden>
        {icon}
      </svg>
      {label}
    </button>
  )
}

/** Gives its child the tallest phone height that fits the space. */
function FitPhone({ children }: { children: (height: number) => ReactNode }) {
  const box = useRef<HTMLDivElement>(null)
  const [h, setH] = useState(0)
  useLayoutEffect(() => {
    const el = box.current
    if (!el) return
    const measure = () => setH(Math.max(200, Math.min(el.clientHeight - 64, ((el.clientWidth - 64) * PHONE.h) / PHONE.w)))
    measure()
    const ro = new ResizeObserver(measure)
    ro.observe(el)
    return () => ro.disconnect()
  }, [])
  return (
    <div ref={box} className="flex min-h-0 flex-1 items-center justify-center">
      {h > 0 && children(h)}
    </div>
  )
}

// --- the phone ----------------------------------------------------------------

/** Light-mode iOS greys, fixed: the platforms' own apps, not Polyfork's theme. */
const G = { bg: '#ffffff', g6: '#f2f2f7', g5: '#e5e5ea', g4: '#d1d1d6', g3: '#c7c7cc', label2: '#8a8a8e', ink: '#000000' }

function Phone({ height, dark, children }: { height: number; dark: boolean; children: ReactNode }) {
  const k = height / PHONE.h
  return (
    <div
      className="relative shrink-0 overflow-hidden"
      style={{ width: PHONE.w * k, height, borderRadius: 54 * k, boxShadow: `0 0 0 ${Math.max(1, 2 * k)}px rgba(60,60,67,.29), 0 ${18 * k}px ${50 * k}px rgba(0,0,0,.22)` }}
      aria-label={tr('手机预览')}
    >
      <div
        className="absolute left-0 top-0 flex origin-top-left flex-col"
        style={{ width: PHONE.w, height: PHONE.h, transform: `scale(${k})`, background: dark ? '#000' : G.bg, color: dark ? '#fff' : G.ink, fontFamily: '-apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif' }}
      >
        <div className="flex h-[54px] shrink-0 items-center justify-between px-[34px] text-[16px] font-semibold" aria-hidden>
          <span>9:41</span>
          <span className="flex items-center gap-1.5">
            <Glyph d={P.wifi} size={17} />
            <span className="relative h-[13px] w-[25px] rounded-[4px] border border-current opacity-90">
              <span className="absolute inset-[1.5px] rounded-[2px] bg-current" />
            </span>
          </span>
        </div>
        <div className="relative min-h-0 flex-1 overflow-hidden">{children}</div>
      </div>
    </div>
  )
}

/** The cover cropped to `aspect` and centred, the way platforms crop. */
function Cover({ url, aspect, radius = 0, style, children }: { url: string; aspect: number; radius?: number; style?: CSSProperties; children?: ReactNode }) {
  return (
    <div
      className="relative w-full overflow-hidden"
      style={{ aspectRatio: String(aspect), borderRadius: radius, background: url ? `${G.g5} url("${url}") center / cover no-repeat` : G.g5, ...style }}
      aria-label={tr('你的封面')}
    >
      {children}
    </div>
  )
}

function Filler({ aspect, radius = 0, shade = 0, children }: { aspect: number; radius?: number; shade?: number; children?: ReactNode }) {
  return (
    <div className="relative w-full" style={{ aspectRatio: String(aspect), borderRadius: radius, background: shade % 2 ? G.g4 : G.g5 }} aria-hidden>
      {children}
    </div>
  )
}

function Bar({ w, h = 10 }: { w: number; h?: number }) {
  return <div className="rounded-full" style={{ width: w, height: h, background: G.g5 }} aria-hidden />
}

/** Marks a region that the platform's own interface covers. */
function Covered({ label, style }: { label: string; style: CSSProperties }) {
  return (
    <div className="absolute border-[1.5px] border-dashed border-[#ff3b30] bg-[#ff3b30]/28" style={style} aria-label={tr('会被遮挡：{0}', label)}>
      <span className="absolute left-1 top-1 rounded bg-[#ff3b30] px-[5px] py-[2px] text-[11px] font-bold leading-none text-white">{label}</span>
    </div>
  )
}

function Glyph({ d, size = 20, fill, style }: { d: string; size?: number; fill?: boolean; style?: CSSProperties }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill={fill ? 'currentColor' : 'none'} stroke={fill ? 'none' : 'currentColor'} strokeWidth="2" strokeLinecap="round" strokeLinejoin="round" style={style} aria-hidden>
      <path d={d} />
    </svg>
  )
}

const P = {
  wifi: 'M2 8.5a15 15 0 0 1 20 0M5.5 12a10 10 0 0 1 13 0M9 15.5a5 5 0 0 1 6 0M12 19h.01',
  heart: 'M12 21s-7.5-4.6-9.6-9.3C.9 8.2 3.1 4.5 6.8 4.5c2.1 0 3.6 1.1 5.2 3 1.6-1.9 3.1-3 5.2-3 3.7 0 5.9 3.7 4.4 7.2C19.5 16.4 12 21 12 21Z',
  bubble: 'M12 3c5 0 9 3.4 9 7.7s-4 7.7-9 7.7c-1 0-2-.1-2.9-.4L4 20l1.4-4C3.9 14.6 3 12.7 3 10.7 3 6.4 7 3 12 3Z',
  bookmark: 'M6 3h12v18l-6-4.5L6 21z',
  share: 'M13 4l8 7.5-8 7.5v-4.5c-5 0-8 1.5-10 5 .6-6 3.6-10.2 10-11z',
  play: 'M7 4.5v15l12-7.5z',
  note: 'M9 18V5l11-2v13M9 18a3 3 0 1 1-6 0 3 3 0 0 1 6 0Zm11-2a3 3 0 1 1-6 0 3 3 0 0 1 6 0Z',
  home: 'M3 11 12 3l9 8v10h-6v-6H9v6H3z',
  search: 'M11 4a7 7 0 1 0 0 14 7 7 0 0 0 0-14Zm9 16-4-4',
  plus: 'M4 4h16v16H4zM12 8v8M8 12h8',
  mail: 'M3 5h18v14H3zM3 6l9 7 9-7',
  person: 'M12 12a4.5 4.5 0 1 0 0-9 4.5 4.5 0 0 0 0 9Zm-8 9c.5-4 3.8-6.5 8-6.5s7.5 2.5 8 6.5',
}

function TabBar({ dark }: { dark: boolean }) {
  return (
    <div className="absolute inset-x-0 bottom-0 flex pb-[26px] pt-[10px]" style={{ background: dark ? '#000' : G.bg }} aria-hidden>
      {[P.home, P.search, P.plus, P.mail, P.person].map((d, i) => (
        <span key={i} className="flex flex-1 justify-center">
          <Glyph d={d} size={24} fill={i === 0} />
        </span>
      ))}
    </div>
  )
}

function Scene({ scene, platform, title, cover, overlays, aspect }: { scene: SceneID; platform: Platform; title: string; cover: string; overlays: boolean; aspect: number }) {
  const t = title || tr('未命名设计')
  switch (scene) {
    case 'player':
      return <PlayerScene platform={platform} title={t} cover={cover} overlays={overlays} />
    case 'profileGrid':
      return <ProfileScene platform={platform} cover={cover} overlays={overlays} />
    case 'waterfall':
      return <WaterfallScene title={t} cover={cover} aspect={sceneAspect('waterfall', aspect)} />
    case 'videoGrid':
      return <VideoGridScene title={t} cover={cover} overlays={overlays} />
    case 'videoFeed':
      return <VideoFeedScene title={t} cover={cover} overlays={overlays} />
    case 'article':
      return <ArticleScene title={t} cover={cover} />
  }
}

// Full-screen vertical video: 抖音, TikTok, 视频号, Reels.
function PlayerScene({ platform, title, cover, overlays }: { platform: Platform; title: string; cover: string; overlays: boolean }) {
  const shadow = { filter: 'drop-shadow(0 1px 2px rgba(0,0,0,.4))' }
  return (
    <div className="absolute inset-0 bg-black text-white">
      {cover && <div className="absolute inset-0" style={{ background: `url("${cover}") center / cover no-repeat` }} aria-label={tr('你的封面')} />}
      <div className="absolute inset-0" style={{ background: 'linear-gradient(transparent 50%, rgba(0,0,0,.55))' }} />
      <div className="absolute inset-x-0 top-[6px] flex justify-center gap-[22px] text-[17px]" style={shadow}>
        <span className="opacity-70">{platform.overseas ? 'Following' : tr('关注')}</span>
        <span className="font-bold">{platform.overseas ? 'For You' : tr('推荐')}</span>
      </div>
      <div className="absolute inset-x-[14px] bottom-[74px] flex items-end gap-4">
        <div className="flex min-w-0 flex-1 flex-col gap-2" style={shadow}>
          <span className="text-[16px] font-bold">{tr('@我的账号')}</span>
          <span className="line-clamp-2 text-[15px]">{title}</span>
          <span className="flex items-center gap-1 text-[13px]">
            <Glyph d={P.note} size={13} /> {tr('原声 · 我的账号')}
          </span>
        </div>
        <div className="flex flex-col items-center gap-5" style={shadow}>
          <span className="h-[46px] w-[46px] rounded-full border-[1.5px] border-white" style={{ background: G.g3 }} />
          {[
            [P.heart, tr('12.3万')],
            [P.bubble, '1024'],
            [P.bookmark, '3562'],
            [P.share, tr('分享')],
          ].map(([d, n]) => (
            <span key={n} className="flex flex-col items-center gap-1">
              <Glyph d={d} size={32} fill />
              <span className="text-[12px] font-semibold">{n}</span>
            </span>
          ))}
        </div>
      </div>
      {overlays && (
        <>
          <Covered label={tr('顶部标签')} style={{ left: 0, right: 0, top: 0, height: 44 }} />
          <Covered label={tr('右侧按钮')} style={{ right: 0, width: 76, top: '38%', height: '48%' }} />
          <Covered label={tr('账号和文案')} style={{ left: 0, width: 'calc(100% - 90px)', bottom: 50, height: 150 }} />
        </>
      )}
      <TabBar dark />
    </div>
  )
}

function Views({ n }: { n: string }) {
  return (
    <span className="absolute bottom-[6px] left-[6px] flex items-center gap-[3px] text-[11px] font-semibold text-white" style={{ filter: 'drop-shadow(0 1px 2px rgba(0,0,0,.5))' }}>
      <Glyph d={P.play} size={11} />
      {n}
    </span>
  )
}

// Profile grid: 抖音, TikTok, Instagram.
function ProfileScene({ platform, cover, overlays }: { platform: Platform; cover: string; overlays: boolean }) {
  const stats: [string, string][] = [
    ['128', platform.overseas ? 'Following' : tr('关注')],
    [tr('3.2万'), platform.overseas ? 'Followers' : tr('粉丝')],
    [tr('45.6万'), platform.overseas ? 'Likes' : tr('获赞')],
  ]
  return (
    <div className="flex flex-col items-center gap-[14px]">
      <span className="mt-[10px] h-[84px] w-[84px] rounded-full" style={{ background: G.g4 }} />
      <span className="text-[18px] font-bold">{tr('我的账号')}</span>
      <div className="flex gap-[30px]">
        {stats.map(([v, l]) => (
          <span key={l} className="flex flex-col items-center gap-[2px]">
            <span className="text-[16px] font-bold">{v}</span>
            <span className="text-[12px]" style={{ color: G.label2 }}>
              {l}
            </span>
          </span>
        ))}
      </div>
      <div className="grid w-full grid-cols-3 gap-[2px]">
        <Cover url={cover} aspect={3 / 4}>
          <Views n={tr('1.2万')} />
          {overlays && <Covered label={tr('播放量')} style={{ left: 0, right: 0, bottom: 0, height: 30 }} />}
        </Cover>
        {Array.from({ length: 11 }, (_, i) => (
          <Filler key={i} aspect={3 / 4} shade={i}>
            <Views n={tr('{0}千', 3 + i * 7)} />
          </Filler>
        ))}
      </div>
    </div>
  )
}

function NoteCard({ title, likes, children }: { title?: string; likes: string; children: ReactNode }) {
  return (
    <div className="flex flex-col gap-[6px] overflow-hidden rounded-[6px] bg-white pb-2">
      {children}
      <div className="px-2">{title ? <span className="line-clamp-2 text-[13px] font-medium">{title}</span> : <Bar w={120} h={9} />}</div>
      <div className="flex items-center gap-[5px] px-2 text-[11px]" style={{ color: G.label2 }}>
        <span className="h-4 w-4 rounded-full" style={{ background: G.g4 }} />
        <span className="flex-1">{title ? tr('我的账号') : tr('用户')}</span>
        <Glyph d={P.heart} size={11} />
        {likes}
      </div>
    </div>
  )
}

// Two-column waterfall: 小红书.
function WaterfallScene({ title, cover, aspect }: { title: string; cover: string; aspect: number }) {
  return (
    <div className="absolute inset-0" style={{ background: G.g6 }}>
      <div className="flex justify-center gap-6 py-[10px] text-[17px]">
        <span style={{ color: G.label2 }}>{tr('关注')}</span>
        <span className="font-bold">{tr('发现')}</span>
        <span style={{ color: G.label2 }}>{tr('附近')}</span>
      </div>
      <div className="flex items-start gap-[6px] px-[6px]">
        <div className="flex flex-1 flex-col gap-[6px]">
          <NoteCard title={title} likes="1024">
            <Cover url={cover} aspect={aspect} />
          </NoteCard>
          <NoteCard likes="88">
            <Filler aspect={1} shade={1} />
          </NoteCard>
        </div>
        <div className="flex flex-1 flex-col gap-[6px]">
          <NoteCard likes="356">
            <Filler aspect={4 / 3} />
          </NoteCard>
          <NoteCard likes={tr('2.1万')}>
            <Filler aspect={3 / 4} shade={1} />
          </NoteCard>
        </div>
      </div>
    </div>
  )
}

function StatsStrip({ left, right }: { left: string; right: string }) {
  return (
    <span className="absolute inset-x-0 bottom-0 flex items-center justify-between px-[6px] py-[5px] text-[10px] font-medium text-white" style={{ background: 'linear-gradient(transparent, rgba(0,0,0,.6))' }}>
      <span className="flex items-center gap-[3px]">
        <Glyph d={P.play} size={10} />
        {left}
      </span>
      <span className="tabular-nums">{right}</span>
    </span>
  )
}

// Two-column video grid: B站.
function VideoGridScene({ title, cover, overlays }: { title: string; cover: string; overlays: boolean }) {
  return (
    <div className="absolute inset-0" style={{ background: G.g6 }}>
      <div className="flex justify-center gap-[22px] py-[10px] text-[16px]">
        {[tr('直播'), tr('推荐'), tr('热门'), tr('动画')].map((x) => (
          <span key={x} className={x === tr('推荐') ? 'font-bold' : ''} style={x === tr('推荐') ? undefined : { color: G.label2 }}>
            {x}
          </span>
        ))}
      </div>
      <div className="grid grid-cols-2 gap-x-2 gap-y-[10px] px-2">
        <div className="flex flex-col gap-[6px] overflow-hidden rounded-[6px] bg-white pb-2">
          <Cover url={cover} aspect={16 / 9}>
            <StatsStrip left={tr('1.2万  356')} right="12:34" />
            {overlays && <Covered label={tr('播放量和时长')} style={{ left: 0, right: 0, bottom: 0, height: 30 }} />}
          </Cover>
          <span className="line-clamp-2 px-[6px] text-[13px]">{title}</span>
          <span className="px-[6px] text-[11px]" style={{ color: G.label2 }}>
            {tr('UP · 我的账号')}
          </span>
        </div>
        {Array.from({ length: 5 }, (_, i) => (
          <div key={i} className="flex flex-col gap-[6px] overflow-hidden rounded-[6px] bg-white pb-2">
            <Filler aspect={16 / 9} shade={i}>
              <StatsStrip left={tr('{0}.3万', i + 2)} right={`0${i + 3}:2${i}`} />
            </Filler>
            <div className="flex flex-col gap-[6px] px-[6px]">
              <Bar w={130} h={9} />
              <Bar w={70} h={8} />
            </div>
          </div>
        ))}
      </div>
    </div>
  )
}

function FeedItem({ title, meta, children }: { title?: string; meta?: string; children: ReactNode }) {
  return (
    <div className="flex flex-col gap-[10px] pb-[18px]">
      {children}
      <div className="flex items-start gap-3 px-3">
        <span className="h-9 w-9 shrink-0 rounded-full" style={{ background: G.g4 }} />
        <div className="flex min-w-0 flex-col gap-1">
          {title ? <span className="line-clamp-2 text-[15px] font-medium">{title}</span> : <Bar w={230} />}
          {meta ? (
            <span className="text-[12px]" style={{ color: G.label2 }}>
              {meta}
            </span>
          ) : (
            <Bar w={150} h={8} />
          )}
        </div>
      </div>
    </div>
  )
}

// Single-column video feed: YouTube.
function VideoFeedScene({ title, cover, overlays }: { title: string; cover: string; overlays: boolean }) {
  return (
    <div>
      <div className="flex gap-2 px-3 py-2">
        {[tr('全部'), tr('音乐'), tr('游戏'), tr('直播')].map((x) => (
          <span key={x} className="rounded-full px-3 py-[6px] text-[14px] font-medium" style={x === tr('全部') ? { background: '#000', color: '#fff' } : { background: G.g6 }}>
            {x}
          </span>
        ))}
      </div>
      <FeedItem title={title} meta={tr('我的频道 · 1.2万次观看 · 3天前')}>
        <Cover url={cover} aspect={16 / 9}>
          <span className="absolute bottom-2 right-2 rounded bg-black/80 px-[5px] py-[2px] text-[12px] font-semibold tabular-nums text-white">12:34</span>
          {overlays && <Covered label={tr('时长')} style={{ right: 0, bottom: 0, width: 72, height: 34 }} />}
        </Cover>
      </FeedItem>
      <FeedItem>
        <Filler aspect={16 / 9} shade={1} />
      </FeedItem>
    </div>
  )
}

// Subscription message: 公众号.
function ArticleScene({ title, cover }: { title: string; cover: string }) {
  return (
    <div className="absolute inset-0 flex flex-col items-center gap-3" style={{ background: G.g6 }}>
      <span className="pt-[14px] text-[12px]" style={{ color: G.label2 }}>
        {tr('昨天 20:30')}
      </span>
      <div className="mx-[14px] self-stretch overflow-hidden rounded-[12px] bg-white">
        <div className="flex items-center gap-2 p-3">
          <span className="h-[26px] w-[26px] rounded-full" style={{ background: G.g4 }} />
          <span className="text-[14px] font-medium">{tr('我的公众号')}</span>
        </div>
        <Cover url={cover} aspect={900 / 383} />
        <p className="m-0 line-clamp-2 p-3 text-[17px] font-semibold">{title}</p>
        <div className="ml-3 h-px" style={{ background: G.g5 }} />
        {[0, 1].map((i) => (
          <div key={i} className="flex items-center justify-between p-3">
            <div className="flex flex-col gap-[6px]">
              <Bar w={190} />
              <Bar w={120} />
            </div>
            <span className="w-[52px]">
              <Filler aspect={1} radius={4} shade={i} />
            </span>
          </div>
        ))}
      </div>
    </div>
  )
}

// --- sidebar icons (generic line glyphs, not the platforms' logos) ---

const ICON_GRID = <path d="M4 4h6.5v6.5H4zM13.5 4H20v6.5h-6.5zM4 13.5h6.5V20H4zM13.5 13.5H20V20h-6.5z" />
const ICONS: Record<string, ReactNode> = {
  douyin: <path d="M9 18V5l11-2v13M9 18a3 3 0 1 1-6 0 3 3 0 0 1 6 0Zm11-2a3 3 0 1 1-6 0 3 3 0 0 1 6 0Z" />,
  xhs: <path d="M4 5.5C4 4.7 4.7 4 5.5 4H11v16H5.5c-.8 0-1.5-.7-1.5-1.5zM13 4h5.5c.8 0 1.5.7 1.5 1.5v13c0 .8-.7 1.5-1.5 1.5H13z" />,
  bili: (
    <>
      <rect x="3" y="6" width="18" height="13" rx="2.5" />
      <path d="m8 3 3 3m5-3-3 3M9.5 11.5v2.5m5-2.5v2.5" />
    </>
  ),
  channels: (
    <>
      <rect x="3" y="6" width="13" height="12" rx="2.5" />
      <path d="m16 10 5-3v10l-5-3" />
    </>
  ),
  mp: (
    <>
      <rect x="4" y="3.5" width="16" height="17" rx="2" />
      <path d="M8 8h8M8 12h8M8 16h5" />
    </>
  ),
  youtube: (
    <>
      <rect x="3" y="5.5" width="18" height="13" rx="3" />
      <path d="m10.5 9.5 4 2.5-4 2.5z" />
    </>
  ),
  tiktok: <path d="M14 3v11.5a3.5 3.5 0 1 1-3.5-3.5M14 3c.5 2.6 2.4 4.4 5 4.6" />,
  instagram: (
    <>
      <rect x="3.5" y="3.5" width="17" height="17" rx="5" />
      <circle cx="12" cy="12" r="4" />
      <circle cx="17.2" cy="6.8" r=".6" />
    </>
  ),
}

/**
 * A stand-in cover for a size not made yet: the canvas in a soft tint with its
 * size in the middle and a dashed frame, so the scenes still show where a
 * cover sits and how it is cropped.
 */
export function placeholderCover(width: number, height: number): string {
  const k = 600 / Math.max(width, height)
  const w = Math.round(width * k)
  const h = Math.round(height * k)
  const m = Math.round(Math.min(w, h) * 0.06)
  const f = Math.max(14, Math.round(Math.min(w, h) * 0.09))
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" width="${w}" height="${h}" viewBox="0 0 ${w} ${h}">
<defs><linearGradient id="g" x1="0" y1="0" x2="1" y2="1"><stop offset="0" stop-color="#e5533b"/><stop offset="1" stop-color="#a02f1b"/></linearGradient></defs>
<rect width="${w}" height="${h}" fill="url(#g)"/>
<rect x="${m}" y="${m}" width="${w - 2 * m}" height="${h - 2 * m}" fill="none" stroke="#fff" stroke-opacity=".55" stroke-width="2" stroke-dasharray="8 6" rx="6"/>
<text x="50%" y="50%" fill="#fff" font-family="-apple-system, PingFang SC, sans-serif" font-size="${f}" font-weight="700" text-anchor="middle">你的封面</text>
<text x="50%" y="50%" dy="${Math.round(f * 1.25)}" fill="#fff" fill-opacity=".8" font-family="-apple-system, sans-serif" font-size="${Math.round(f * 0.6)}" text-anchor="middle">${width} × ${height}</text>
</svg>`
  return `data:image/svg+xml;charset=utf-8,${encodeURIComponent(svg)}`
}
