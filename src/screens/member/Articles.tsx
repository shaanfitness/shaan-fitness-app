import { useTranslation } from 'react-i18next'
import { Link } from 'react-router-dom'
import { GUIDES } from '../../site/guides'
import { Icon } from '../../components/ui'
import { useSwitches } from '../../lib/switches'
import { Notice } from '../../components/controls'

/** App Permission › Articles Section (part 83): the gym's own guides from the website, to read in the app. */
export function MemberArticles() {
  const { t, i18n } = useTranslation()
  const on = useSwitches().app('allow_ydl_articles')
  const lang = i18n.language === 'te' ? 'te' : 'en'
  return (
    <div className="flex flex-col gap-4 px-5 pt-6 pb-6 lg:mx-auto lg:max-w-[640px]">
      <Link to="/app/profile" className="flex items-center gap-1 self-start text-[13px] font-semibold no-underline lg:hidden"><Icon name="chevronLeft" size={16} />{t('app.back')}</Link>
      <h1 className="title text-[36px]">{t('articles.title')}</h1>
      {!on ? <Notice>{t('articles.off')}</Notice> : (
        <>
          <p className="m-0 text-[14px] text-muted">{t('articles.sub')}</p>
          <ul className="m-0 flex list-none flex-col gap-3 p-0" data-articles>
            {GUIDES.filter((g) => g.id !== 'gym').map((g) => (
              <li key={g.id}><a href={g.path} className="card flex items-center gap-3 p-4 text-ink no-underline">
                <span className="min-w-0 flex-1"><b className="block text-[16px]">{g.copy[lang].h1}</b><span className="mt-1 block text-[13px] text-muted">{g.copy[lang].desc}</span></span>
                <Icon name="chevronRight" size={16} /></a></li>
            ))}
          </ul>
        </>
      )}
    </div>
  )
}
