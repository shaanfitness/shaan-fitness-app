/** The name to use for a client: "M. Surya" is Surya, not "M.". */
export const callName = (first: string | null | undefined, full: string | null | undefined) => {
  const f = (first ?? '').trim()
  if (f && !/^[A-Za-z]{1,2}\.?$/.test(f)) return f
  return (full ?? '').split(/\s+/).find((w) => w && !/^[A-Za-z]{1,2}\.?$/.test(w)) ?? (f || 'them')
}
