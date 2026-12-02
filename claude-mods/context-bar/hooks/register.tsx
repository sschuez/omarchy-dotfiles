import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'

import type { Reading, Segment, Step } from '../types'

// /context-bar: the context window as one stacked bar above the prompt, a
// colour per category as /context draws them, and a legend under it. The
// bar's row ends with the model and its effort. Whether it's shown is kept
// in $.store, so it stays on across sessions.

const isShown = atom({ plugin: 'context-bar', key: 'isShown' } as const, false)
const reading = atom({ plugin: 'context-bar', key: 'reading' } as const, null, {
  shape: 'reading-2',
})
const step = atom({ plugin: 'context-bar', key: 'step' } as const, null, { shape: 'step-1' })

const SHOWN_KEY = 'isShown'

// A thin gauge: what's in use as a heavy line in its category's colour, the
// compaction buffer dashed, free space a faint line.
const glyph = (kind: string) => (kind === 'free' ? '─' : kind === 'buffer' ? '╍' : '━')
const tint = (s: Segment) => (s.kind === 'free' ? 'subtle' : s.kind === 'buffer' ? 'warning' : s.color)

// The percentage turns from green to yellow to red as the window fills.
const level = (percent: number) => (percent < 60 ? 'success' : percent < 85 ? 'warning' : 'error')

const LEAD = '◆ context  '
const BAR_MAX = 72
// Below this many cells the bar keeps the room and the model steps aside.
const BAR_MIN_WITH_MODEL = 16

// Effort as five pips, one lit per level: •••·· for high. Text glyphs, so
// they sit on the line the letters do; block elements (▁▂▃) hang low.
const LEVELS = ['low', 'medium', 'high', 'xhigh', 'max'] as const
const LIT = '•'
const UNLIT = '·'
const asLevel = (value: unknown) =>
  LEVELS.find(level => level === value)

const isRecord = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null

// `claude-opus-5-5` → `Opus 5.5`, for a model the engine has no name for.
const pretty = (id: string) => {
  const m = /^claude-([a-z]+)-(\d+)(?:-(\d{1,2}))?(?:-\d{8})?(\[1m\])?$/i.exec(id)
  if (!m?.[1]) return id
  const family = m[1].charAt(0).toUpperCase() + m[1].slice(1)
  return `${family} ${m[2]}${m[3] ? `.${m[3]}` : ''}${m[4] ? ' 1M' : ''}`
}

// The effort the session is set to for `model`, before a request has said:
// CLAUDE_CODE_EFFORT_LEVEL, then the model's own setting, then the default.
async function configuredEffort($: EngineInterface, model: string) {
  const env = await $.env.get('CLAUDE_CODE_EFFORT_LEVEL')
  if (env === 'auto' || env === 'unset') return null
  const fromEnv = asLevel(env)
  if (fromEnv) return fromEnv
  const perModel = await $.settings.read({ key: 'modelSettings' })
  const own = isRecord(perModel) ? (perModel[model] ?? perModel[model.replace(/\[1m\]$/i, '')]) : undefined
  return (
    asLevel(isRecord(own) ? own.effortLevel : undefined) ??
    asLevel(await $.settings.read({ key: 'effortLevel' })) ??
    null
  )
}

const compact = (tokens: number) =>
  tokens >= 1_000_000
    ? `${(tokens / 1_000_000).toFixed(1)}M`
    : tokens >= 1000
      ? `${Math.round(tokens / 1000)}k`
      : `${tokens}`

// Splits `width` cells among the segments by their tokens (largest remainder),
// giving every non-empty segment at least one cell so small ones stay visible.
const cells = (segments: Segment[], width: number): number[] => {
  const total = segments.reduce((sum, s) => sum + s.tokens, 0) || 1
  const exact = segments.map(s => (s.tokens / total) * width)
  const out = exact.map(x => Math.max(1, Math.floor(x)))
  const byRest = exact
    .map((x, i) => ({ i, rest: x - Math.floor(x) }))
    .sort((a, b) => b.rest - a.rest)
  let left = width - out.reduce((a, b) => a + b, 0)
  for (let k = 0; left > 0 && byRest.length > 0; k = (k + 1) % byRest.length, left--) {
    const i = byRest[k]?.i ?? 0
    out[i] = (out[i] ?? 0) + 1
  }
  // Too many one-cell minimums: take the excess back from the widest.
  for (; left < 0; left++) {
    const widest = out.indexOf(Math.max(...out))
    out[widest] = (out[widest] ?? 1) - 1
  }
  return out
}

async function measure($: EngineInterface) {
  const usage = await $.session.usage({ breakdown: 'summary' })
  const breakdown = usage.context.breakdown
  if (!breakdown) return
  const setting = await configuredEffort($, breakdown.model).catch(() => null)
  // A setting that changed (/effort) is newer than what the last request sent.
  const before = await read($, reading)
  if (before !== null && before.setting !== setting) await update($, step, () => null)
  const next: Reading = {
    segments: breakdown.categories
      .filter(c => c.kind !== 'deferred' && c.tokens > 0)
      .map(c => ({ name: c.name, color: c.color, tokens: c.tokens, kind: c.kind })),
    used: breakdown.totalTokens,
    max: breakdown.rawMaxTokens,
    percent: breakdown.percentage,
    model: breakdown.modelLabel ?? pretty(breakdown.model),
    setting,
  }
  await update($, reading, () => next)
}

async function toggle($: EngineInterface) {
  const shown = !(await read($, isShown))
  await update($, isShown, () => shown)
  await $.store.set(SHOWN_KEY, shown)
  if (shown) await measure($)
  return shown
}

