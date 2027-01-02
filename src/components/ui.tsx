import { useEffect, useRef, useState, type ReactNode } from 'react'
import i18n from '../i18n'
import { initials as toInitials } from '../lib/format'
export type RiskLevel = 'red' | 'amber' | 'green'

// Stroke icons used across the app (24px grid, currentColor).
const paths: Record<string, ReactNode> = {
  home: <path d="M4 11l8-7 8 7v9h-5v-6H9v6H4z" />,
  globe: <><circle cx="12" cy="12" r="8.5" /><path d="M3.5 12h17M12 3.5c2.4 2.4 3.6 5.2 3.6 8.5s-1.2 6.1-3.6 8.5M12 3.5C9.6 5.9 8.4 8.7 8.4 12s1.2 6.1 3.6 8.5" /></>,
  calendar: <><rect x="3.5" y="5" width="17" height="15" rx="2" /><path d="M3.5 10h17M8 3v4M16 3v4" /></>,
  list: <><path d="M9 6h11M9 12h11M9 18h11" /><path d="M4 6l1 1 2-2M4 12l1 1 2-2M4 18l1 1 2-2" /></>,
  people: <><circle cx="9" cy="8" r="3.5" /><path d="M2.5 20c.8-3.6 3.4-5.5 6.5-5.5s5.7 1.9 6.5 5.5" /><path d="M16 4.5a3.5 3.5 0 0 1 0 7M18.5 14.8c1.6.8 2.7 2.5 3 5.2" /></>,
  person: <><circle cx="12" cy="8" r="3.8" /><path d="M4.5 20c1-3.8 4-5.8 7.5-5.8s6.5 2 7.5 5.8" /></>,
  more: <><circle cx="5" cy="12" r="1.2" /><circle cx="12" cy="12" r="1.2" /><circle cx="19" cy="12" r="1.2" /></>,
  chart: <><path d="M4 20V10M10 20V4M16 20v-7M22 20H2" /></>,
  bell: <><path d="M6 16V11a6 6 0 0 1 12 0v5l1.5 2h-15z" /><path d="M10 20a2 2 0 0 0 4 0" /></>,
  search: <><circle cx="11" cy="11" r="6.5" /><path d="M20 20l-4.2-4.2" /></>,
  chat: <path d="M4 5h16v11H9l-5 4z" />,
  phone: <path d="M5 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L15 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2z" />,
  plus: <path d="M12 5v14M5 12h14" />,
  userPlus: <><circle cx="10" cy="8" r="3.5" /><path d="M3.5 20c.8-3.6 3.4-5.5 6.5-5.5 1.4 0 2.7.4 3.8 1.1" /><path d="M19 14v6M16 17h6" /></>,
  receipt: <><path d="M6 3h12v18l-3-2-3 2-3-2-3 2z" /><path d="M9 8h6M9 12h6" /></>,
  qr: <><rect x="4" y="4" width="6" height="6" rx="1" /><rect x="14" y="4" width="6" height="6" rx="1" /><rect x="4" y="14" width="6" height="6" rx="1" /><path d="M14 14h2v2h-2zM18 18h2v2h-2z" /></>,
  chevronRight: <path d="M9 6l6 6-6 6" />,
  chevronLeft: <path d="M15 6l-6 6 6 6" />,
  close: <path d="M6 6l12 12M18 6L6 18" />,
  dumbbell: <path d="M6 4v16M18 4v16M3 9v6M21 9v6M6 12h12" />,
  plate: <><circle cx="12" cy="12" r="8.5" /><circle cx="12" cy="12" r="4.5" /></>,
  sparkle: <><path d="M12 3l1.8 4.7L18.5 9.5l-4.7 1.8L12 16l-1.8-4.7L5.5 9.5l4.7-1.8z" /><path d="M19 15l.8 2 2 .8-2 .8-.8 2-.8-2-2-.8 2-.8z" /></>,
  doc: <><path d="M6 3h9l4 4v14H6z" /><path d="M14 3v5h5M9 13h7M9 17h5" /></>,
  settings: <><circle cx="12" cy="12" r="3" /><path d="M19.4 15a1.7 1.7 0 0 0 .3 1.8l.1.1a2 2 0 1 1-2.8 2.8l-.1-.1a1.7 1.7 0 0 0-1.8-.3 1.7 1.7 0 0 0-1 1.5V21a2 2 0 1 1-4 0v-.1a1.7 1.7 0 0 0-1.1-1.5 1.7 1.7 0 0 0-1.8.3l-.1.1a2 2 0 1 1-2.8-2.8l.1-.1a1.7 1.7 0 0 0 .3-1.8 1.7 1.7 0 0 0-1.5-1H3a2 2 0 1 1 0-4h.1a1.7 1.7 0 0 0 1.5-1.1 1.7 1.7 0 0 0-.3-1.8l-.1-.1a2 2 0 1 1 2.8-2.8l.1.1a1.7 1.7 0 0 0 1.8.3H9a1.7 1.7 0 0 0 1-1.5V3a2 2 0 1 1 4 0v.1a1.7 1.7 0 0 0 1 1.5 1.7 1.7 0 0 0 1.8-.3l.1-.1a2 2 0 1 1 2.8 2.8l-.1.1a1.7 1.7 0 0 0-.3 1.8V9a1.7 1.7 0 0 0 1.5 1H21a2 2 0 1 1 0 4h-.1a1.7 1.7 0 0 0-1.5 1z" /></>,
  logout: <><path d="M15 4h4v16h-4" /><path d="M10 8l-4 4 4 4M6 12h10" /></>,
  check: <path d="M5 12.5l4.5 4.5L19 7.5" />,
  whatsapp: <><path d="M4 20l1.3-4A8 8 0 1 1 8 18.7z" /><path d="M9.5 9.5c.3 1.8 2.2 3.8 4 4.2l1.2-1.2 1.8.8-.4 1.6c-3.6.3-7.7-3.8-7.4-7.4l1.6-.4.8 1.8z" /></>,
  history: <><path d="M4 12a8 8 0 1 0 2.4-5.7L4 8.6" /><path d="M4 4v4.6h4.6M12 8v4.5l3 1.8" /></>,
  download: <><path d="M12 4v11M7.5 10.5L12 15l4.5-4.5" /><path d="M5 19h14" /></>,
  copy: <><rect x="8" y="8" width="12" height="12" rx="2" /><path d="M16 8V6a2 2 0 0 0-2-2H6a2 2 0 0 0-2 2v8a2 2 0 0 0 2 2h2" /></>,
  lock: <><rect x="5" y="10.5" width="14" height="10" rx="2.5" /><path d="M8.5 10.5V8a3.5 3.5 0 0 1 7 0v2.5" /></>,
  filter: <path d="M4 5h16l-6 7.5V19l-4-2v-4.5z" />,
  edit: <><path d="M4 20h4L19 9l-4-4L4 16z" /><path d="M13.5 6.5l4 4" /></>,
  help: <><circle cx="12" cy="12" r="8.5" /><path d="M9.6 9.5a2.5 2.5 0 1 1 3.4 2.3c-.6.3-1 .8-1 1.5v.7M12 17h.01" /></>,
  clock: <><circle cx="12" cy="12" r="8.5" /><path d="M12 7.5V12l3 2" /></>,
  trash: <><path d="M5 7h14M10 7V4.5h4V7M7 7l1 13h8l1-13" /></>,
  eye: <><path d="M2.5 12S6 5.5 12 5.5 21.5 12 21.5 12 18 18.5 12 18.5 2.5 12 2.5 12z" /><circle cx="12" cy="12" r="3" /></>,
  rupee: <path d="M7 5h10M7 9h10M8 5c5 0 5 8 0 8h-1l7 7" />,
  heart: <path d="M12 20s-7-4.4-7-10a4 4 0 0 1 7-2.6A4 4 0 0 1 19 10c0 5.6-7 10-7 10z" />,
  image: <><rect x="3" y="5" width="18" height="14" rx="2" /><path d="M3 16l5-5 4 4 3-3 6 6" /><circle cx="15.5" cy="9.5" r="1.5" /></>,
  pin: <><path d="M12 21s-7-6.2-7-11.5a7 7 0 0 1 14 0C19 14.8 12 21 12 21z" /><circle cx="12" cy="9.5" r="2.5" /></>,
  trophy: <><path d="M8 4h8v5a4 4 0 0 1-8 0z" /><path d="M8 6H5a3 3 0 0 0 3 4M16 6h3a3 3 0 0 1-3 4M12 13v4M9 20h6M10 17h4" /></>,
  play: <path d="M8 5.5v13l10.5-6.5z" />,
  pause: <><path d="M8 5v14" /><path d="M16 5v14" /></>,
  alert: <><path d="M12 3.5 2.5 20h19z" /><path d="M12 10v4.5" /><path d="M12 17.2v.3" /></>,
  barcode: <><path d="M4 6v12M7 6v12M10.5 6v12M13 6v12M16.5 6v12M20 6v12" /><path d="M2 4v3M2 17v3M22 4v3M22 17v3" /></>,
  shuffle: <><path d="M3 7h3.5c4 0 6.5 10 10.5 10H21" /><path d="M3 17h3.5c1.6 0 2.9-1.6 4-3.6M13.5 9.6c1-1.6 2.2-2.6 3.5-2.6H21" /><path d="m18 4 3 3-3 3M18 14l3 3-3 3" /></>,
  bolt: <path d="M13 2.5 4.5 13.5H12l-1 8 8.5-11H12z" />,
  sound: <><path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z" /><path d="M15.5 9a4 4 0 0 1 0 6" /><path d="M18 6.5a7.5 7.5 0 0 1 0 11" /></>,
  soundOff: <><path d="M4 9.5h3.5L12 5.5v13l-4.5-4H4z" /><path d="m16 9.5 5 5" /><path d="m21 9.5-5 5" /></>,
  send: <><path d="M21 3 10.5 13.5" /><path d="M21 3 14.5 21l-4-7.5L3 9.5z" /></>,
  block: <><circle cx="12" cy="12" r="9" /><path d="m5.6 5.6 12.8 12.8" /></>,
  flag: <><path d="M5 21V4" /><path d="M5 4h11l-1.5 4L16 12H5" /></>,
  share: <><path d="M12 3v12" /><path d="m7.5 7.5 4.5-4.5 4.5 4.5" /><path d="M5 12v6.5A2.5 2.5 0 0 0 7.5 21h9a2.5 2.5 0 0 0 2.5-2.5V12" /></>,
  minus: <path d="M5 12h14" />,
  ruler: <><path d="M3.5 16.5 16.5 3.5l4 4-13 13z" /><path d="m7 13 2 2M10 10l1.5 1.5M13 7l2 2" /></>,
  scale: <><rect x="3.5" y="3.5" width="17" height="17" rx="4" /><path d="M8 9a5.5 5.5 0 0 1 8 0" /><path d="m12 9.5 1.5-2" /></>,
  drop: <path d="M12 3.5s6 6.6 6 11a6 6 0 0 1-12 0c0-4.4 6-11 6-11z" />,
  moon: <path d="M19.5 14.5A8 8 0 0 1 9.5 4.5a8 8 0 1 0 10 10z" />,
  cup: <><path d="M4.5 9h12v5a5 5 0 0 1-5 5h-2a5 5 0 0 1-5-5z" /><path d="M16.5 10.5h1.5a2.5 2.5 0 0 1 0 5h-1.8" /><path d="M8.5 3.5v2.5M12.5 3.5v2.5" /></>,
  leaf: <><path d="M5 19c0-9 5-14 15-14 0 10-5 15-14 15" /><path d="M5 19 13 11" /></>,
  target: <><circle cx="12" cy="12" r="8.5" /><circle cx="12" cy="12" r="4.5" /><circle cx="12" cy="12" r=".8" /></>,
  pill: <><rect x="2.8" y="8.5" width="18.4" height="7" rx="3.5" transform="rotate(-45 12 12)" /><path d="m9.5 9.5 5 5" /></>,
  flame: <path d="M12 21a6.5 6.5 0 0 0 6.5-6.5c0-4-3.5-6-3.5-10-2.5 1.5-4 4-4 6-1-1-1.5-2-1.5-3C7 9.5 5.5 12 5.5 14.5A6.5 6.5 0 0 0 12 21z" />,
  wave: <path d="M3 12c2-4 4-4 6 0s4 4 6 0 4-4 6 0" />,
}

