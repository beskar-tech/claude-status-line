import { atom, read, update } from 'claude-code'
import type { EngineInterface, Register } from 'claude-code'

import type { Activity } from '../types'

// A grey band above the prompt with white text, two lines:
//   ❯ the last prompt you typed
//   ● what Claude is doing right now (or how the last turn ended)

const lastPrompt = atom({ plugin: 'now-band', key: 'prompt' } as const, null)
const activity = atom({ plugin: 'now-band', key: 'activity' } as const, {
  phase: 'idle',
  detail: '',
  steps: 0,
  seconds: 0,
} as Activity)

const tldr = atom({ plugin: 'now-band', key: 'tldr' } as const, null)
const recent = atom({ plugin: 'now-band', key: 'recent' } as const, [] as string[])
const agents = atom({ plugin: 'now-band', key: 'agents' } as const, [] as string[])

const TLDR_SYSTEM = [
  'You label a coding session so someone glancing back knows what is going on.',
  'You get the recent prompts (oldest first) and the assistant\'s last reply (its start and end).',
  'Short prompts like "yes" or "LGTM" mean the user approved the previous step.',
  'Answer with exactly three lines and nothing else:',
  'TLDR: at most 12 words, present tense, starting with "we are" or "we have", naming the overall task, not just the last step.',
  'NEEDS_USER: yes if the reply asks the user to decide, answer, approve, test or do something now; no if it says nothing is needed yet',
  '(for example it will report back when background work, sessions or agents finish).',
  'NEXT: at most 12 words. If NEEDS_USER is yes, what the user must do ("approve the revised plan");',
  'if no, what happens next without them ("Claude brings each revised plan as its session finishes").',
  'No quotes, no trailing periods.',
].join(' ')

// Wording that says the person has nothing to do yet: the quick guess made
// before the small model answers.
const HANDS_OFF =
  /\b(you don'?t need to do anything|nothing (is )?needed from you|no action (is )?needed|nothing for you to do|no need to do anything|i'?ll (bring|report|ping|come back|let you know|update you|get back)|will report back)\b/i

type Reading = { tldr: string; needsUser: boolean | null; next: string }

