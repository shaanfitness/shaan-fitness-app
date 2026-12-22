import { useMemo } from 'react'
import { programByCode, type CoachProgram } from '../data/coachPrograms'
import { calendar, replay, type CalendarMoment, type Moment, type RunInput, type RunState } from '../lib/coachEngine'
import type { ProgramRun } from './programsApi'

export * from './programsApi'

// The engine over a run ---------------------------------------------------------------------------------------------------------
export const runInput = (r: ProgramRun): RunInput => ({ id: r.id, code: r.code, start: r.start, flags: r.flags, choices: r.choices, sessions: r.sessions, decisions: r.decisions })
export interface RunView { run: ProgramRun; program: CoachProgram; input: RunInput; state: RunState; calendar: CalendarMoment[] }
export function viewOf(r: ProgramRun | null | undefined, today?: string): RunView | null {
  const program = programByCode(r?.code)
  if (!r || !program) return null
  const input = runInput(r)
  const state = replay(program, input)
  const reviews = r.notes.filter((n) => n.kind === 'review' && n.week).map((n) => n.week as number)
  return { run: r, program, input, state, calendar: calendar(program, input, state, today ?? r.today, reviews) }
}
export const useRunView = (r: ProgramRun | null | undefined, today?: string) => useMemo(() => viewOf(r, today), [r, today])
export type { Moment }