export function Icon({ name, size = 22, stroke = 1.6, className, color }: { name: keyof typeof paths | string; size?: number; stroke?: number; className?: string; color?: string }) {
  return (
    <svg width={size} height={size} viewBox="0 0 24 24" fill="none" stroke={color ?? 'currentColor'} strokeWidth={stroke}
      strokeLinecap="round" strokeLinejoin="round" className={className} aria-hidden="true">
      {paths[name]}
    </svg>
  )
}

// Avatar colours come from the theme (--color-av1…5), so they read well in light and dark looks.
export function Avatar({ name, size = 44, gold = false }: { name: string; size?: number; gold?: boolean }) {
  const i = ([...name].reduce((s, ch) => s + ch.charCodeAt(0), 0) % 5) + 1
  const fg = `var(--color-av${i})`
  return (
    <span aria-hidden="true" className="inline-flex flex-none items-center justify-center rounded-full font-bold"
      style={{
        width: size, height: size, fontSize: size * 0.3,
        background: gold ? 'transparent' : `color-mix(in srgb, ${fg} 18%, var(--color-surface))`,
        color: gold ? 'var(--color-gold-light)' : `color-mix(in srgb, ${fg} 78%, var(--color-ink))`,
        border: gold ? '1px solid var(--color-gold)' : '2px solid var(--color-surface)',
      }}>
      {toInitials(name)}
    </span>
  )
}

