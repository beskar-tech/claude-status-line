/** `handsoff`: the turn ended but Claude said nothing is needed from the person yet. */
export type Phase = 'idle' | 'working' | 'done' | 'handsoff' | 'interrupted' | 'error'

export type Activity = {
  phase: Phase
  /** What is happening now, e.g. "Running: npm test", or the end-of-turn summary. */
  detail: string
  /** Tool calls in the current or last turn (subagents' included). */
  steps: number
  /** Seconds the last turn took; 0 while one runs. */
  seconds: number
}

declare module 'claude-code' {
  interface PluginState {
    'now-band': {
      prompt: string | null
      activity: Activity
      /** One line on what the session is working on, refreshed after each turn. */
      tldr: string | null
      /** The last few prompts typed, newest last, for the tldr. */
      recent: string[]
      /** Descriptions of the sub-agents running now. */
      agents: string[]
    }
  }
}