// The small model's three lines, as far as they can be read.
function parseReading(text: string): Reading {
  const field = (name: string) => {
    const m = text.match(new RegExp(`^\\s*${name}\\s*:\\s*(.+)$`, 'im'))
    return m?.[1] ? oneLine(m[1].replace(/^["']|["'.]+$/g, ''), 100) : ''
  }
  const needs = field('NEEDS_USER').toLowerCase()
  return {
    tldr: field('TLDR'),
    needsUser: needs.startsWith('y') ? true : needs.startsWith('n') ? false : null,
    next: field('NEXT'),
  }
}

// The first sentence of a reply, without markdown: the fallback tldr.
function firstSentence(text: string): string {
  const plain = text
    .replace(/```[\s\S]*?```/g, ' ')
    .replace(/[#*_`>|]/g, '')
    .replace(/\[([^\]]*)\]\([^)]*\)/g, '$1')
  const flat = oneLine(plain, 400)
  const m = flat.match(/^(.+?[.!?])(\s|$)/)
  return oneLine(m?.[1] ?? flat, 120)
}

const BG = '#4a4a4a'
const FG = '#ffffff'

function oneLine(text: string, max = 160): string {
  const flat = text.replace(/\s+/g, ' ').trim()
  return flat.length > max ? `${flat.slice(0, max - 1)}…` : flat
}

function base(path: unknown): string {
  return typeof path === 'string' ? path.split('/').filter(Boolean).pop() ?? path : ''
}

// A short, human summary of a tool call.
function describe(tool: string, args: Record<string, unknown>): string {
  const str = (k: string) => (typeof args[k] === 'string' ? (args[k] as string) : '')
  switch (tool) {
    case 'Bash':
      return `Running: ${oneLine(str('description') || str('command'), 90)}`
    case 'Read':
      return `Reading ${base(args.file_path)}`
    case 'Edit':
    case 'MultiEdit':
      return `Editing ${base(args.file_path)}`
    case 'Write':
      return `Writing ${base(args.file_path)}`
    case 'NotebookEdit':
      return `Editing notebook ${base(args.notebook_path)}`
    case 'Grep':
      return `Searching code for "${oneLine(str('pattern'), 50)}"`
    case 'Glob':
      return `Finding files ${oneLine(str('pattern'), 50)}`
    case 'Agent':
    case 'Task':
      return `Delegating: ${oneLine(str('description') || 'a subagent', 70)}`
    case 'WebFetch':
      return `Fetching ${oneLine(str('url'), 70)}`
    case 'WebSearch':
      return `Searching the web: ${oneLine(str('query'), 60)}`
    case 'Skill':
      return `Using skill ${str('skill')}`
    case 'TodoWrite':
      return 'Updating the task list'
    case 'AskUserQuestion':
      return 'Waiting for your answer'
    case 'ExitPlanMode':
      return 'Waiting for plan approval'
    default: {
      if (tool.startsWith('mcp__')) {
        const [, server, name] = tool.split('__')
        return `Using ${server}: ${name ?? ''}`.trim()
      }
      return `Using ${tool}`
    }
  }
}

export const register: Register = on => {
  let startedAt = 0

  on('prompt.submit', async ($, e, next) => {
    if (!e.isMeta && e.text.trim() !== '') {
      const text = oneLine(e.text)
      await update($, lastPrompt, () => text)
      await update($, recent, list => [...list, oneLine(e.text, 400)].slice(-6))
    }
    return next(e)
  })

  on('turn.start', async ($, e, next) => {
    // Only the main loop starts and ends "a turn"; subagents only add steps.
    if (e.agentId === undefined) {
      startedAt = await $.clock.now()
      await update($, activity, () => ({ phase: 'working', detail: 'Thinking…', steps: 0, seconds: 0 }))
    } else {
      await refreshAgents($)
    }
    return next(e)
  })

  on('tool.call', async ($, e, next) => {
    const args = e as unknown as Record<string, unknown>
    const what = describe(e.tool, args)
    const detail = e.agentId === undefined ? what : `Subagent · ${what}`
    await update($, activity, (a): Activity => ({ ...a, phase: 'working', detail, steps: a.steps + 1 }))
    const result = await next(e)
    if (e.agentId === undefined) {
      await update($, activity, a => (a.phase === 'working' ? { ...a, detail: 'Thinking…' } : a))
    }
    return result
  })

  on('turn.complete', async ($, e, next) => {
    const result = await next(e)
    if (e.agentId !== undefined) {
      // A sub-agent finished: recount, and leave the main turn's line alone.
      await refreshAgents($, e.agentId)
      return result
    }
    await refreshAgents($)
    const seconds = startedAt ? Math.max(0, Math.round(((await $.clock.now()) - startedAt) / 1000)) : 0
    const phase: Activity['phase'] = e.reason === 'answer' ? 'done' : e.reason === 'aborted' ? 'interrupted' : 'error'
    const ended =
      phase === 'done' ? 'Done, waiting for you' : phase === 'interrupted' ? 'Interrupted' : 'Stopped on an error'
    await update($, activity, a => ({ phase, detail: ended, steps: a.steps, seconds }))

    // The tldr and whether the person is needed: a quick guess now, then a
    // small model's reading, which runs after the turn is shown so it never
    // holds the turn up.
    const reply = typeof result.text === 'string' ? result.text : ''
    if (phase === 'done' && reply.trim() !== '') {
      const fallback = firstSentence(reply)
      await update($, tldr, t => t ?? fallback)
      if (HANDS_OFF.test(reply)) {
        await update($, activity, (a): Activity => ({ ...a, phase: 'handsoff', detail: 'Nothing needed from you right now' }))
      }
      const prompts = await read($, recent)
      const ask = [
        'Recent prompts:',
        ...prompts.map((p, i) => `${i + 1}. ${p}`),
        '',
        'The last reply:',
        reply.length > 2400 ? `${reply.slice(0, 1200)}\n[…]\n${reply.slice(-1200)}` : reply,
      ].join('\n')
      void $.model
        .complete({ model: 'haiku', system: TLDR_SYSTEM, prompt: ask, maxTokens: 120, timeoutMs: 20000 })
        .then(async r => {
          const reading = r.isAnswered ? parseReading(r.text) : { tldr: '', needsUser: null, next: '' }
          await update($, tldr, () => (reading.tldr !== '' ? reading.tldr : fallback))
          if (reading.needsUser === null) return
          // Only rewrite the line if no new turn has started since.
          await update($, activity, (a): Activity => {
            if (a.phase !== 'done' && a.phase !== 'handsoff') return a
            if (reading.needsUser) {
              return { ...a, phase: 'done', detail: reading.next ? `Waiting for you: ${reading.next}` : 'Done, waiting for you' }
            }
            return {
              ...a,
              phase: 'handsoff',
              detail: reading.next ? `Nothing needed from you right now · next: ${reading.next}` : 'Nothing needed from you right now',
            }
          })
        })
        .catch(() => update($, tldr, () => fallback))
    }
    return result
  })

  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const prompt = await read($, lastPrompt)
    const now = await read($, activity)
    const summary = await read($, tldr)
    if (e.props.hasSurvey || prompt === null) {
      return next(e)
    }

    const { Box, Text } = $.ui.resolve(e)
    const helpers = await read($, agents)
    const running = e.props.isWorking || now.phase === 'working'
    const background = !running && helpers.length > 0
    const subs = `${helpers.length} sub-agent${helpers.length === 1 ? '' : 's'}`
    const mark = running
      ? '●'
      : background || now.phase === 'handsoff'
        ? '◐'
        : now.phase === 'done'
          ? '✓'
          : now.phase === 'idle'
            ? '○'
            : '!'
    const stats: string[] = []
    if (now.steps > 0) stats.push(`${now.steps} step${now.steps === 1 ? '' : 's'}`)
    if (running && helpers.length > 0) stats.push(`${subs} running`)
    if (!running && now.seconds > 0) stats.push(fmtSeconds(now.seconds))
    const detail = background
      ? `Nothing needed from you right now, ${subs} working: ${helpers.join(', ')}`
      : running && now.phase !== 'working'
        ? 'Working…'
        : now.detail || 'Ready'

    return (
      <Box flexDirection="column" backgroundColor={BG} paddingX={1}>
        {summary !== null ? (
          <Text color={FG} wrap="truncate-end">
            <Text color={FG} bold>tldr: </Text>
            {summary}
          </Text>
        ) : null}
        <Text color={FG} wrap="truncate-end">
          <Text color={FG} bold>❯ </Text>
          {prompt}
        </Text>
        <Text color={FG} wrap="truncate-end">
          <Text color={FG} bold>{mark} </Text>
          {detail}
          {stats.length > 0 ? `  ·  ${stats.join(' · ')}` : ''}
        </Text>
      </Box>
    )
  })
}

// The sub-agents running now, as the engine lists them; `ending` is one
// whose turn just completed (the list can still call it running).
async function refreshAgents($: EngineInterface, ending?: string): Promise<void> {
  let list: string[] = []
  try {
    list = (await $.agent.list())
      .filter(a => (a.status === 'running' || a.status === 'pending') && a.id !== ending)
      .map(a => oneLine(a.description || a.type, 40))
  } catch {
    list = []
  }
  await update($, agents, () => list)
}

function fmtSeconds(s: number): string {
  if (s < 60) return `${s}s`
  const m = Math.floor(s / 60)
  return `${m}m ${s % 60}s`
}
