export type Segment = { name: string; color: string; tokens: number; kind: string }
export type Reading = {
  segments: Segment[]
  used: number
  max: number
  percent: number
  // The main loop's model as /model names it (`Opus 5.5`), and the effort the
  // settings give it, before a request has said what was actually sent.
  model: string
  setting: string | null
}
// The effort the main loop's latest request carried; null where it sent none.
export type Step = { effort: string | number | null }

declare module 'claude-code' {
  interface PluginState {
    'context-bar': { isShown: boolean; reading: Shaped<Reading | null>; step: Shaped<Step | null> }
  }
}