// The Shaan Fitness logo on its dark tile, with the name beside it.
export function BrandMark({ suffix, size = 32, logo = true }: { suffix?: string; size?: number; logo?: boolean }) {
  return (
    <div className="flex min-w-0 items-center gap-2.5">
      {logo && <img src="/icon-192.png" alt="" width={size} height={size} className="flex-none rounded-[9px]" style={{ width: size, height: size }} />}
      <span className="brand truncate">Shaan <span className="brand-2">Fitness</span>{suffix ? ` · ${suffix}` : ''}</span>
    </div>
  )
}

export function RiskChip({ level }: { level: RiskLevel }) {
  if (level === 'green') return <span className="chip chip-green">On track</span>
  return <span className={`chip ${level === 'red' ? 'chip-red' : 'chip-amber'}`}>{level === 'red' ? 'At risk' : 'Watch'}</span>
}

export function Bar({ value, color }: { value: number; color?: string }) {
  return <div className="bar" role="presentation"><span style={{ width: `${Math.max(0, Math.min(100, value * 100))}%`, background: color }} /></div>
}

export function ScreenHeader({ title, right, sub, brand = 'Shaan Fitness' }: { title: ReactNode; right?: ReactNode; sub?: ReactNode; brand?: string }) {
  return (
    <header className="flex flex-col gap-3 px-5 pt-6 pb-2 lg:px-8 lg:pt-8">
      <div className="flex items-center justify-between gap-3 lg:hidden">
        <BrandMark suffix={brand === 'Shaan Fitness' ? undefined : brand} />
        {right}
      </div>
      <div className="flex items-end justify-between gap-3">
        <div className="flex min-w-0 flex-1 items-baseline justify-between gap-3 lg:justify-start lg:gap-4">
          <h1 className="title text-[40px] leading-none">{title}</h1>
          {sub && <div className="text-[13px] text-muted">{sub}</div>}
        </div>
        <div className="hidden lg:block">{right}</div>
      </div>
    </header>
  )
}

