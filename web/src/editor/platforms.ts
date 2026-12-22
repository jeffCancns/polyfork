import type { CanvasPreset } from '../api'
import { presets } from './presets'

import { tr } from '../i18n'
/**
 * Where a cover ends up, and how that place shows it: the same catalogue as
 * the iPhone app's Platforms.swift, so both preview a cover the same way.
 */
export type SceneID = 'player' | 'profileGrid' | 'waterfall' | 'videoGrid' | 'videoFeed' | 'article'

export interface Platform {
  id: string
  name: string
  overseas: boolean
  presets: string[]
  scenes: SceneID[]
  tip: string
}

export const PLATFORMS: Platform[] = [
  { id: 'douyin', name: tr('抖音'), overseas: false, presets: ['douyin-3-4'], scenes: ['profileGrid'], tip: tr('封面在主页按 3:4 显示，左下角会盖上播放量，别把字放在底边。') },
  { id: 'xhs', name: tr('小红书'), overseas: false, presets: ['xhs-3-4', 'xhs-1-1', 'xhs-4-3'], scenes: ['waterfall'], tip: tr('发现页是两列小卡片，标题字要大到手机上一眼能读。') },
  { id: 'bili', name: tr('B站'), overseas: false, presets: ['bili-16-9'], scenes: ['videoGrid'], tip: tr('左下角会盖上播放量，右下角会盖上时长，别把字放在底边。') },
  { id: 'channels', name: tr('视频号'), overseas: false, presets: ['wx-9-16'], scenes: ['player'], tip: tr('右侧和底部会盖上按钮和文案，重点放在画面中上部。') },
  { id: 'mp', name: tr('公众号'), overseas: false, presets: ['mp-900-383'], scenes: ['article'], tip: tr('头图很扁，只放一个主体和一句短标题。') },
  { id: 'youtube', name: 'YouTube', overseas: true, presets: ['yt-16-9'], scenes: ['videoFeed'], tip: tr('右下角会盖上视频时长；缩略图在手机上很小，字要少而大。') },
  { id: 'tiktok', name: 'TikTok', overseas: true, presets: ['tiktok-9-16'], scenes: ['player', 'profileGrid'], tip: tr('主页网格只显示中间约 3:4 的部分，右侧按钮会盖住画面右边。') },
  { id: 'instagram', name: 'Instagram', overseas: true, presets: ['ig-reels-9-16', 'ig-4-5'], scenes: ['profileGrid', 'player'], tip: tr('主页网格统一裁成 3:4，Reels 上下会被裁掉一截。') },
]

export const SCENES: Record<SceneID, { title: string; aspect: number; overlays: boolean }> = {
  player: { title: tr('播放页'), aspect: 9 / 16, overlays: true },
  profileGrid: { title: tr('个人主页'), aspect: 3 / 4, overlays: true },
  waterfall: { title: tr('发现页'), aspect: 3 / 4, overlays: false },
  videoGrid: { title: tr('首页推荐'), aspect: 16 / 9, overlays: true },
  videoFeed: { title: tr('首页推荐'), aspect: 16 / 9, overlays: true },
  article: { title: tr('订阅消息'), aspect: 900 / 383, overlays: false },
}

export function platformNamed(id: string | null | undefined): Platform | undefined {
  return PLATFORMS.find((p) => p.id === id)
}

/** The platform a canvas was most likely made for, by its proportions. */
export function guessPlatform(width: number, height: number): Platform {
  const aspect = width / Math.max(height, 1)
  const match = (fits: (p: CanvasPreset) => boolean) =>
    PLATFORMS.find((platform) => presets.some((p) => platform.presets.includes(p.key) && fits(p)))
  // The exact size first: 抖音 and 小红书 covers are both 3:4, at different sizes.
  const exact = match((p) => p.width === width && p.height === height)
  if (exact) return exact
  if (Math.abs(aspect - 3 / 4) < 0.02) return platformNamed('xhs')!
  return match((p) => Math.abs(p.width / p.height - aspect) < 0.02)
    ?? platformNamed(aspect >= 1.2 ? 'youtube' : aspect <= 0.7 ? 'channels' : 'xhs')!
}

/** The shape a scene shows a cover in: 小红书's notes keep the cover's own
 * proportions from 3:4 to 4:3, every other scene has one fixed shape. */
export function sceneAspect(scene: SceneID, coverAspect: number): number {
  if (scene !== 'waterfall') return SCENES[scene].aspect
  return Math.min(Math.max(coverAspect, 3 / 4), 4 / 3)
}

/** Said when a scene crops a noticeable part of the canvas away; null when it fits. */
export function cropWarning(platform: Platform, scene: SceneID, width: number, height: number): string | null {
  const aspect = width / Math.max(height, 1)
  const target = sceneAspect(scene, aspect)
  if (Math.abs(aspect - target) / target <= 0.06) return null
  const lost = Math.round((1 - Math.min(aspect, target) / Math.max(aspect, target)) * 100)
  const edges = aspect > target ? tr('左右') : tr('上下')
  return tr('这张图的比例和{0}{1}不一样，{2}会被裁掉约 {3}%。', platform.name, SCENES[scene].title, edges, lost)
}
