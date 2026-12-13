import assert from 'node:assert/strict'
import { test } from 'node:test'

async function load(entry) {
  try {
    const { build } = await import('esbuild')
    const { outputFiles } = await build({ entryPoints: [entry], bundle: true, write: false, platform: 'node', format: 'esm' })
    return import(`data:text/javascript;base64,${Buffer.from(outputFiles[0].text).toString('base64')}`)
  } catch {
    return import(new URL(`../${entry}`, import.meta.url))
  }
}

const {
  DOUBLE_TAP_MS,
  DOUBLE_TAP_PX,
  LONG_PRESS_PX,
  TouchTracker,
  isDoubleTap,
  pinchStep,
} = await load('src/editor/touch.ts')

const approx = (actual, expected, eps = 1e-6) => {
  assert.ok(Math.abs(actual - expected) <= eps, `expected ${actual} to be within ${eps} of ${expected}`)
}

test('pinchStep zooms around midpoint, pans with midpoint movement, and respects zoom limits', () => {
  // Pure 2x zoom around stage point (120, 80) keeps board point (100, 50) fixed on screen.
  const start = { z: 1, tx: 20, ty: 30 }
  const zoomed = pinchStep(start, { x: 120, y: 80 }, 100, { x: 120, y: 80 }, 200, 0.1, 4)
  approx(zoomed.z, 2)
  approx(100 * zoomed.z + zoomed.tx, 120)
  approx(50 * zoomed.z + zoomed.ty, 80)

  // Simultaneous zoom + pan keeps the board point under prevMid glued to the new mid.
  const moved = pinchStep(zoomed, { x: 120, y: 80 }, 200, { x: 150, y: 95 }, 300, 0.1, 4)
  approx(moved.z, 3)
  approx(100 * moved.z + moved.tx, 150)
  approx(50 * moved.z + moved.ty, 95)

  // Clamping at maxZoom still tracks midpoint panning and immediately responds to pinching back in.
  const clamped = pinchStep(moved, { x: 150, y: 95 }, 300, { x: 170, y: 105 }, 900, 0.1, 4)
  approx(clamped.z, 4)
  approx(100 * clamped.z + clamped.tx, 170)
  approx(50 * clamped.z + clamped.ty, 105)
  const back = pinchStep(clamped, { x: 170, y: 105 }, 900, { x: 170, y: 105 }, 450, 0.1, 4)
  approx(back.z, 2)

  // Clamping at minZoom and degenerate sub-pixel finger spacing never produce NaN.
  const minClamped = pinchStep(start, { x: 50, y: 50 }, 100, { x: 60, y: 70 }, 1, 0.1, 4)
  approx(minClamped.z, 0.1)
  const degenerate = pinchStep(start, { x: 50, y: 50 }, 0, { x: 65, y: 75 }, 0, 0.1, 4)
  assert.deepEqual(degenerate, { z: 1, tx: 35, ty: 55 })
})

test('TouchTracker hands off from single touch to pinch and ignores remaining fingers until all lift', () => {
  const tracker = new TouchTracker()
  assert.deepEqual(tracker.down(1, { x: 100, y: 100 }), { kind: 'startSingle' })
  // First finger moves before second finger lands; pinch starts from its latest position.
  assert.deepEqual(
    tracker.move(1, { x: 120, y: 100 }, { z: 1, tx: 0, ty: 0 }, 0.1, 4),
    { kind: 'moveSingle', cancelLongPress: true },
  )
  assert.deepEqual(tracker.down(2, { x: 220, y: 100 }), { kind: 'startPinch' })

  // Sequential per-finger moves compose so both fingers stay anchored on the board.
  let view = { z: 1, tx: 0, ty: 0 }
  const step1 = tracker.move(1, { x: 70, y: 100 }, view, 0.1, 4)
  assert.equal(step1.kind, 'pinch')
  view = step1.view
  const step2 = tracker.move(2, { x: 270, y: 100 }, view, 0.1, 4)
  assert.equal(step2.kind, 'pinch')
  view = step2.view
  approx(view.z, 2)
  approx(120 * view.z + view.tx, 70)
  approx(220 * view.z + view.tx, 270)

  // A third finger is tracked for lift accounting without disturbing the active pinch pair.
  assert.deepEqual(tracker.down(3, { x: 10, y: 10 }), { kind: 'ignore' })
  assert.deepEqual(tracker.move(3, { x: 50, y: 50 }, view, 0.1, 4), { kind: 'ignore' })
  assert.deepEqual(tracker.up(3, false), { kind: 'ignore' })

  // Lifting either pinch finger ends pinch; the remaining finger stays inert until all are up.
  assert.deepEqual(tracker.up(2, false), { kind: 'endPinch' })
  assert.equal(tracker.mode.kind, 'suppressed')
  assert.deepEqual(tracker.move(1, { x: 300, y: 300 }, view, 0.1, 4), { kind: 'ignore' })
  assert.deepEqual(tracker.down(4, { x: 10, y: 10 }), { kind: 'ignore' })
  assert.deepEqual(tracker.up(4, false), { kind: 'ignore' })
  assert.equal(tracker.mode.kind, 'suppressed')
  assert.deepEqual(tracker.up(1, false), { kind: 'ignore' })
  assert.equal(tracker.mode.kind, 'idle')

  // Once every finger is up, a fresh touch works again.
  assert.deepEqual(tracker.down(5, { x: 40, y: 40 }), { kind: 'startSingle' })
})

