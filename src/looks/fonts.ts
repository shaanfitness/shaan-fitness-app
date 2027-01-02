// Each style's letters load only when it's worn.
const LOAD: Record<string, () => Promise<unknown>> = {
  instrument: () => import('@fontsource-variable/instrument-sans'), nunito: () => import('@fontsource-variable/nunito'), urbanist: () => import('@fontsource-variable/urbanist'),
  fraunces: () => import('@fontsource-variable/fraunces'), outfit: () => import('@fontsource-variable/outfit'), sora: () => import('@fontsource-variable/sora'),
}
export const loadFonts = (names: string[]) => { for (const n of names) void LOAD[n]?.() }
