import { useMemo, useState } from 'react'
import { Link, useNavigate, useSearchParams } from 'react-router-dom'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { Notice, TextInput } from '../../components/controls'
import { Icon, Loading } from '../../components/ui'
import { haptic } from '../../lib/haptics'
import { AREAS, CONDITIONS, CONDITION_GROUPS, MARKERS, type Injury, type Lab, type Severity } from '../../lib/coaching'
import { MEDICINES, QUESTIONS, recommend, riskOf, type HealthCheck, type Risk } from '../../lib/health'
import { saveHealthCheck, useAppTier, useHealthCheck } from '../../db/healthCheck'
import { studioToday } from '../../lib/dates'
import { MemberPage } from './Health'
import { Pills } from './OwnPlans'

// Member app › Health check (part 51). Everyone who uses the app answers it once (and again when something changes):
// about them, the medical questions, conditions and injuries, their blood report, food and habits. The answers set the
// safety rules for every plan, the risk the coach sees, and what the app recommends: Basic, Premium or a coaching plan.

type Step = 'you' | 'medical' | 'body' | 'blood' | 'food'
const STEPS: Step[] = ['you', 'medical', 'body', 'blood', 'food']
const GOALS = ['lose', 'recomp', 'muscle', 'gain', 'fit', 'strong', 'mobility', 'health', 'sport'] as const
/** The goals as the coach reads them in the brief (in English, like the rest of the coach studio), main goal first. */
const GOAL_TEXT: Record<(typeof GOALS)[number], string> = {
  lose: 'Lose fat', recomp: 'Lose fat and build muscle (recomposition)', muscle: 'Build muscle', gain: 'Gain weight', fit: 'Get fitter', strong: 'Get stronger',
  mobility: 'Move better, less pain', health: 'Manage a health condition', sport: 'Train for a sport',
}
const goalsFrom = (v: unknown): string[] => String(v ?? '').split(/\s*;\s*/).map((x) => (GOALS as readonly string[]).includes(x) ? x : Object.entries(GOAL_TEXT).find(([, t]) => t === x)?.[0] ?? '').filter(Boolean).slice(0, 3)
const EATS = ['anything', 'nonveg', 'egg', 'veg', 'vegan', 'pescatarian', 'jain', 'halal'] as const
const COMMON_ALLERGY = ['peanut', 'nut', 'milk', 'egg', 'gluten', 'soy', 'fish', 'shellfish', 'sesame'] as const
const num = (v: string) => (v.trim() === '' || Number.isNaN(Number(v)) ? null : Number(v))

interface Form {
  dob: string; gender: 'male' | 'female' | 'other' | ''; height: string; weight: string; goals: string[]; activity: string
  answers: Record<string, boolean | string>; medicines: string[]
  conditions: string[]; condNone: boolean; injuries: Injury[]; injNone: boolean
  labs: Record<string, string>; labOn: string; noReport: boolean
  eats: string; allergies: string[]; allergyNone: boolean; dislikes: string[]; likes: string[]; notes: string
  sleep: string; water: string; tea: string; alcohol: string; stress: string
}
function startForm(h: HealthCheck | null): Form {
  const done = !!h?.checked_at
  const hb = (k: string) => (h?.habits?.[k] == null ? '' : String(h.habits[k]))
  return {
    dob: h?.dob ?? '', gender: h?.gender ?? '', height: h?.height_cm ? String(Math.round(h.height_cm)) : '', weight: h?.weight_kg ? String(h.weight_kg) : '',
    goals: goalsFrom(h?.assessment?.goal), activity: hb('activity') || 'light',
    answers: { ...(h?.answers ?? {}) }, medicines: h?.medicines ?? [],
    conditions: h?.conditions ?? [], condNone: done && !(h?.conditions.length), injuries: h?.injuries ?? [], injNone: done && !(h?.injuries.length),
    labs: Object.fromEntries(Object.entries(h?.labs ?? {}).map(([k, v]) => [k, v?.value == null ? '' : String(v.value)])), labOn: '', noReport: done && !Object.keys(h?.labs ?? {}).length,
    eats: hb('eats') || 'anything', allergies: h?.allergies ?? [], allergyNone: done && !(h?.allergies.length), dislikes: h?.dislikes ?? [], likes: h?.likes ?? [], notes: h?.food_notes ?? '',
    sleep: hb('sleep'), water: hb('water'), tea: hb('tea_coffee'), alcohol: hb('alcohol'), stress: hb('stress'),
  }
}

