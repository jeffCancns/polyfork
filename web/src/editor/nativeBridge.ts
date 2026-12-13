import { useEffect, useRef } from 'react'
import type { Document, Layer } from '../types'

/**
 * The editor's bridge to the native Mac app.
 *
 * In the Mac app the editor page shows only the canvas: the toolbar and the
 * layer panel are native. The page tells the app what they show (`state`,
 * sent whenever it changes) and the app asks the page to act through
 * `window.polyforkEditor.call(action, args)`, which resolves with the
 * handler's answer. In a browser or the Electron app none of this exists and
 * the page draws its own chrome.
 */

interface MessageHandler {
  postMessage(message: unknown): void
}

declare global {
  interface Window {
    webkit?: { messageHandlers?: Record<string, MessageHandler | undefined> }
    polyforkEditor?: { call(action: string, args?: unknown): Promise<unknown> }
  }
}

/** The app's message handler, when the page runs inside the Mac app. */
function nativeHandler(): MessageHandler | undefined {
  if (typeof document === 'undefined') return undefined
  const root = document.documentElement.classList
  if (!root.contains('native-mac') && !root.contains('native-ios')) return undefined
  return window.webkit?.messageHandlers?.polyforkEditor
}

/** Which native app hosts the page, if any: their chrome differs (iOS has no native crop sheet yet). */
export function nativePlatform(): 'mac' | 'ios' | null {
  if (!nativeHandler()) return null
  return document.documentElement.classList.contains('native-ios') ? 'ios' : 'mac'
}

/**
 * A message besides the state, for what is too big to resend with every
 * change (the board thumbnails). Does nothing outside the Mac app.
 */
export function postNativeMessage(message: { kind: string } & Record<string, unknown>) {
  nativeHandler()?.postMessage(JSON.stringify(message))
}

/** True when the native Mac app draws the editor's toolbar and layer panel. */
export function hasNativeEditorChrome(): boolean {
  return nativeHandler() !== undefined
}

/** A layer row's small picture, described so the app can draw it. */
export type NativeThumb =
  | { kind: 'background'; color?: string; image?: string }
  | { kind: 'image'; url: string }
  | { kind: 'text'; char: string; color: string; background?: string }
  | { kind: 'shape'; shape: 'rect' | 'ellipse' | 'triangle'; fill: string; rounded: boolean }
  | { kind: 'line'; color: string; dashed: boolean; arrow: 'none' | 'end' | 'both' }
  | { kind: 'group' }

export interface NativeLayerRow {
  id: string
  name: string
  type: string
  visible: boolean
  locked: boolean
  /** The row's second line: what kind of layer, and whether it is locked or hidden. */
  subtitle: string
  /** A longer summary for the tooltip: the text, the image's name, the fill. */
  preview: string
  thumb: NativeThumb
}

export interface NativeEditorState {
  projectID: string
  /** The board on show, as the copied polyfork:// link names it. */
  board: string
  name: string
  isTemplate: boolean
  /** A template opened for viewing: browsing only, no edits. */
  viewOnly: boolean
  /** The canvas is up and the document loaded. */
  ready: boolean
  saveState: string
  canUndo: boolean
  canRedo: boolean
  /** Percent. */
  zoom: number
  selected: string[]
  rows: NativeLayerRow[]
  libraryOpen: boolean
  paletteOpen: boolean
  exportOpen: boolean
  /** 使用此模板 is copying the template. */
  starting: boolean
  /** Which right-hand panel is up: the native properties, or the web's AI comments. */
  rightPanel: 'properties' | 'comments'
  /** Boards in the work: more than one offers exporting them all. */
  boardCount: number
  /** Every board in order, for the native board strip (thumbnails come separately). */
  boards: { id: string; name: string }[]
  /** The native selection comment box's anchor (stage px, plus the stage's page offset), or null to hide it. */
  commentFrame: { left: number; top: number; right: number; bottom: number; width: number; height: number; stageX: number; stageY: number } | null
  /** A template on view with nothing selected: where its cover came from, or null. */
  cover: { source?: string; author?: string; likes?: number; link?: string; note?: string; tags?: string[] } | null
  /** Pictures are being dragged over the canvas. */
  dropping: boolean
  /** The shortcut sheet is up. */
  help: boolean
  /** The platform preview is up. */
  platformPreview: boolean
  /** The platform id this work is previewed on (remembered per work, else guessed from the size). */
  platform: string
  /** The picture the native crop sheet is open for (its current crop in natural px), or null. */
  crop: { id: string; url: string; crop: { x: number; y: number; width: number; height: number } | null; canvasRatio: number } | null
  /** The open drawer: library (insert), replace, background, palette, or none. */
  drawer: 'library' | 'replace' | 'background' | 'palette' | null
  /** The AI edit conversation (useEditComments), for the native AI panel. */
  ai: {
    comments: unknown[]
    providers: unknown[]
    provider: string
    error: string
    loaded: boolean
    sending: boolean
    cancelling: boolean
    running: boolean
    available: boolean
    target: string
  }
  /** The board's canvas settings, for the properties panel. */
  canvas: Document['canvas']
  /** Every selected layer in full, back to front. */
  selection: Layer[]
}

export type NativeHandlers = Record<string, (args: any) => unknown>

/**
 * Hands the app the editor's state and answers its calls. Returns whether the
 * app draws the chrome (decided once, when the page starts).
 */
export function useNativeEditorBridge(state: NativeEditorState | null, handlers: NativeHandlers): boolean {
  const native = useRef(hasNativeEditorChrome()).current
  const handlersRef = useRef(handlers)
  handlersRef.current = handlers

  useEffect(() => {
    if (!native) return
    window.polyforkEditor = {
      call: async (action, args) => {
        const handler = handlersRef.current[action]
        if (!handler) throw new Error(`unknown editor action ${action}`)
        return (await handler(args)) ?? null
      },
    }
    return () => {
      delete window.polyforkEditor
    }
  }, [native])

  // Changes in one burst go as one message, and only when something changed.
  // A timer rather than an animation frame: frames stop while the window is
  // hidden, and the app's toolbar must still follow.
  const sent = useRef('')
  const json = native && state ? JSON.stringify(state) : ''
  useEffect(() => {
    if (!json || json === sent.current) return
    const timer = window.setTimeout(() => {
      sent.current = json
      nativeHandler()?.postMessage(json)
    }, 16)
    return () => window.clearTimeout(timer)
  }, [json])

  return native
}
