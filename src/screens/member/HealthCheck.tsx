import { useMemo, useState } from 'react'
import { Link, useNavigate, useSearchParams } from 'react-router-dom'
import { useMutation, useQueryClient } from '@tanstack/react-query'
import { useTranslation } from 'react-i18next'
import { Notice, TextInput } from '../../components/controls'
import { DeckChoices, DeckNone, DeckNumber, DeckPicks, StepDeck, type DeckStep } from '../../components/StepDeck'
import { Icon, Loading } from '../../components/ui'
import { haptic } from '../../lib/haptics'
import { AREAS, CONDITIONS, CONDITION_GROUPS, MARKERS, type Injury, type Lab, type Severity } from '../../lib/coaching'
import { MEDICINES, QUESTIONS, recommend, riskOf, type HealthCheck, type Risk } from '../../lib/health'
import { saveHealthCheck, useAppTier, useHealthCheck } from '../../db/healthCheck'
import { studioToday } from '../../lib/dates'
import { ageFrom } from '../../lib/diet'
import { MemberPage } from './Health'

// Member app › Health check (part 51). Everyone who uses the app answers it once (and again when something changes):
// about them, the medical questions, conditions and injuries, their blood report, food and habits, one question a card
// in five parts. The answers set the
// safety rules for every plan, the risk the coach sees, and what the app recommends: Basic, Premium or a coaching plan.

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
  labs: Record<string, string>; labOn: string; report: '' | 'yes' | 'no'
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
    labs: Object.fromEntries(Object.entries(h?.labs ?? {}).map(([k, v]) => [k, v?.value == null ? '' : String(v.value)])), labOn: '', report: Object.keys(h?.labs ?? {}).length ? 'yes' : done ? 'no' : '',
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
  const [f, setF] = useState<Form>(() => startForm(initial))
  const set = <K extends keyof Form>(k: K, v: Form[K]) => setF((x) => ({ ...x, [k]: v }))
  // The deck restarts on a card when something is still missing there (key changes it).
  const [deck, setDeck] = useState({ key: 0, start: 0, note: null as string | null })
  const [result, setResult] = useState<{ risk: Risk; red: string[]; bmi: number | null } | null>(null)
  const female = f.gender === 'female'
  const questions = QUESTIONS.filter((q) => !q.female || female)

  const save = useMutation({
    mutationFn: () => {
      const labs: Record<string, Lab> = {}
      if (f.report === 'yes') for (const [k, v] of Object.entries(f.labs)) if (v.trim() !== '' && num(v) != null) labs[k] = { value: num(v)!, ...(f.labOn ? { on: f.labOn } : {}) }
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
    onError: () => haptic('error'),
  })

  if (result) return <HealthResult result={result} next={next} onRedo={() => { setResult(null); setDeck((d) => ({ key: d.key + 1, start: 0, note: null })) }} onGo={() => nav(next, { replace: true })} />

  const S = { you: t('hc.step.you'), medical: t('hc.step.medical'), body: t('hc.step.body'), blood: t('hc.step.blood'), food: t('hc.step.food') }
  const h = num(f.height), w = num(f.weight)
  const age = f.dob && f.dob <= studioToday() && f.dob >= '1920-01-01' ? ageFrom(f.dob) : null
  const bmi = h && w && h >= 90 && h <= 250 && w >= 25 && w <= 300 ? Math.round((w / (h / 100) ** 2) * 10) / 10 : null
  const toggleInjury = (area: string) => setF((x) => ({
    ...x, injNone: false, injuries: x.injuries.some((i) => i.area === area) ? x.injuries.filter((i) => i.area !== area) : [...x.injuries, { area, severity: 'mild' as Severity }],
  }))
  const editInjury = (area: string, patch: Partial<Injury>) => setF((x) => ({ ...x, injuries: x.injuries.map((i) => (i.area === area ? { ...i, ...patch } : i)) }))

  const steps: DeckStep[] = [
    // You ---------------------------------------------------------------------------------------------------------------------
    {
      key: 'dob', section: S.you, icon: 'calendar', title: t('hc.d.dobQ'),
      body: (
        <>
          <input id="hc-dob" type="date" className="input" aria-label={t('hc.dob')} value={f.dob} max={studioToday()} min="1920-01-01" onChange={(e) => set('dob', e.target.value)} />
          {age != null && <p key={age} className="deck-fun">{t('deck.det.age', { n: age })}</p>}
        </>
      ),
      check: () => (!f.dob || f.dob > studioToday() || f.dob < '1920-01-01' ? t('hc.need.dob') : null),
    },
    {
      key: 'gender', section: S.you, icon: 'person', title: t('hc.d.genderQ'),
      body: <DeckChoices name="hc-gender" columns={1} keep auto value={f.gender} onChange={(v) => set('gender', v as Form['gender'])}
        options={(['male', 'female', 'other'] as const).map((g) => ({ value: g, label: t(`hc.${g}`) }))} />,
      check: () => (f.gender ? null : t('hc.need.gender')),
    },
    {
      key: 'height', section: S.you, icon: 'ruler', title: t('hc.d.heightQ'),
      body: <DeckNumber id="hc-height" label={t('hc.height')} unit={t('hc.d.cm')} value={f.height} onChange={(v) => set('height', v)} start={f.gender === 'female' ? 155 : 168} min={90} max={250} />,
      check: () => (h == null || h < 90 || h > 250 ? t('hc.need.height') : null),
    },
    {
      key: 'weight', section: S.you, icon: 'scale', title: t('hc.d.weightQ'),
      body: (
        <>
          <DeckNumber id="hc-weight" label={t('hc.weight')} unit={t('hc.d.kg')} value={f.weight} onChange={(v) => set('weight', v)} start={f.gender === 'female' ? 58 : 70} step={0.5} min={25} max={300} decimal />
          {bmi != null && <p key={bmi} className="deck-fun text-center">{t('hc.d.bmi', { bmi })} · {t(`hc.band.${bandKey(bmi)}`)}</p>}
        </>
      ),
      check: () => (w == null || w < 25 || w > 300 ? t('hc.need.weight') : null),
    },
    {
      key: 'goals', section: S.you, icon: 'target', title: t('hc.d.goalQ'), hint: t('hc.d.goalH'),
      body: (
        <>
          <DeckPicks name="hc-goal" numbered max={3} label={t('hc.d.goalQ')} values={f.goals} options={GOALS.map((g) => ({ value: g, label: t(`hc.goals.${g}`) }))}
            onToggle={(g) => set('goals', f.goals.includes(g) ? f.goals.filter((x) => x !== g) : f.goals.length >= 3 ? f.goals : [...f.goals, g])} />
          {f.goals.length > 0 && <p className="deck-fun" key={f.goals[0]}>{t('hc.main')}: {t(`hc.goals.${f.goals[0]}`)}</p>}
        </>
      ),
      check: () => (f.goals.length ? null : t('hc.need.goal')),
    },
    {
      key: 'activity', section: S.you, icon: 'flame', title: t('hc.d.activityQ'),
      body: <DeckChoices name="hc-activity" columns={1} keep auto value={f.activity} onChange={(v) => set('activity', v)}
        options={(['sedentary', 'light', 'moderate', 'active', 'athlete'] as const).map((a) => ({ value: a, label: t(`tools.act.${a}`) }))} />,
      check: () => null,
    },
    // Medical: one question a card; "Yes" to sugar or medicines asks which on the same card. ------------------------------------------
    // One card for the medical questions (23 Dec 2026: twelve yes/no cards were too many): tap each that applies; the
    // rest count as no. "None of these" answers no to all.
    {
      key: 'medical', section: S.medical, icon: 'heart', title: t('hc.d.medQ'), hint: t('hc.d.medPickH'),
      body: (
        <>
          <DeckPicks name="hc-med-q" label={t('hc.d.medQ')} values={questions.filter((q) => f.answers[q.id] === true).map((q) => q.id)}
            options={questions.map((q) => ({ value: q.id, label: t(`hc.q.${q.id}`) }))}
            onToggle={(id) => setF((x) => {
              const answers: Form['answers'] = { ...x.answers }
              for (const q of questions) if (typeof answers[q.id] !== 'boolean') answers[q.id] = false
              answers[id] = x.answers[id] !== true
              return { ...x, answers }
            })} />
          {f.answers.diabetes === true && (
            <div className="deck-sub" data-hc-diabetes>
              <p className="deck-sub-q">{t('hc.diabetesType')}</p>
              <DeckChoices name="hc-dt" chips keep value={String(f.answers.diabetes_type ?? '')} onChange={(v) => set('answers', { ...f.answers, diabetes_type: v })}
                options={(['type1', 'type2', 'unsure'] as const).map((d) => ({ value: d, label: t(`hc.dt.${d}`) }))} />
            </div>
          )}
          {f.answers.medication === true && (
            <div className="deck-sub" data-hc-meds>
              <p className="deck-sub-q">{t('hc.medsQ')}</p>
              <DeckPicks name="hc-med" label={t('hc.medsQ')} values={f.medicines} options={MEDICINES.map((m) => ({ value: m as string, label: t(`hc.med.${m}`) }))}
                onToggle={(v) => set('medicines', f.medicines.includes(v) ? f.medicines.filter((x) => x !== v) : [...f.medicines, v])} />
            </div>
          )}
          <DeckNone id="med" label={t('hc.condNone')} on={questions.every((q) => f.answers[q.id] === false)}
            onChange={(on) => setF((x) => {
              const answers: Form['answers'] = { ...x.answers }
              for (const q of questions) { if (on) answers[q.id] = false; else delete answers[q.id] }
              return { ...x, answers, medicines: on ? [] : x.medicines }
            })} />
        </>
      ),
      check: () => {
        if (questions.some((q) => typeof f.answers[q.id] !== 'boolean')) return t('hc.d.needMed')
        if (f.answers.diabetes === true && !f.answers.diabetes_type) return t('hc.need.diabetesType')
        if (f.answers.medication === true && f.medicines.length === 0) return t('hc.need.meds')
        return null
      },
    },
    // Body -----------------------------------------------------------------------------------------------------------------------
    {
      key: 'conditions', section: S.body, icon: 'heart', title: t('hc.d.condQ'), hint: t('hc.d.condH'),
      body: (
        <>
          {CONDITION_GROUPS.map((g) => {
            const list = CONDITIONS.filter((c) => c.group === g && (female || !['pregnancy', 'postpartum', 'pcos'].includes(c.id)))
            return (
              <div key={g} className="deck-group">
                <p className="deck-group-name">{t(`hc.group.${g}`)}</p>
                <DeckPicks name="hc-cond" label={t(`hc.group.${g}`)} values={f.conditions} options={list.map((c) => ({ value: c.id, label: t(`hc.cond.${c.id}`) }))}
                  onToggle={(id) => setF((x) => ({ ...x, condNone: false, conditions: x.conditions.includes(id) ? x.conditions.filter((y) => y !== id) : [...x.conditions, id] }))} />
              </div>
            )
          })}
          <DeckNone id="cond" label={t('hc.condNone')} on={f.condNone} onChange={(on) => setF((x) => ({ ...x, condNone: on, conditions: on ? [] : x.conditions }))} />
        </>
      ),
      check: () => (!f.conditions.length && !f.condNone ? t('hc.need.conds') : null),
    },
    {
      key: 'injuries', section: S.body, icon: 'bolt', title: t('hc.d.injQ'), hint: t('hc.d.injH'),
      body: (
        <>
          <DeckPicks name="hc-area" label={t('hc.d.injQ')} values={f.injuries.map((i) => i.area)} options={AREAS.map((a) => ({ value: a.id, label: t(`hc.area.${a.id}`) }))} onToggle={toggleInjury} />
          {f.injuries.map((i) => (
            <div key={i.area} className="deck-sub" data-hc-injury={i.area}>
              <p className="deck-sub-q">{t(`hc.area.${i.area}`)}</p>
              <DeckChoices name={`hc-sev-${i.area}`} chips keep value={i.severity} onChange={(v) => editInjury(i.area, { severity: v as Severity })}
                options={(['mild', 'moderate', 'severe'] as const).map((s) => ({ value: s, label: t(`hc.sev.${s}`) }))} />
              {!['neck', 'lower_back', 'upper_back'].includes(i.area) && (
                <DeckChoices name={`hc-side-${i.area}`} chips keep value={i.side ?? ''} onChange={(v) => editInjury(i.area, { side: v as Injury['side'] })}
                  options={(['left', 'right', 'both'] as const).map((s) => ({ value: s, label: t(`hc.side.${s}`) }))} />
              )}
              <TextInput small value={i.notes ?? ''} onChange={(v) => editInjury(i.area, { notes: v })} ariaLabel={t('hc.injNote')} placeholder={t('hc.injNote')} maxLength={200} />
            </div>
          ))}
          <DeckNone id="inj" label={t('hc.injNone')} on={f.injNone} onChange={(on) => setF((x) => ({ ...x, injNone: on, injuries: on ? [] : x.injuries }))} />
        </>
      ),
      check: () => (!f.injuries.length && !f.injNone ? t('hc.need.inj') : null),
    },
    // Blood test: the values only when they have a report. -----------------------------------------------------------------------
    {
      key: 'blood', section: S.blood, icon: 'drop', title: t('hc.d.bloodQ'), hint: t('hc.bloodIntro'),
      body: <DeckChoices name="hc-blood" columns={1} keep auto value={f.report} onChange={(v) => set('report', v as Form['report'])}
        options={[{ value: 'yes', label: t('hc.d.bloodYes') }, { value: 'no', label: t('hc.d.bloodNo') }]} />,
      check: () => (f.report ? null : t('hc.d.needOne')),
    },
    ...(f.report === 'yes' ? [{
      key: 'labs', section: S.blood, icon: 'drop', title: t('hc.d.labsQ'), hint: t('hc.d.labsH'),
      body: (
        <>
          <label className="flex flex-col gap-1 text-[13px] font-semibold" htmlFor="hc-labon">{t('hc.bloodDate')}
            <input id="hc-labon" type="date" className="input" value={f.labOn} max={studioToday()} onChange={(e) => set('labOn', e.target.value)} /></label>
          <div className="grid grid-cols-2 gap-3" data-hc-labs>
            {MARKERS.map((m) => (
              <label key={m.id} className="flex flex-col gap-1 text-[13px] font-semibold">{m.label} <span className="text-[11px] font-normal text-muted">{m.unit}</span>
                <TextInput small inputMode="decimal" value={f.labs[m.id] ?? ''} onChange={(v) => set('labs', { ...f.labs, [m.id]: v })} ariaLabel={`${m.label} ${m.unit}`} /></label>
            ))}
          </div>
        </>
      ),
      check: () => {
        if (!Object.values(f.labs).some((v) => v.trim() !== '')) return t('hc.d.needLab')
        if (Object.values(f.labs).some((v) => v.trim() !== '' && (num(v) == null || num(v)! < 0 || num(v)! > 99999))) return t('hc.need.bloodNumber')
        return null
      },
    } satisfies DeckStep] : []),
    // Food and habits --------------------------------------------------------------------------------------------------------------
    {
      key: 'eats', section: S.food, icon: 'plate', title: t('hc.d.eatsQ'),
      body: <DeckChoices name="hc-eats" columns={2} keep auto value={f.eats} onChange={(v) => set('eats', v)}
        options={EATS.map((e) => ({ value: e as string, label: t(`dm.eats.${e}`), note: t(`dm.eatsHow.${e}`) }))} />,
      check: () => null,
    },
    {
      key: 'allergies', section: S.food, icon: 'alert', title: t('hc.d.allergyQ'), hint: t('hc.d.allergyH'),
      body: (
        <>
          <DeckPicks name="hc-allergy" label={t('hc.allergyQ')} values={f.allergies} options={COMMON_ALLERGY.map((a) => ({ value: a as string, label: t(`hc.common.${a}`) }))}
            onToggle={(v) => setF((x) => ({ ...x, allergyNone: false, allergies: x.allergies.includes(v) ? x.allergies.filter((y) => y !== v) : [...x.allergies, v] }))} />
          <Words values={f.allergies.filter((a) => !(COMMON_ALLERGY as readonly string[]).includes(a))} label={t('hc.allergyAdd')} id="allergy"
            onChange={(xs) => setF((x) => ({ ...x, allergyNone: false, allergies: [...x.allergies.filter((a) => (COMMON_ALLERGY as readonly string[]).includes(a)), ...xs] }))} />
          <DeckNone id="allergy" label={t('hc.allergyNone')} on={f.allergyNone} onChange={(on) => setF((x) => ({ ...x, allergyNone: on, allergies: on ? [] : x.allergies }))} />
        </>
      ),
      check: () => (!f.allergies.length && !f.allergyNone ? t('hc.need.allergy') : null),
    },
    {
      key: 'dislikes', section: S.food, icon: 'block', title: t('hc.d.dislikeQ'), hint: t('hc.d.dislikeH'), optional: true,
      body: <Words values={f.dislikes} onChange={(xs) => set('dislikes', xs)} label={t('hc.dislikeQ')} id="dislike" />, check: () => null,
    },
    {
      key: 'likes', section: S.food, icon: 'heart', title: t('hc.d.likeQ'), hint: t('hc.d.likeH'), optional: true,
      body: <Words values={f.likes} onChange={(xs) => set('likes', xs)} label={t('hc.likeQ')} id="like" />, check: () => null,
    },
    // Your day, on one card (optional): sleep, water, tea or coffee, alcohol, stress.
    {
      key: 'day', section: S.food, icon: 'moon', title: t('hc.d.dayQ'), optional: true,
      body: (
        <div className="flex flex-col gap-1" data-hc-day>
          <p className="deck-sub-q">{t('hc.sleepQ')}</p>
          <DeckChoices name="hc-sleep" chips value={f.sleep} onChange={(v) => set('sleep', v)} options={['5', '6', '7', '8', '9'].map((v) => ({ value: v, label: v === '5' ? '≤5' : v === '9' ? '9+' : v }))} />
          <p className="deck-sub-q">{t('hc.waterQ')}</p>
          <DeckChoices name="hc-water" chips value={f.water} onChange={(v) => set('water', v)} options={['4', '6', '8', '10', '12'].map((v) => ({ value: v, label: v === '4' ? '≤4' : v === '12' ? '12+' : v }))} />
          <p className="deck-sub-q">{t('hc.teaQ')}</p>
          <DeckChoices name="hc-tea" chips value={f.tea} onChange={(v) => set('tea', v)} options={['0', '1', '2', '3', '4'].map((v) => ({ value: v, label: v === '4' ? '4+' : v }))} />
          <p className="deck-sub-q">{t('hc.d.alcoholQ')}</p>
          <DeckChoices name="hc-alcohol" chips value={f.alcohol} onChange={(v) => set('alcohol', v)} options={(['none', 'some', 'often'] as const).map((a) => ({ value: a, label: t(`hc.alcohol.${a}`) }))} />
          <p className="deck-sub-q">{t('hc.d.stressQ')}</p>
          <DeckChoices name="hc-stress" chips value={f.stress} onChange={(v) => set('stress', v)} options={(['low', 'medium', 'high'] as const).map((a) => ({ value: a, label: t(`hc.stress.${a}`) }))} />
        </div>
      ),
      check: () => null,
    },
    {
      key: 'notes', section: S.food, icon: 'doc', title: t('hc.d.notesQ'), hint: t('hc.d.notesH'), optional: true, next: save.isPending ? t('hc.saving') : t('hc.save'),
      body: <textarea id="hc-notes" className="input min-h-28 py-3" aria-label={t('hc.notesQ')} value={f.notes} maxLength={1000} onChange={(e) => set('notes', e.target.value)} />,
      check: () => null,
    },
  ]

  // The first time, what the app already knows isn't asked again (birthday and gender from their details, height and
  // weight from their measurements); it's all on the cards when they come back to change something.
  const known = new Set(initial?.checked_at ? [] : [initial?.dob && 'dob', initial?.gender && 'gender', initial?.height_cm && 'height', initial?.weight_kg && 'weight'].filter(Boolean) as string[])
  const shown = steps.filter((x) => !known.has(x.key))

  // Saving: every card is checked once more; one still missing opens the deck on it.
  const finish = async () => {
    if (save.isPending) return
    const at = shown.findIndex((s) => s.check())
    if (at >= 0) { haptic('error'); setDeck((d) => ({ key: d.key + 1, start: at, note: shown[at].check() })); return }
    await save.mutateAsync().catch(() => undefined)
  }

  return (
    <MemberPage title={t('hc.title')} back={initial?.checked_at ? '/app/profile' : '/app'}>
      <div className="flex flex-col gap-4" data-health-check>
        {!initial?.checked_at && <Notice>{t('hc.must')}</Notice>}
        <p className="m-0 text-[13px] text-muted">{t('hc.intro')}</p>
        <StepDeck key={deck.key} name="health-check" start={deck.start} startNote={deck.note} steps={shown} busy={save.isPending}
          error={save.error ? (save.error as Error).message : null} onFinish={finish} />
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
    // Enter adds the word (not the card's Next), and a word typed but not added is kept when they move on.
    <div className="flex flex-col gap-2" data-hc-words={id} onKeyDown={(e) => { if (e.key === 'Enter' && (e.target as HTMLElement).tagName === 'INPUT') { e.preventDefault(); add() } }}>
      {values.length > 0 && (
        <ul className="deck-chips m-0 list-none p-0">
          {values.map((w) => (
            <li key={w}><button type="button" className="deck-chip" aria-pressed="true" onClick={() => { haptic('tap'); onChange(values.filter((x) => x !== w)) }} aria-label={t('hc.remove', { name: w })}>
              <span className="first-letter:uppercase">{w}</span><Icon name="close" size={14} stroke={2} /></button></li>
          ))}
        </ul>
      )}
      <div className="flex gap-2">
        <TextInput small value={v} onChange={setV} onBlur={() => { if (v.trim()) add() }} ariaLabel={label} placeholder={t('hc.wordsHint')} maxLength={40} />
        <button type="button" className="btn shrink-0" onClick={add} data-hc-add={id}><Icon name="plus" size={16} />{t('hc.add')}</button>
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
