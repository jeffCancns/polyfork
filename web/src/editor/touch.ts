/**
 * Pure touch gesture tracking for the canvas editor: two-finger pinch/pan
 * geometry, long-press movement bounds, and double-tap matching.
 *
 * Kept free of DOM types so every transition can be exercised directly in
 * unit tests without a browser.
 */

export const LONG_PRESS_MS = 500
export const LONG_PRESS_PX = 8
export const DOUBLE_TAP_MS = 300
export const DOUBLE_TAP_PX = 20

/** Below 1 px the ratio between frames is numerically noisy; pan without zooming. */
const MIN_PINCH_DIST = 1

export interface TouchPoint {
  x: number
  y: number
}

export interface ViewTransform {
  z: number
  tx: number
  ty: number
}

export interface TapRecord {
  id: string
  x: number
  y: number
  time: number
}

export type TouchMode =
  | { kind: 'idle' }
  | { kind: 'single'; id: number; start: TouchPoint; movedPastHold: boolean }
  | { kind: 'pinch'; ids: readonly [number, number]; mid: TouchPoint; dist: number }
  | { kind: 'suppressed' }

export type TouchDownAction =
  | { kind: 'startSingle' }
  | { kind: 'startPinch' }
  | { kind: 'ignore' }

export type TouchMoveAction =
  | { kind: 'moveSingle'; cancelLongPress: boolean }
  | { kind: 'pinch'; view: ViewTransform }
  | { kind: 'ignore' }

export type TouchUpAction =
  | { kind: 'endSingle' }
  | { kind: 'cancelSingle' }
  | { kind: 'endPinch' }
  | { kind: 'ignore' }

export function midpoint(a: TouchPoint, b: TouchPoint): TouchPoint {
  return { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 }
}

export function distance(a: TouchPoint, b: TouchPoint): number {
  return Math.hypot(b.x - a.x, b.y - a.y)
}

export function withinMoveLimit(a: TouchPoint, b: TouchPoint, limitPx: number): boolean {
  return distance(a, b) <= limitPx
}

/**
 * Applies one incremental pinch/pan step in stage pixels: the board point
 * under `prevMid` moves to `mid` while zoom scales by `dist / prevDist`,
 * clamped to `[minZoom, maxZoom]`. Using incremental deltas keeps pinch-back
 * responsive right after hitting a zoom limit instead of feeling stuck.
 */
export function pinchStep(
  view: ViewTransform,
  prevMid: TouchPoint,
  prevDist: number,
  mid: TouchPoint,
  dist: number,
  minZoom: number,
  maxZoom: number,
): ViewTransform {
  const scale = prevDist >= MIN_PINCH_DIST && dist >= MIN_PINCH_DIST ? dist / prevDist : 1
  const nextZ = Math.min(maxZoom, Math.max(minZoom, view.z * scale))
  const bx = (prevMid.x - view.tx) / view.z
  const by = (prevMid.y - view.ty) / view.z
  return {
    z: nextZ,
    tx: mid.x - bx * nextZ,
    ty: mid.y - by * nextZ,
  }
}

export function isDoubleTap(
  prev: TapRecord | null,
  next: TapRecord,
  maxMs = DOUBLE_TAP_MS,
  maxPx = DOUBLE_TAP_PX,
): boolean {
  if (!prev || prev.id !== next.id) return false
  const dt = next.time - prev.time
  return dt >= 0 && dt <= maxMs && distance(prev, next) <= maxPx
}

/**
 * Tracks active touch pointers so multi-touch takes over cleanly from a
 * single-finger drag, and any finger remaining after a pinch or long press
 * stays inert until every finger has lifted.
 */
export class TouchTracker {
  private active = new Map<number, TouchPoint>()
  private current: TouchMode = { kind: 'idle' }
  private lastTap: TapRecord | null = null

  get mode(): TouchMode {
    return this.current
  }

  get activeCount(): number {
    return this.active.size
  }

