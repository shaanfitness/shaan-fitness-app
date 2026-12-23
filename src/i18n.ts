import i18n from 'i18next'
import { initReactI18next } from 'react-i18next'

// The website reads only the chosen language from here; the app's words live in strings.ts and load with the app.

let saved: string | null = null
try { saved = localStorage.getItem('sf.lang') } catch { saved = null }

i18n.use(initReactI18next).init({
  resources: { en: { translation: {} }, te: { translation: {} } },
  lng: saved === 'te' ? 'te' : 'en',
  fallbackLng: 'en',
  interpolation: { escapeValue: false },
})
// The page's language follows the saved choice from the start (Telugu letters and headings need it).
if (saved === 'te' && typeof document !== 'undefined') document.documentElement.lang = 'te'

// The app's Telugu words load on demand (strings.ts registers how); the website's are always here.
let teLoader: (() => Promise<void>) | null = null
export function registerTeLoader(fn: () => Promise<void>) { teLoader = fn }

export function setLanguage(lang: 'en' | 'te') {
  if (lang === 'te' && teLoader) void teLoader().then(() => i18n.changeLanguage('te'))
  else i18n.changeLanguage(lang)
  document.documentElement.lang = lang
  try { localStorage.setItem('sf.lang', lang) } catch { /* private mode: keep it for this visit only */ }
}

export default i18n
