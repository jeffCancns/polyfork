import type { CanvasPreset } from '../api'

import { tr } from '../i18n'
/**
 * Canvas sizes offered when creating a project. Keys match the server's
 * `canvasPresets` exactly so an AI can say `setCanvasSize({preset:"xhs-3-4"})`
 * and get the same numbers a human gets from the picker.
 */
export const presets: CanvasPreset[] = [
  { key: 'xhs-3-4', name: tr('小红书封面 3:4'), width: 1242, height: 1656 },
  { key: 'xhs-1-1', name: tr('小红书方图 1:1'), width: 1080, height: 1080 },
  { key: 'xhs-4-3', name: tr('小红书宽图 4:3'), width: 1440, height: 1080 },
  { key: 'bili-16-9', name: tr('B站封面 16:9'), width: 1920, height: 1080 },
  { key: 'wx-9-16', name: tr('视频号竖屏 9:16'), width: 1080, height: 1920 },
  { key: 'mp-900-383', name: tr('公众号头图 900:383'), width: 900, height: 383 },
  { key: 'douyin-3-4', name: tr('抖音封面 3:4'), width: 1080, height: 1440 },
  { key: 'yt-16-9', name: tr('YouTube 缩略图 16:9'), width: 1280, height: 720 },
  { key: 'tiktok-9-16', name: tr('TikTok 封面 9:16'), width: 1080, height: 1920 },
  { key: 'ig-reels-9-16', name: 'Instagram Reels 9:16', width: 1080, height: 1920 },
  { key: 'ig-4-5', name: tr('Instagram 帖子 4:5'), width: 1080, height: 1350 },
]

export function preset(key: string): CanvasPreset | undefined {
  return presets.find((p) => p.key === key)
}