export const register: Register = on => {
  on('session.start', async ($, e, next) => {
    await $.command.register({
      name: 'context-bar',
      description: 'Show or hide the context window as a bar above the prompt',
    })
    await $.command.register({ name: 'cb', description: 'Short for /context-bar' })
    const stored = (await $.store.get(SHOWN_KEY)) === true
    await update($, isShown, () => stored)
    if (stored) await measure($)

    return next(e)
  })

  on('command.run', { command: 'context-bar' }, async $ => {
    const shown = await toggle($)

    return { text: shown ? 'Context bar on.' : 'Context bar off.' }
  })

  on('command.run', { command: 'cb' }, async $ => {
    const shown = await toggle($)

    return { text: shown ? 'Context bar on.' : 'Context bar off.' }
  })

  on('turn.complete', async ($, e, next) => {
    const result = await next(e)
    if (await read($, isShown)) await measure($)

    return result
  })

  // The refreshes below follow the bar during a turn and after /clear. A failed
  // refresh must never fail what it follows: the tool call, the compaction.
  on('tool.call', async ($, e, next) => {
    const result = await next(e)
    if (await read($, isShown)) await measure($).catch(() => undefined)

    return result
  }).catch(($, e, next) => next(e))

  on('session.compact', async ($, e, next) => {
    const result = await next(e)
    if (await read($, isShown)) await measure($).catch(() => undefined)

    return result
  }).catch(($, e, next) => next(e))

  // Each request of the main loop says the effort it actually carries, after
  // CLAUDE_CODE_EFFORT_LEVEL and any downgrade for the model.
  on('turn.step', async function* ($, e, next) {
    if (e.agentId === undefined) {
      try {
        const now = await read($, step)
        const effort = e.effort ?? null
        if ((await read($, isShown)) && now?.effort !== effort) {
          await update($, step, (): Step => ({ effort }))
        }
      } catch {
        // The meter is never worth a failed request.
      }
    }
    return yield* next(e)
  })

  // /model: the last request's effort was the old model's.
  on('classic.PostModelSwitch', async ($, e, next) => {
    const result = await next(e)
    await update($, step, () => null).catch(() => undefined)
    if (await read($, isShown)) await measure($).catch(() => undefined)

    return result
  }).catch(($, e, next) => next(e))

  // /effort and /config write the settings; show the new effort right away.
  on('classic.ConfigChange', async ($, e, next) => {
    const result = await next(e)
    if (await read($, isShown)) await measure($).catch(() => undefined)

    return result
  }).catch(($, e, next) => next(e))

  // /clear starts the conversation over without a session.start.
  on('classic.SessionStart', async ($, e, next) => {
    const result = await next(e)
    if (e.source === 'clear' && (await read($, isShown))) await measure($).catch(() => undefined)

    return result
  }).catch(($, e, next) => next(e))

  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const now = await read($, reading)
    if (e.props.hasSurvey || now === null || !(await read($, isShown))) {
      return next(e)
    }

    const { Box, Text } = $.ui.resolve(e)
    const tail = `  ${now.percent}%`
    const figures = `  ${compact(now.used)} / ${compact(now.max)}`
    // The model, then its effort as pips and a word: `Opus 5.5 ••••· xhigh`.
    const last = await read($, step)
    const effort = last !== null ? last.effort : now.setting
    const lit = LEVELS.findIndex(level => level === effort) + 1
    const engine = [
      { text: `   ${now.model}`, color: undefined, dim: false },
      ...(lit > 0
        ? [
            { text: ` ${LIT.repeat(lit)}`, color: 'claude', dim: false },
            { text: UNLIT.repeat(LEVELS.length - lit), color: 'subtle', dim: true },
          ]
        : []),
      ...(effort === null ? [] : [{ text: ` ${effort}`, color: undefined, dim: true }]),
    ].filter(piece => piece.text !== '')
    const engineWidth = engine.reduce((sum, piece) => sum + piece.text.length, 0)
    const spare = e.props.bodyColumns - LEAD.length - tail.length - figures.length
    const hasEngine = spare - engineWidth >= BAR_MIN_WITH_MODEL
    const room = spare - (hasEngine ? engineWidth : 0)
    const width = Math.max(10, Math.min(BAR_MAX, room))
    const widths = cells(now.segments, width)
    const used = now.segments.filter(s => s.kind === 'used').sort((a, b) => b.tokens - a.tokens)
    const rest = now.segments.filter(s => s.kind !== 'used')
    const pad = ' '.repeat(LEAD.length)

    return (
      <Box flexDirection="column">
        <Box>
          <Text color="claude" bold>
            ◆
          </Text>
          <Text dimColor> context  </Text>
          {now.segments.map((s, i) => (
            <Text color={tint(s)} dimColor={s.kind !== 'used'}>
              {glyph(s.kind).repeat(widths[i] ?? 0)}
            </Text>
          ))}
          <Text color={level(now.percent)} bold>
            {tail}
          </Text>
          <Text dimColor>{figures}</Text>
          {(hasEngine ? engine : []).map(piece => (
            <Text color={piece.color} dimColor={piece.dim}>
              {piece.text}
            </Text>
          ))}
        </Box>
        <Text wrap="wrap">
          <Text>{pad}</Text>
          {used.map(s => (
            <Text>
              <Text color={s.color}>●</Text>
              <Text dimColor> {s.name} </Text>
              <Text>{compact(s.tokens)}</Text>
              <Text>{'   '}</Text>
            </Text>
          ))}
          {rest.map(s => (
            <Text dimColor>
              <Text color={tint(s)}>{glyph(s.kind)}</Text> {s.kind === 'free' ? 'free' : 'buffer'}{' '}
              {compact(s.tokens)}
              {'   '}
            </Text>
          ))}
        </Text>
      </Box>
    )
  })
}
