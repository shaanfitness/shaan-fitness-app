import i18n from '../i18n'

/** A meal's name in the app's language. Meals are saved in English (coaches read them); unknown names show as saved. */
export const mealName = (m: string | null | undefined) => (m ? i18n.t(`mealName.${m}`, { defaultValue: m }) : '')
