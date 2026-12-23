/** While a page's own code arrives (each page loads when first opened): the page's outline, so nothing jumps. */
export function PageLoading() {
  return (
    <div className="px-5 pt-6 lg:px-8" role="status" aria-label="Loading">
      <div className="h-8 w-56 animate-pulse rounded-lg bg-surface-2" />
      <div className="mt-3 h-4 w-80 max-w-full animate-pulse rounded bg-surface-2" />
      <div className="mt-6 grid gap-3 sm:grid-cols-2 lg:grid-cols-3">{[0, 1, 2].map((i) => <div key={i} className="h-28 animate-pulse rounded-2xl bg-surface-2" />)}</div>
    </div>
  )
}
