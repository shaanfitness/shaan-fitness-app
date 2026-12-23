import { useLocation } from 'react-router-dom'
import { pageForPath } from './content'
import { NotFoundPage, SitePage } from './pages'

// A website page opened from inside the app (or an unknown address): loaded only then, so the app's own code stays
// free of the website's.
export default function SiteOrNotFound() {
  const { pathname } = useLocation()
  const id = pageForPath(pathname)
  return id ? <SitePage id={id} /> : <NotFoundPage />
}