// Staff page header: title, the studio line under it, and the page's main actions.
export function PageHeader({ title, sub, actions }: { title: ReactNode; sub?: ReactNode; actions?: ReactNode }) {
  return (
    <header className="flex flex-col gap-4 px-5 pt-6 pb-1 lg:px-8 lg:pt-8">
      <div className="lg:hidden"><BrandMark /></div>
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div className="min-w-0">
          <h1 className="title text-[34px] leading-[1.05] lg:text-[38px]">{title}</h1>
          {sub && <div className="mt-1.5 text-[13px] text-muted">{sub}</div>}
        </div>
        {actions && <div className="flex flex-wrap items-center gap-2">{actions}</div>}
      </div>
    </header>
  )
}

export function Section({ title, action, children, id, className = '' }: { title?: ReactNode; action?: ReactNode; children: ReactNode; id?: string; className?: string }) {
  return (
    <section aria-labelledby={title ? id : undefined} className={`flex flex-col gap-3 px-5 pt-5 lg:px-8 ${className}`}>
      {title && (
        <div className="flex items-baseline justify-between gap-3">
          <h2 id={id} className="eyebrow">{title}</h2>
          {action}
        </div>
      )}
      {children}
    </section>
  )
}

export function Empty({ children }: { children: ReactNode }) {
  return <div className="card px-5 py-8 text-center text-[14px] text-muted">{children}</div>
}

