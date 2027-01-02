// Written by scripts/make-looks.py: change a style there, not here.
export type StyleId = 'forest' | 'clay' | 'relief' | 'coast' | 'bloom' | 'clinic' | 'volt' | 'aurora' | 'ember' | 'orbit' | 'ocean' | 'violet'
export const STYLES: { id: StyleId; name: string; about: string; swatch: string; tone: 'light' | 'dark' }[] = [
  {
    "id": "forest",
    "name": "Forest",
    "about": "Pale sage with fresh green, like a garden board.",
    "swatch": "linear-gradient(135deg,#E6EEE7 45%,#9BE36A 46% 72%,#06352B 73%)",
    "tone": "light"
  },
  {
    "id": "clay",
    "name": "Clay",
    "about": "Soft, rounded and friendly, in lilac and cream.",
    "swatch": "radial-gradient(circle at 32% 30%,#F4B5A3 0 20%,transparent 21%),radial-gradient(circle at 68% 66%,#6F4FC4 0 26%,transparent 27%),#DDD0F3",
    "tone": "light"
  },
  {
    "id": "relief",
    "name": "Relief",
    "about": "Cool white with raised and pressed shapes.",
    "swatch": "radial-gradient(circle at 50% 50%,#1C4FD0 0 22%,#F3F6FB 23% 40%,#CDD8E9 41%)",
    "tone": "light"
  },
  {
    "id": "coast",
    "name": "Coast",
    "about": "Cut paper: Kakinada’s sunrise, sea and palms.",
    "swatch": "radial-gradient(circle at 50% 46%,#FBE3A0 0 20%,transparent 21%),linear-gradient(180deg,#F5B895 0 56%,#3E8C93 57% 76%,#17535F 77%)",
    "tone": "light"
  },
  {
    "id": "bloom",
    "name": "Bloom",
    "about": "White, with orange, pink and purple cards.",
    "swatch": "linear-gradient(135deg,#F58A4B,#D63A86 52%,#6A45C4)",
    "tone": "light"
  },
  {
    "id": "clinic",
    "name": "Clear",
    "about": "Calm teal and white, for reading quickly.",
    "swatch": "linear-gradient(180deg,#2F7D88,#9CCBD0 55%,#FFFFFF 56%)",
    "tone": "light"
  },
  {
    "id": "volt",
    "name": "Volt",
    "about": "Light grey, black buttons, neon words.",
    "swatch": "linear-gradient(135deg,#12150F 50%,#C4FF3D 51%)",
    "tone": "light"
  },
  {
    "id": "aurora",
    "name": "Aurora",
    "about": "Silver glass with a soft rainbow edge.",
    "swatch": "conic-gradient(from 40deg,#9FE3F0,#C5B6FF,#FFC1E3,#FFE3B5,#9FE3F0)",
    "tone": "light"
  },
  {
    "id": "ember",
    "name": "Ember",
    "about": "Dark brown with a burnt orange glow.",
    "swatch": "radial-gradient(circle at 78% 20%,#FF9148,#6B3110 46%,#130C08 78%)",
    "tone": "dark"
  },
  {
    "id": "orbit",
    "name": "Orbit",
    "about": "Mission control: black, thin letters, signal colours.",
    "swatch": "radial-gradient(circle,#FF8552 0 9%,#08090B 10% 24%,#4C555F 25% 27%,#08090B 28% 44%,#4C555F 45% 47%,#08090B 48%)",
    "tone": "dark"
  },
  {
    "id": "ocean",
    "name": "Ocean",
    "about": "Deep navy and violet glass with sea green.",
    "swatch": "linear-gradient(135deg,#0E5A55,#0A1A33 48%,#4A2F92)",
    "tone": "dark"
  },
  {
    "id": "violet",
    "name": "Violet",
    "about": "Deep purple dusk with a soft lit line.",
    "swatch": "linear-gradient(140deg,#8B63F2,#34188A 55%,#130A33)",
    "tone": "dark"
  }
]
export const STYLE_FONTS: Record<StyleId, string[]> = {"forest": ["instrument"], "clay": ["nunito"], "relief": ["sora"], "coast": ["fraunces", "instrument"], "bloom": ["urbanist"], "clinic": [], "volt": ["outfit"], "aurora": ["instrument", "sora"], "ember": ["urbanist"], "orbit": ["urbanist"], "ocean": ["instrument"], "violet": ["instrument"]}
