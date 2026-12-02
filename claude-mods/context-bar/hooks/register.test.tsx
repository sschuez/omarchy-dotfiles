import { expect, mock, test } from 'claude-code/testing'

const BAND = {
  plugin: 'context-bar',
  component: 'AbovePrompt',
  props: {
    hasSurvey: false,
    isCollapsed: false,
    isWorking: false,
    maxRows: 10,
    bodyColumns: 100,
    scroll: { offset: 0, bodyRows: 10 },
  },
} as const

const category = (name: string, tokens: number, color: string, kind = 'used') => ({
  name,
  tokens,
  color,
  kind,
  isDeferred: kind === 'deferred',
})

const USAGE = {
  startedAt: 0,
  rateLimits: [],
  context: {
    breakdown: {
      categories: [
        category('System prompt', 4000, 'promptBorder'),
        category('Messages', 46000, 'permission'),
        category('MCP tools (deferred)', 9000, 'inactive', 'deferred'),
        category('Autocompact buffer', 33000, 'warning', 'buffer'),
        category('Free space', 117000, 'inactive', 'free'),
      ],
      totalTokens: 50000,
      maxTokens: 200000,
      rawMaxTokens: 200000,
      percentage: 25,
      model: 'claude-opus-5-5',
      modelLabel: 'Opus 5.5',
    },
  },
}

const SETTINGS = {
  effortLevel: 'medium',
  modelSettings: { 'claude-opus-5-5': { effortLevel: 'xhigh' } },
}

test('/context-bar toggles a stacked bar with a legend', async ($, on) => {
  const stored = new Map<string, unknown>()
  on('command.register', () => ({ value: { command: 'context-bar' } }))
  on('session.start', (_, e) => ({ cwd: e.cwd }))
  on('session.usage', () => ({ value: USAGE as never }))
  let settings: Record<string, unknown> = SETTINGS
  on('settings.read', () => ({ value: settings }))
  on('tool.call', () => ({ result: {} }))
  mock.env(on, {})
  on('store.get', (_, e) => ({ value: stored.get(e.key) }))
  on('store.set', (_, e) => {
    stored.set(e.key, e.value)
    return { value: undefined }
  })
  on('turn.step', async function* (_, e) {
    return { turnId: e.turnId, index: e.index, answer: '', toolUses: [], stopReason: null, usage: null }
  })

  await $.session.start({ cwd: '/', surface: 'terminal', isInteractive: true })

  let ui = await $.ui.mount({ ...BAND, surface: 'terminal' } as never)
  expect(await ui.find({ type: 'Text', text: /Messages/ })).toBe(undefined)
  await ui.unmount()

  expect((await $.command.run({ command: 'context-bar' } as never)).text).toBe('Context bar on.')

  ui = await $.ui.mount({ ...BAND, surface: 'terminal' } as never)
  expect((await ui.find({ type: 'Text', text: /25%/ }))?.text).toBe('  25%')
  expect(await ui.find({ type: 'Text', text: /Messages 46k/ })).toBeTruthy()
  // Deferred tool schemas sit outside the window, so they're left out.
  expect(await ui.find({ type: 'Text', text: /deferred/ })).toBe(undefined)
  // The model, and the effort its settings give it, end the bar's row.
  expect((await ui.find({ type: 'Text', text: /Opus/ }))?.text).toBe('   Opus 5.5')
  expect((await ui.find({ type: 'Text', text: /•/ }))?.text).toBe(' ••••')
  expect((await ui.find({ type: 'Text', text: /·/ }))?.text).toBe('·')
  expect((await ui.find({ type: 'Text', text: /xhigh/ }))?.text).toBe(' xhigh')
  await ui.unmount()

  // Too narrow for both: the bar keeps the room.
  ui = await $.ui.mount({
    ...BAND,
    props: { ...BAND.props, bodyColumns: 60 },
    surface: 'terminal',
  } as never)
  expect(await ui.find({ type: 'Text', text: /Opus/ })).toBe(undefined)
  await ui.unmount()

  // A request of the main loop says what it really sent, and that wins.
  const sent = $.turn.step({ turnId: 't', index: 0, model: 'claude-opus-5-5', effort: 'high', messageCount: 1 })
  for await (const _ of sent) {
  }
  ui = await $.ui.mount({ ...BAND, surface: 'terminal' } as never)
  expect((await ui.find({ type: 'Text', text: /•/ }))?.text).toBe(' •••')
  expect((await ui.find({ type: 'Text', text: /high/ }))?.text).toBe(' high')
  await ui.unmount()

  // /effort writes the settings: that is newer than the last request, and
  // shows at the next refresh, here a tool call's.
  settings = { modelSettings: { 'claude-opus-5-5': { effortLevel: 'low' } } }
  await $.tool.call({ tool: 'Bash', command: 'ls' } as never)
  ui = await $.ui.mount({ ...BAND, surface: 'terminal' } as never)
  expect((await ui.find({ type: 'Text', text: /•/ }))?.text).toBe(' •')
  expect((await ui.find({ type: 'Text', text: /·/ }))?.text).toBe('····')
  expect((await ui.find({ type: 'Text', text: /low/ }))?.text).toBe(' low')
  await ui.unmount()

  expect((await $.command.run({ command: 'cb' } as never)).text).toBe('Context bar off.')
  ui = await $.ui.mount({ ...BAND, surface: 'terminal' } as never)
  expect(await ui.find({ type: 'Text', text: /Messages/ })).toBe(undefined)
  await ui.unmount()
})