/** While something loads: the rough shape of a list, which fades in only if loading takes a moment (no flash). */
export function Loading({ rows = 3 }: { rows?: number }) {
  return (
    <div className="loading-in flex flex-col gap-4 px-5 py-6 lg:px-8" role="status" data-loading>
      <span className="sr-only">{i18n.t('common.loading')}</span>
      {Array.from({ length: rows }, (_, i) => (
        <div key={i} className="flex items-center gap-3" aria-hidden="true">
          <span className="skeleton h-11 w-11 flex-none rounded-2xl" />
          <span className="flex flex-1 flex-col gap-2"><span className="skeleton h-3.5 rounded" style={{ width: `${72 - i * 14}%` }} /><span className="skeleton h-3 w-4/5 rounded" /></span>
        </div>
      ))}
    </div>
  )
}

/** A picture that fades in once it has loaded, instead of popping in. */
export function Pic({ src, alt, className, style, eager }: { src?: string; alt: string; className?: string; style?: React.CSSProperties; eager?: boolean }) {
  const [ok, setOk] = useState(false)
  return <img src={src} alt={alt} decoding="async" loading={eager ? 'eager' : 'lazy'} onLoad={() => setOk(true)} onError={() => setOk(true)}
    className={`transition-opacity duration-500 ${ok ? 'opacity-100' : 'opacity-0'} ${className ?? ''}`} style={style} />
}

// A bottom sheet on phones, a centred dialog on wider screens.
export function Sheet({ open, onClose, title, children, wide }: { open: boolean; onClose: () => void; title: string; children: ReactNode; wide?: boolean }) {
  const ref = useRef<HTMLDialogElement>(null)
  useEffect(() => {
    const d = ref.current
    if (!d) return
    if (open && !d.open) d.showModal()
    if (!open && d.open) d.close()
  }, [open])
  return (
    <dialog ref={ref} onClose={(e) => { if (e.target === e.currentTarget) onClose() }} aria-label={title}
      className={`m-0 mt-auto max-h-[92dvh] w-full max-w-none overflow-y-auto rounded-t-[22px] border border-line bg-surface p-0 text-ink backdrop:bg-black/70 sm:m-auto sm:rounded-[22px] ${wide ? 'sm:max-w-[680px]' : 'sm:max-w-[440px]'}`}>
      <div className="flex items-center justify-between gap-3 px-5 pt-5">
        <h2 className="title text-[26px]">{title}</h2>
        <button type="button" className="icon-btn" aria-label="Close" onClick={onClose}><Icon name="close" size={18} /></button>
      </div>
      <div className="px-5 pt-4 pb-6">{open && children}</div>
    </dialog>
  )
}

export function Toast({ message }: { message: string | null }) {
  return (
    <div aria-live="polite" className="pointer-events-none fixed inset-x-0 bottom-24 z-50 flex justify-center px-4 lg:bottom-8">
      {message && <div className="rounded-full border border-gold/40 bg-surface-3 px-5 py-3 text-[14px] font-semibold text-ink shadow-lg">{message}</div>}
    </div>
  )
}