export default function HealthCheckPage() {
  const { t } = useTranslation()
  const hc = useHealthCheck()
  if (hc.isLoading) return <MemberPage title={t('hc.title')}><Loading /></MemberPage>
  return <HealthCheckForm initial={hc.data ?? null} />
}

function HealthCheckForm({ initial }: { initial: HealthCheck | null }) {
  const { t } = useTranslation()
  const qc = useQueryClient()
  const nav = useNavigate()
  const [sp] = useSearchParams()
  const next = sp.get('next') || '/app'
  const [step, setStep] = useState<Step>('you')
  const [f, setF] = useState<Form>(() => startForm(initial))
  const set = <K extends keyof Form>(k: K, v: Form[K]) => setF((x) => ({ ...x, [k]: v }))
  const [bad, setBad] = useState<string | null>(null)
  const [result, setResult] = useState<{ risk: Risk; red: string[]; bmi: number | null } | null>(null)
  const female = f.gender === 'female'
  const questions = QUESTIONS.filter((q) => !q.female || female)

  const check = (s: Step): string | null => {
    if (s === 'you') {
      const h = num(f.height), w = num(f.weight)
      if (!f.dob || f.dob > studioToday() || f.dob < '1920-01-01') return t('hc.need.dob')
      if (!f.gender) return t('hc.need.gender')
      if (h == null || h < 90 || h > 250) return t('hc.need.height')
      if (w == null || w < 25 || w > 300) return t('hc.need.weight')
      if (!f.goals.length) return t('hc.need.goal')
    }
    if (s === 'medical') {
      if (questions.some((q) => typeof f.answers[q.id] !== 'boolean')) return t('hc.need.answers')
      if (f.answers.diabetes === true && !f.answers.diabetes_type) return t('hc.need.diabetesType')
      if (f.answers.medication === true && f.medicines.length === 0) return t('hc.need.meds')
    }
    if (s === 'body') {
      if (!f.conditions.length && !f.condNone) return t('hc.need.conds')
      if (!f.injuries.length && !f.injNone) return t('hc.need.inj')
    }
    if (s === 'blood') {
      const any = Object.values(f.labs).some((v) => v.trim() !== '')
      if (!any && !f.noReport) return t('hc.need.blood')
      if (Object.values(f.labs).some((v) => v.trim() !== '' && (num(v) == null || num(v)! < 0 || num(v)! > 99999))) return t('hc.need.bloodNumber')
    }
    if (s === 'food') {
      if (!f.allergies.length && !f.allergyNone) return t('hc.need.allergy')
    }
    return null
  }
  const go = (to: Step) => {
    const i = STEPS.indexOf(step), j = STEPS.indexOf(to)
    if (j > i) for (const s of STEPS.slice(0, j)) { const e = check(s); if (e) { setBad(e); setStep(s); haptic('error'); return } }
    setBad(null); setStep(to); haptic('select')
    window.scrollTo({ top: 0, behavior: 'smooth' })
  }

  const save = useMutation({
    mutationFn: () => {
      const labs: Record<string, Lab> = {}
      for (const [k, v] of Object.entries(f.labs)) if (v.trim() !== '' && num(v) != null) labs[k] = { value: num(v)!, ...(f.labOn ? { on: f.labOn } : {}) }
      const answers = { ...f.answers }
      if (!female) delete answers.pregnant
      if (answers.diabetes !== true) delete answers.diabetes_type
      const habits: Record<string, string | number> = { eats: f.eats, activity: f.activity }
      if (num(f.sleep) != null) habits.sleep = num(f.sleep)!; if (num(f.water) != null) habits.water = num(f.water)!; if (num(f.tea) != null) habits.tea_coffee = num(f.tea)!
      if (f.alcohol) habits.alcohol = f.alcohol; if (f.stress) habits.stress = f.stress
      return saveHealthCheck({
        dob: f.dob, gender: f.gender || null, height_cm: num(f.height), weight_kg: num(f.weight), goal: f.goals.map((g) => GOAL_TEXT[g as keyof typeof GOAL_TEXT] ?? g).join('; '), answers,
        conditions: f.condNone ? [] : f.conditions, injuries: f.injNone ? [] : f.injuries, medicines: answers.medication === true ? f.medicines : [], labs, habits,
        allergies: f.allergyNone ? [] : f.allergies, dislikes: f.dislikes, likes: f.likes, food_notes: f.notes.trim(),
      })
    },
    onSuccess: async (r) => {
      haptic('success')
      setResult({ risk: r.risk, red: r.red_flags ?? [], bmi: r.bmi == null ? null : Number(r.bmi) })
      await Promise.all(['health-check', 'app-tier', 'my-details', 'diet-start', 'member-medical'].map((k) => qc.invalidateQueries({ queryKey: [k] })))
      window.scrollTo({ top: 0, behavior: 'smooth' })
    },
    onError: (e: Error) => { haptic('error'); setBad(e.message) },
  })
  const submit = () => {
    for (const s of STEPS) { const e = check(s); if (e) { setBad(e); setStep(s); haptic('error'); return } }
    setBad(null); save.mutate()
  }

  if (result) return <HealthResult result={result} next={next} onRedo={() => { setResult(null); setStep('you') }} onGo={() => nav(next, { replace: true })} />

  const label = 'm-0 text-[14px] font-bold'
  const stepper = (
    <ol className="m-0 grid list-none grid-cols-5 gap-1 p-0" aria-label={t('hc.steps')}>
      {STEPS.map((s, i) => (
        <li key={s}>
          <button type="button" onClick={() => go(s)} aria-current={s === step ? 'step' : undefined}
            className={`flex w-full flex-col items-start gap-0.5 rounded-xl border px-2 py-1.5 text-left ${s === step ? 'border-gold bg-gold/10' : 'border-line bg-surface'}`}>
            <span className={`text-[11px] font-bold tabular-nums ${s === step ? 'text-gold' : 'text-muted'}`}>{i + 1}</span>
            <span className="text-[12px] font-semibold leading-tight">{t(`hc.step.${s}`)}</span>
          </button>
        </li>
      ))}
    </ol>
  )
  const yesNo = (id: string, text: string) => (
    <div key={id} className="flex flex-col gap-2 border-b border-line-soft py-3 last:border-b-0" data-hc-q={id}>
      <span className="text-[14px] leading-snug">{text}</span>
      <div className="flex gap-2">
        {[true, false].map((v) => (
          <button key={String(v)} type="button" aria-pressed={f.answers[id] === v} onClick={() => { haptic('select'); set('answers', { ...f.answers, [id]: v }) }} data-answer={v ? 'yes' : 'no'}
            className={`min-w-20 rounded-full border px-4 py-1.5 text-[13px] font-semibold ${f.answers[id] === v ? (v ? 'border-red bg-red text-white' : 'border-gold bg-gold text-on-gold') : 'border-line bg-surface'}`}>
            {t(v ? 'hc.yes' : 'hc.no')}
          </button>
        ))}
      </div>
    </div>
  )

  return (
    <MemberPage title={t('hc.title')} back={initial?.checked_at ? '/app/profile' : '/app'}>
      <div className="flex flex-col gap-5" data-health-check data-hc-step={step}>
        {!initial?.checked_at && <Notice>{t('hc.must')}</Notice>}
        <p className="m-0 text-[13px] text-muted">{t('hc.intro')}</p>
        {stepper}

        {step === 'you' && (
          <div className="flex flex-col gap-4">
            <div className="grid grid-cols-2 gap-3">
              <label className="col-span-2 flex flex-col gap-1 text-[13px] font-semibold" htmlFor="hc-dob">{t('hc.dob')}
                <input id="hc-dob" type="date" className="input" value={f.dob} max={studioToday()} onChange={(e) => set('dob', e.target.value)} /></label>
              <label className="flex flex-col gap-1 text-[13px] font-semibold">{t('hc.height')}
                <TextInput inputMode="numeric" value={f.height} onChange={(v) => set('height', v)} ariaLabel={t('hc.height')} placeholder="cm" /></label>
              <label className="flex flex-col gap-1 text-[13px] font-semibold">{t('hc.weight')}
                <TextInput inputMode="decimal" value={f.weight} onChange={(v) => set('weight', v)} ariaLabel={t('hc.weight')} placeholder="kg" /></label>
            </div>
            <section className="flex flex-col gap-2"><h3 className={label}>{t('hc.gender')}</h3>
              <Pills items={(['male', 'female', 'other'] as const).map((g) => ({ v: g, label: t(`hc.${g}`) }))} value={f.gender as 'male'} onChange={(v) => set('gender', v)} label={t('hc.gender')} /></section>
            <section className="flex flex-col gap-2" data-hc-goals><h3 className={label}>{t('hc.goalQ')}</h3>
              <div className="flex flex-wrap gap-1.5" role="group" aria-label={t('hc.goalQ')}>
                {GOALS.map((g) => {
                  const at = f.goals.indexOf(g)
                  return (
                    <button key={g} type="button" aria-pressed={at >= 0} data-hc-goal={g}
                      onClick={() => { haptic('select'); set('goals', at >= 0 ? f.goals.filter((x) => x !== g) : f.goals.length >= 3 ? f.goals : [...f.goals, g]) }}
                      className={`flex items-center gap-1.5 rounded-full border px-3.5 py-1.5 text-[14px] font-semibold ${at >= 0 ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'} ${at < 0 && f.goals.length >= 3 ? 'opacity-50' : ''}`}>
                      {at >= 0 && <span className="grid size-5 place-items-center rounded-full bg-on-gold/20 text-[11px] tabular-nums">{at + 1}</span>}{t(`hc.goals.${g}`)}
                    </button>
                  )
                })}
              </div>
              {f.goals.length > 0 && <p className="m-0 text-[12px] text-muted">{t('hc.main')}: {t(`hc.goals.${f.goals[0]}`)}</p>}
            </section>
            <section className="flex flex-col gap-2"><h3 className={label}>{t('hc.activityQ')}</h3>
              <Pills items={(['sedentary', 'light', 'moderate', 'active', 'athlete'] as const).map((a) => ({ v: a, label: t(`tools.act.${a}`) }))} value={f.activity} onChange={(v) => set('activity', v)} label={t('hc.activityQ')} /></section>
          </div>
        )}

        {step === 'medical' && (
          <div className="flex flex-col gap-4">
            <section className="card px-4 py-1" aria-label={t('hc.step.medical')}>
              {questions.map((q) => (
                <div key={q.id}>
                  {yesNo(q.id, t(`hc.q.${q.id}`))}
                  {q.id === 'diabetes' && f.answers.diabetes === true && (
                    <div className="flex flex-col gap-1.5 pb-3"><span className="text-[13px] font-semibold">{t('hc.diabetesType')}</span>
                      <Pills items={(['type1', 'type2', 'unsure'] as const).map((d) => ({ v: d, label: t(`hc.dt.${d}`) }))} value={String(f.answers.diabetes_type ?? '')} onChange={(v) => set('answers', { ...f.answers, diabetes_type: v })} label={t('hc.diabetesType')} /></div>
                  )}
                  {q.id === 'medication' && f.answers.medication === true && (
                    <div className="flex flex-col gap-1.5 pb-3" data-hc-meds><span className="text-[13px] font-semibold">{t('hc.medsQ')}</span>
                      <Pills items={MEDICINES.map((m) => ({ v: m as string, label: t(`hc.med.${m}`) }))} value={f.medicines} onChange={(v) => set('medicines', f.medicines.includes(v) ? f.medicines.filter((x) => x !== v) : [...f.medicines, v])} label={t('hc.medsQ')} /></div>
                  )}
                </div>
              ))}
            </section>
          </div>
        )}

        {step === 'body' && (
          <div className="flex flex-col gap-5">
            <section className="flex flex-col gap-3" data-hc-conditions>
              <h3 className={label}>{t('hc.condQ')}</h3>
              {CONDITION_GROUPS.map((g) => {
                const list = CONDITIONS.filter((c) => c.group === g && (female || !['pregnancy', 'postpartum', 'pcos'].includes(c.id)))
                return (
                  <div key={g} className="flex flex-col gap-1.5">
                    <span className="text-[12px] font-semibold text-muted">{t(`hc.group.${g}`)}</span>
                    <div className="flex flex-wrap gap-1.5">
                      {list.map((c) => {
                        const on = f.conditions.includes(c.id)
                        return <button key={c.id} type="button" aria-pressed={on} data-hc-cond={c.id}
                          onClick={() => { haptic('select'); setF((x) => ({ ...x, condNone: false, conditions: on ? x.conditions.filter((y) => y !== c.id) : [...x.conditions, c.id] })) }}
                          className={`rounded-full border px-3 py-1.5 text-[13px] font-semibold ${on ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{t(`hc.cond.${c.id}`)}</button>
                      })}
                    </div>
                  </div>
                )
              })}
              <label className="flex items-center gap-2 text-[14px] font-semibold"><input type="checkbox" className="check" checked={f.condNone} data-hc-none="cond"
                onChange={(e) => setF((x) => ({ ...x, condNone: e.target.checked, conditions: e.target.checked ? [] : x.conditions }))} />{t('hc.condNone')}</label>
            </section>
            <section className="flex flex-col gap-3" data-hc-injuries>
              <h3 className={label}>{t('hc.injQ')}</h3>
              <div className="flex flex-wrap gap-1.5">
                {AREAS.map((a) => {
                  const on = f.injuries.some((i) => i.area === a.id)
                  return <button key={a.id} type="button" aria-pressed={on} data-hc-area={a.id}
                    onClick={() => { haptic('select'); setF((x) => ({ ...x, injNone: false, injuries: on ? x.injuries.filter((i) => i.area !== a.id) : [...x.injuries, { area: a.id, severity: 'mild' as Severity }] })) }}
                    className={`rounded-full border px-3 py-1.5 text-[13px] font-semibold ${on ? 'border-gold bg-gold text-on-gold' : 'border-line bg-surface'}`}>{t(`hc.area.${a.id}`)}</button>
                })}
              </div>
              {f.injuries.map((i, k) => (
                <div key={i.area} className="card flex flex-col gap-2 p-3.5" data-hc-injury={i.area}>
                  <span className="text-[14px] font-bold">{t(`hc.area.${i.area}`)}</span>
                  <Pills items={(['mild', 'moderate', 'severe'] as const).map((s) => ({ v: s, label: t(`hc.sev.${s}`) }))} value={i.severity} label={t('hc.sevQ')}
                    onChange={(v) => set('injuries', f.injuries.map((x, j) => (j === k ? { ...x, severity: v } : x)))} />
                  {!['neck', 'lower_back', 'upper_back'].includes(i.area) && (
                    <Pills items={(['left', 'right', 'both'] as const).map((s) => ({ v: s, label: t(`hc.side.${s}`) }))} value={i.side ?? ''} label={t('hc.sideQ')}
                      onChange={(v) => set('injuries', f.injuries.map((x, j) => (j === k ? { ...x, side: v } : x)))} />
                  )}
                  <TextInput small value={i.notes ?? ''} onChange={(v) => set('injuries', f.injuries.map((x, j) => (j === k ? { ...x, notes: v } : x)))} ariaLabel={t('hc.injNote')} placeholder={t('hc.injNote')} maxLength={200} />
                </div>
              ))}
              <label className="flex items-center gap-2 text-[14px] font-semibold"><input type="checkbox" className="check" checked={f.injNone} data-hc-none="inj"
                onChange={(e) => setF((x) => ({ ...x, injNone: e.target.checked, injuries: e.target.checked ? [] : x.injuries }))} />{t('hc.injNone')}</label>
            </section>
          </div>
        )}

        {step === 'blood' && (
          <div className="flex flex-col gap-4" data-hc-blood>
            <p className="m-0 text-[13px]">{t('hc.bloodIntro')}</p>
            <label className="flex items-center gap-2 text-[14px] font-semibold"><input type="checkbox" className="check" checked={f.noReport} data-hc-none="blood"
              onChange={(e) => set('noReport', e.target.checked)} />{t('hc.bloodNone')}</label>
            {!f.noReport && <>
              <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="hc-labon">{t('hc.bloodDate')}
                <input id="hc-labon" type="date" className="input" value={f.labOn} max={studioToday()} onChange={(e) => set('labOn', e.target.value)} /></label>
              <div className="grid grid-cols-2 gap-3">
                {MARKERS.map((m) => (
                  <label key={m.id} className="flex flex-col gap-1 text-[13px] font-semibold">{m.label} <span className="text-[11px] font-normal text-muted">{m.unit}</span>
                    <TextInput small inputMode="decimal" value={f.labs[m.id] ?? ''} onChange={(v) => set('labs', { ...f.labs, [m.id]: v })} ariaLabel={`${m.label} ${m.unit}`} /></label>
                ))}
              </div>
            </>}
          </div>
        )}

        {step === 'food' && (
          <div className="flex flex-col gap-5">
            <section className="flex flex-col gap-2"><h3 className={label}>{t('dm.eatsQ')}</h3>
              <Pills items={EATS.map((e) => ({ v: e as string, label: t(`dm.eats.${e}`) }))} value={f.eats} onChange={(v) => set('eats', v)} label={t('dm.eatsQ')} /></section>
            <section className="flex flex-col gap-2" data-hc-allergies><h3 className={label}>{t('hc.allergyQ')}</h3>
              <Pills items={COMMON_ALLERGY.map((a) => ({ v: a as string, label: t(`hc.common.${a}`) }))} value={f.allergies}
                onChange={(v) => setF((x) => ({ ...x, allergyNone: false, allergies: x.allergies.includes(v) ? x.allergies.filter((y) => y !== v) : [...x.allergies, v] }))} label={t('hc.allergyQ')} />
              <Words values={f.allergies.filter((a) => !(COMMON_ALLERGY as readonly string[]).includes(a))} onChange={(xs) => setF((x) => ({ ...x, allergyNone: false, allergies: [...x.allergies.filter((a) => (COMMON_ALLERGY as readonly string[]).includes(a)), ...xs] }))} label={t('hc.allergyAdd')} id="allergy" />
              <label className="flex items-center gap-2 text-[14px] font-semibold"><input type="checkbox" className="check" checked={f.allergyNone} data-hc-none="allergy"
                onChange={(e) => setF((x) => ({ ...x, allergyNone: e.target.checked, allergies: e.target.checked ? [] : x.allergies }))} />{t('hc.allergyNone')}</label>
            </section>
            <section className="flex flex-col gap-2"><h3 className={label}>{t('hc.dislikeQ')}</h3>
              <Words values={f.dislikes} onChange={(xs) => set('dislikes', xs)} label={t('hc.dislikeQ')} id="dislike" /></section>
            <section className="flex flex-col gap-2"><h3 className={label}>{t('hc.likeQ')}</h3>
              <Words values={f.likes} onChange={(xs) => set('likes', xs)} label={t('hc.likeQ')} id="like" /></section>
            <section className="grid grid-cols-2 gap-3">
              <label className="flex flex-col gap-1 text-[13px] font-semibold">{t('hc.sleepQ')}<TextInput small inputMode="decimal" value={f.sleep} onChange={(v) => set('sleep', v)} ariaLabel={t('hc.sleepQ')} /></label>
              <label className="flex flex-col gap-1 text-[13px] font-semibold">{t('hc.waterQ')}<TextInput small inputMode="numeric" value={f.water} onChange={(v) => set('water', v)} ariaLabel={t('hc.waterQ')} /></label>
              <label className="flex flex-col gap-1 text-[13px] font-semibold">{t('hc.teaQ')}<TextInput small inputMode="numeric" value={f.tea} onChange={(v) => set('tea', v)} ariaLabel={t('hc.teaQ')} /></label>
            </section>
            <section className="flex flex-col gap-2"><h3 className={label}>{t('hc.alcoholQ')}</h3>
              <Pills items={(['none', 'some', 'often'] as const).map((a) => ({ v: a, label: t(`hc.alcohol.${a}`) }))} value={f.alcohol} onChange={(v) => set('alcohol', v)} label={t('hc.alcoholQ')} /></section>
            <section className="flex flex-col gap-2"><h3 className={label}>{t('hc.stressQ')}</h3>
              <Pills items={(['low', 'medium', 'high'] as const).map((a) => ({ v: a, label: t(`hc.stress.${a}`) }))} value={f.stress} onChange={(v) => set('stress', v)} label={t('hc.stressQ')} /></section>
            <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="hc-notes">{t('hc.notesQ')}
              <textarea id="hc-notes" className="input min-h-20 py-2" value={f.notes} maxLength={1000} onChange={(e) => set('notes', e.target.value)} /></label>
          </div>
        )}

        {bad && <Notice tone="error">{bad}</Notice>}
        <div className="flex gap-2">
          {step !== 'you' && <button type="button" className="btn flex-1" onClick={() => go(STEPS[STEPS.indexOf(step) - 1])}>{t('hc.back')}</button>}
          {step !== 'food'
            ? <button type="button" className="btn-gold flex-[2]" onClick={() => go(STEPS[STEPS.indexOf(step) + 1])} data-hc-next>{t('hc.next')}</button>
            : <button type="button" className="btn-gold flex-[2]" disabled={save.isPending} onClick={submit} data-hc-save>{save.isPending ? t('hc.saving') : t('hc.save')}</button>}
        </div>
        <p className="m-0 text-[12px] text-muted">{t('hc.privacy')}</p>
      </div>
    </MemberPage>
  )
}

/** Short words (a food, an allergy) added one by one. */
function Words({ values, onChange, label, id }: { values: string[]; onChange: (xs: string[]) => void; label: string; id: string }) {
  const { t } = useTranslation()
  const [v, setV] = useState('')
  const add = () => {
    const w = v.trim().toLowerCase().replace(/\s+/g, ' ')
    if (w.length < 2 || w.length > 40 || values.includes(w)) { setV(''); return }
    haptic('tap'); onChange([...values, w]); setV('')
  }
  return (
    <div className="flex flex-col gap-2" data-hc-words={id}>
      {values.length > 0 && (
        <ul className="m-0 flex list-none flex-wrap gap-1.5 p-0">
          {values.map((w) => (
            <li key={w}><button type="button" className="chip flex items-center gap-1" onClick={() => onChange(values.filter((x) => x !== w))} aria-label={t('hc.remove', { name: w })}>{w}<Icon name="x" size={12} /></button></li>
          ))}
        </ul>
      )}
      <div className="flex gap-2">
        <TextInput small value={v} onChange={setV} ariaLabel={label} placeholder={t('hc.wordsHint')} maxLength={40} />
        <button type="button" className="btn btn-sm shrink-0" onClick={add} data-hc-add={id}>{t('hc.add')}</button>
      </div>
    </div>
  )
}

function HealthResult({ result, onRedo, onGo }: { result: { risk: Risk; red: string[]; bmi: number | null }; next: string; onRedo: () => void; onGo: () => void }) {
  const { t } = useTranslation()
  const tier = useAppTier()
  const rec = recommend(result.risk)
  const tone = result.risk === 'high' ? 'border-red bg-red/10' : result.risk === 'moderate' ? 'border-amber bg-amber/10' : 'border-gold bg-gold/10'
  return (
    <MemberPage title={t('hc.title')} back="/app">
      <div className="flex flex-col gap-4" data-hc-result data-hc-risk={result.risk}>
        <section className={`flex flex-col gap-2 rounded-2xl border p-4 ${tone}`}>
          <span className="text-[13px] font-semibold text-muted">{t('hc.done.title')}</span>
          <h2 className="m-0 text-[22px] font-bold">{t(`hc.done.risk.${result.risk}`)}</h2>
          {result.bmi != null && <span className="text-[14px] tabular-nums">{t('hc.done.bmi', { bmi: result.bmi, band: t(`hc.band.${bandKey(result.bmi)}`) })}</span>}
          <p className="m-0 text-[14px] leading-snug">{t(`hc.done.${result.risk}`)}</p>
          {result.red.length > 0 && <p className="m-0 text-[13px] font-semibold" data-hc-red>{t('hc.done.red', { list: result.red.map((r) => t(`hc.red.${r}`)).join(', ') })}</p>}
        </section>
        {rec !== 'basic' && tier.data && tier.data.tier !== 'coaching' && (tier.data.tier === 'basic' || rec === 'coaching') && (
          <Link to="/app/upgrade" className="card flex items-center justify-between gap-3 p-4 no-underline" data-hc-recommend={rec}>
            <span className="flex flex-col gap-0.5"><span className="text-[15px] font-bold">{t(rec === 'coaching' ? 'hc.done.recCoaching' : 'hc.done.recPremium')}</span>
              <span className="text-[13px] text-muted">{t('hc.done.recWhy')}</span></span>
            <Icon name="chevronRight" size={18} />
          </Link>
        )}
        <button type="button" className="btn-gold" onClick={onGo} data-hc-continue>{t('hc.done.continue')}</button>
        <button type="button" className="link-btn self-center text-[13px]" onClick={onRedo}>{t('hc.done.redo')}</button>
      </div>
    </MemberPage>
  )
}
const bandKey = (b: number) => (b < 18.5 ? 'under' : b < 23 ? 'healthy' : b < 25 ? 'over' : b < 30 ? 'obese1' : 'obese2')

/** The health check in a line, for Profile: when, and the risk. */
export function HealthCheckLine() {
  const { t } = useTranslation()
  const hc = useHealthCheck()
  const h = hc.data
  const r = useMemo(() => (h ? riskOf(h) : null), [h])
  if (!h) return null
  return (
    <Link to="/app/health-check" className="flex items-center justify-between gap-3 no-underline" data-hc-line>
      <span className="flex flex-col gap-0.5">
        <span className="text-[14px] font-semibold">{t('hc.open')}</span>
        <span className="text-[12px] text-muted">{h.checked_at ? t('hc.last', { date: new Date(h.checked_at).toLocaleDateString('en-IN', { day: 'numeric', month: 'short', year: 'numeric' }) }) + (r ? ` · ${t(`hc.done.risk.${h.risk ?? r.risk}`)}` : '') : t('hc.notYet')}</span>
      </span>
      <Icon name="chevronRight" size={16} />
    </Link>
  )
}
