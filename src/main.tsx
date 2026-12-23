import { StrictMode, startTransition } from 'react'
import { createRoot, hydrateRoot } from 'react-dom/client'
import { BrowserRouter } from 'react-router-dom'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import './styles.css'
// The website's styles come with the first file, so its pages (finished HTML from the build) show styled at once.
import './site/site.css'
import i18n from './i18n'
import { Suspense, type ComponentType } from 'react'
import { ScrollToTop } from './ScrollToTop'
import { AuthProvider } from './auth'
import { ThemeProvider } from './theme'
import { ToastProvider } from './components/toast'
import { registerServiceWorker } from './lib/install'
import { installHaptics } from './lib/haptics'
import { normalizeSite, type SiteInfo } from './db/site'

const queryClient = new QueryClient({
  defaultOptions: { queries: { staleTime: 30_000, refetchOnWindowFocus: false, retry: 1 } },
})

// Website pages arrive as finished HTML with the gym's details from the build (scripts/prerender.mjs).
// Those details seed the page, marked old so the live ones load straight after.
const seed = (window as { __SITE__?: SiteInfo | null }).__SITE__
if (seed !== undefined) queryClient.setQueryData(['site'], normalizeSite(seed), { updatedAt: 0 })

registerServiceWorker()
installHaptics()

const tree = (Top: ComponentType) => (
  <StrictMode>
    <QueryClientProvider client={queryClient}>
      <AuthProvider>
        <ThemeProvider>
          <ToastProvider>
            <BrowserRouter>
              <Top />
            </BrowserRouter>
          </ToastProvider>
        </ThemeProvider>
      </AuthProvider>
    </QueryClientProvider>
  </StrictMode>
)

// Website pages (finished HTML from the build) load the website first; the app's addresses (log in, member app, coach,
// the CRM) load the app straight away, without the website's code.
const root = document.getElementById('root')!
const prerendered = document.documentElement.dataset.prerendered === '1' && !!root.firstElementChild
function AppTop({ App }: { App: ComponentType }) {
  return (
    <>
      <ScrollToTop />
      <Suspense fallback={<div className="grid min-h-dvh place-items-center bg-ground text-[14px] text-muted" role="status">Loading…</div>}><App /></Suspense>
    </>
  )
}
if (prerendered) {
  void import('./Root').then(({ default: Root }) => {
    // The HTML is in English: pick it up where it is, unless this visitor reads the site in Telugu.
    // Hydrating as a transition lets the browser answer taps in between, instead of one long freeze on big pages.
    if (i18n.language === 'en') startTransition(() => { hydrateRoot(root, tree(Root)) })
    else createRoot(root).render(tree(Root))
  })
} else {
  void import('./App').then(({ default: App }) => { createRoot(root).render(tree(() => <AppTop App={App} />)) })
}