  down(id: number, p: TouchPoint): TouchDownAction {
    this.active.set(id, p)
    const cur = this.current
    switch (cur.kind) {
      case 'idle':
        this.current = { kind: 'single', id, start: p, movedPastHold: false }
        return { kind: 'startSingle' }
      case 'single': {
        if (id === cur.id) return { kind: 'ignore' }
        const first = this.active.get(cur.id)
        if (!first) {
          this.current = { kind: 'single', id, start: p, movedPastHold: false }
          return { kind: 'startSingle' }
        }
        this.current = {
          kind: 'pinch',
          ids: [cur.id, id],
          mid: midpoint(first, p),
          dist: distance(first, p),
        }
        this.lastTap = null
        return { kind: 'startPinch' }
      }
      case 'pinch':
      case 'suppressed':
        return { kind: 'ignore' }
      default: {
        const _exhaustive: never = cur
        return _exhaustive
      }
    }
  }

  move(id: number, p: TouchPoint, view: ViewTransform, minZoom: number, maxZoom: number): TouchMoveAction {
    if (!this.active.has(id)) return { kind: 'ignore' }
    this.active.set(id, p)
    const cur = this.current
    switch (cur.kind) {
      case 'idle':
      case 'suppressed':
        return { kind: 'ignore' }
      case 'single': {
        if (id !== cur.id) return { kind: 'ignore' }
        if (!cur.movedPastHold && !withinMoveLimit(cur.start, p, LONG_PRESS_PX)) {
          this.current = { ...cur, movedPastHold: true }
          return { kind: 'moveSingle', cancelLongPress: true }
        }
        return { kind: 'moveSingle', cancelLongPress: false }
      }
      case 'pinch': {
        const [idA, idB] = cur.ids
        if (id !== idA && id !== idB) return { kind: 'ignore' }
        const a = this.active.get(idA)
        const b = this.active.get(idB)
        if (!a || !b) return { kind: 'ignore' }
        const mid = midpoint(a, b)
        const dist = distance(a, b)
        const next = pinchStep(view, cur.mid, cur.dist, mid, dist, minZoom, maxZoom)
        this.current = { kind: 'pinch', ids: cur.ids, mid, dist }
        return { kind: 'pinch', view: next }
      }
      default: {
        const _exhaustive: never = cur
        return _exhaustive
      }
    }
  }

  up(id: number, canceled: boolean): TouchUpAction {
    if (!this.active.delete(id)) return { kind: 'ignore' }
    const cur = this.current
    switch (cur.kind) {
      case 'idle':
        return { kind: 'ignore' }
      case 'single': {
        this.current = this.active.size ? { kind: 'suppressed' } : { kind: 'idle' }
        if (canceled) {
          this.lastTap = null
          return { kind: 'cancelSingle' }
        }
        return { kind: 'endSingle' }
      }
      case 'pinch': {
        if (id === cur.ids[0] || id === cur.ids[1]) {
          // Lifting a pinch finger ends the gesture; any remaining finger stays inert until all are up.
          this.current = this.active.size ? { kind: 'suppressed' } : { kind: 'idle' }
          return { kind: 'endPinch' }
        }
        return { kind: 'ignore' }
      }
      case 'suppressed': {
        if (this.active.size === 0) this.current = { kind: 'idle' }
        return { kind: 'ignore' }
      }
      default: {
        const _exhaustive: never = cur
        return _exhaustive
      }
    }
  }

  /** Transitions a still single touch into suppressed mode when a long press fires. */
  triggerLongPress(id: number): boolean {
    if (this.current.kind !== 'single' || this.current.id !== id || this.current.movedPastHold) return false
    this.current = { kind: 'suppressed' }
    this.lastTap = null
    return true
  }

  /** Records a completed tap and returns true when it forms a double-tap on `layerId`. */
  recordTap(layerId: string | null, p: TouchPoint, now: number): boolean {
    if (!layerId) {
      this.lastTap = null
      return false
    }
    const next: TapRecord = { id: layerId, x: p.x, y: p.y, time: now }
    if (isDoubleTap(this.lastTap, next)) {
      this.lastTap = null
      return true
    }
    this.lastTap = next
    return false
  }

  clearTap() {
    this.lastTap = null
  }

  reset() {
    this.active.clear()
    this.current = { kind: 'idle' }
    this.lastTap = null
  }
}