test('long press tolerates jitter up to LONG_PRESS_PX, cancels past it, and suppresses lift', () => {
  const tracker = new TouchTracker()
  const view = { z: 1, tx: 0, ty: 0 }

  tracker.down(1, { x: 100, y: 100 })
  assert.deepEqual(
    tracker.move(1, { x: 100 + LONG_PRESS_PX, y: 100 }, view, 0.1, 4),
    { kind: 'moveSingle', cancelLongPress: false },
  )
  assert.equal(tracker.triggerLongPress(1), true)
  assert.equal(tracker.mode.kind, 'suppressed')
  assert.deepEqual(tracker.move(1, { x: 150, y: 150 }, view, 0.1, 4), { kind: 'ignore' })
  assert.deepEqual(tracker.up(1, false), { kind: 'ignore' })
  assert.equal(tracker.mode.kind, 'idle')

  // Moving past LONG_PRESS_PX cancels long press exactly once and blocks triggerLongPress.
  tracker.down(2, { x: 100, y: 100 })
  assert.deepEqual(
    tracker.move(2, { x: 100 + LONG_PRESS_PX + 1, y: 100 }, view, 0.1, 4),
    { kind: 'moveSingle', cancelLongPress: true },
  )
  assert.deepEqual(
    tracker.move(2, { x: 130, y: 100 }, view, 0.1, 4),
    { kind: 'moveSingle', cancelLongPress: false },
  )
  assert.equal(tracker.triggerLongPress(2), false)
  assert.deepEqual(tracker.up(2, false), { kind: 'endSingle' })

  // A pointercancel aborts single touch and clears pending tap state.
  tracker.down(3, { x: 50, y: 50 })
  assert.deepEqual(tracker.up(3, true), { kind: 'cancelSingle' })
  assert.equal(tracker.triggerLongPress(3), false)
})

test('double-tap requires the same layer within DOUBLE_TAP_MS and DOUBLE_TAP_PX', () => {
  const base = { id: 'title', x: 50, y: 50, time: 1000 }
  assert.equal(isDoubleTap(base, { id: 'title', x: 50 + DOUBLE_TAP_PX, y: 50, time: 1000 + DOUBLE_TAP_MS }), true)
  assert.equal(isDoubleTap(base, { id: 'title', x: 50 + DOUBLE_TAP_PX + 1, y: 50, time: 1100 }), false)
  assert.equal(isDoubleTap(base, { id: 'title', x: 50, y: 50, time: 1000 + DOUBLE_TAP_MS + 1 }), false)
  assert.equal(isDoubleTap(base, { id: 'other', x: 50, y: 50, time: 1100 }), false)

  const tracker = new TouchTracker()
  assert.equal(tracker.recordTap('title', { x: 50, y: 50 }, 1000), false)
  assert.equal(tracker.recordTap('title', { x: 60, y: 55 }, 1200), true)
  // A third rapid tap starts a new pair rather than firing double-tap twice.
  assert.equal(tracker.recordTap('title', { x: 60, y: 55 }, 1300), false)

  // Tapping empty space or starting a pinch breaks any pending tap pair.
  assert.equal(tracker.recordTap(null, { x: 10, y: 10 }, 1350), false)
  assert.equal(tracker.recordTap('title', { x: 60, y: 55 }, 1400), false)
  tracker.down(1, { x: 60, y: 55 })
  tracker.down(2, { x: 160, y: 55 })
  tracker.up(1, false)
  tracker.up(2, false)
  assert.equal(tracker.recordTap('title', { x: 60, y: 55 }, 1500), false)
})
