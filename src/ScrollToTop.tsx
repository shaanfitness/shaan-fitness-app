import { useEffect } from 'react'
import { useLocation } from 'react-router-dom'

/** Each new page opens at the top (or at its #section). */
export function ScrollToTop() {
  const { pathname, hash } = useLocation()
  useEffect(() => {
    if (hash) document.getElementById(hash.slice(1))?.scrollIntoView()
    else window.scrollTo(0, 0)
  }, [pathname, hash])
  return null
}
