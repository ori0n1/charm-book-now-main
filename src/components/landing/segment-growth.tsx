import { Link } from "@tanstack/react-router";
import { ArrowRight, BadgeCheck, CalendarCheck, CheckCircle2 } from "lucide-react";
import { LandingHeader } from "@/components/landing/landing-header";
import { LandingFooter } from "@/components/landing/landing-footer";
import { ProductDemo } from "@/components/landing/product-demo";
import { SegmentLinks } from "@/components/landing/segment-links";
import { APP_BRAND, CANONICAL_ORIGIN } from "@/lib/app-brand";
import { BELLZA_APP_ICON_512 } from "@/lib/brand-assets";
import { getBlogArticle } from "@/lib/blog";
import { PRICING_PLANS } from "@/lib/landing-content";
import { SEGMENT_GROWTH, type SegmentGrowth } from "@/lib/segment-growth";
import { serializeJsonForHtmlScript } from "@/lib/output-safety";

export function segmentHead(segment: SegmentGrowth) {
  const canonical = CANONICAL_ORIGIN + segment.path;
  const image = CANONICAL_ORIGIN + "/landing/product-2026/agenda-960.webp";
  return {
    meta: [
      { title: segment.title },
      { name: "description", content: segment.description },
      { name: "robots", content: "index,follow,max-image-preview:large" },
      { property: "og:title", content: segment.title },
      { property: "og:description", content: segment.description },
      { property: "og:type", content: "website" },
      { property: "og:locale", content: "pt_PT" },
      { property: "og:site_name", content: APP_BRAND.name },
      { property: "og:url", content: canonical },
      { property: "og:image", content: image },
      { name: "twitter:card", content: "summary_large_image" },
      { name: "twitter:title", content: segment.title },
      { name: "twitter:description", content: segment.description },
      { name: "twitter:image", content: image },
    ],
    links: [{ rel: "canonical", href: canonical }],
  };
}

function TrialLink({ className = "" }: { className?: string }) {
  return (
    <Link to="/signup" search={{ ref: undefined }} className={"public-btn-primary h-12 w-full px-6 sm:w-auto " + className}>
      Experimentar 14 dias grátis <ArrowRight className="size-4" aria-hidden="true" />
    </Link>
  );
}

export function SegmentGrowthPage({ segment }: { segment: SegmentGrowth }) {
  const canonical = CANONICAL_ORIGIN + segment.path;
  const breadcrumbSchema = {
    "@context": "https://schema.org", "@type": "BreadcrumbList",
    itemListElement: [
      { "@type": "ListItem", position: 1, name: "Início", item: CANONICAL_ORIGIN + "/" },
      { "@type": "ListItem", position: 2, name: segment.nav, item: canonical },
    ],
  };
  const pageSchema = {
    "@context": "https://schema.org", "@type": "WebPage", url: canonical, name: segment.title,
    description: segment.description, inLanguage: "pt-PT",
    isPartOf: { "@type": "WebSite", name: APP_BRAND.name, url: CANONICAL_ORIGIN },
    publisher: { "@type": "Organization", name: APP_BRAND.name, url: CANONICAL_ORIGIN, logo: CANONICAL_ORIGIN + BELLZA_APP_ICON_512 },
  };
  return (
    <div className="public-shell public-site-theme public-landing-theme min-h-screen overflow-x-hidden" data-growth-segment={segment.path}>
      <script type="application/ld+json" dangerouslySetInnerHTML={{ __html: serializeJsonForHtmlScript(breadcrumbSchema) }} />
      <script type="application/ld+json" dangerouslySetInnerHTML={{ __html: serializeJsonForHtmlScript(pageSchema) }} />
      <LandingHeader brandTone="light" />
      <main>
        <section className="public-hero-section public-landing-hero">
          <div className="mx-auto max-w-7xl px-4 pt-5 sm:px-6">
            <nav aria-label="Localização" className="flex flex-wrap items-center gap-2 text-xs font-semibold text-muted-foreground">
              <Link to="/">Início</Link><span aria-hidden="true">/</span><span aria-current="page">{segment.nav}</span>
            </nav>
          </div>
          <div className="mx-auto grid max-w-7xl items-center gap-9 px-4 pb-14 pt-8 sm:px-6 lg:grid-cols-[0.88fr_1.12fr] lg:gap-14 lg:pb-20 lg:pt-12">
            <div className="min-w-0">
              <div className="public-landing-eyebrow"><CalendarCheck className="size-3.5 shrink-0 text-accent" aria-hidden="true" /><span>{segment.label}</span></div>
              <h1 className="mt-5 max-w-[42rem] text-balance text-[clamp(2.4rem,9vw,3.6rem)] font-semibold leading-[1.03] tracking-[-0.045em] lg:text-[clamp(3.2rem,4.4vw,4.5rem)]">{segment.h1}</h1>
              <p className="mt-5 max-w-[38rem] text-pretty text-base leading-relaxed text-muted-foreground sm:text-lg">{segment.intro}</p>
              <div className="mt-7"><TrialLink /></div>
              <ul className="public-hero-assurances" aria-label="Condições do período experimental">
                {["Sem cartão", "Sem fidelização", "Continue no Free"].map(item => <li key={item}><BadgeCheck className="size-4 shrink-0" aria-hidden="true" />{item}</li>)}
              </ul>
            </div>
            <div className="min-w-0">
              <ProductDemo variant="agenda" loading="eager" />
              <p className="mt-3 text-xs text-muted-foreground">Interface real Bellza em conta de demonstração, com dados fictícios.</p>
            </div>
          </div>
        </section>

        <section className="mx-auto max-w-7xl px-4 py-14 sm:px-6 sm:py-20">
          <p className="public-section-label">Uma agenda ao serviço do seu negócio</p>
          <h2 className="mt-3 max-w-4xl text-balance text-3xl font-semibold tracking-tight sm:text-4xl">{segment.painTitle}</h2>
          <p className="mt-4 max-w-3xl text-base leading-relaxed text-muted-foreground">{segment.pain}</p>
          <div className="mt-8 grid gap-4 md:grid-cols-3">
            {segment.benefits.map(([title, desc]) => <article key={title} className="public-card min-w-0 p-6"><CheckCircle2 className="size-5 text-accent" aria-hidden="true" /><h3 className="mt-4 text-lg font-semibold tracking-tight">{title}</h3><p className="mt-3 text-sm leading-relaxed text-muted-foreground">{desc}</p></article>)}
          </div>
        </section>

        <section className="public-benefits-section py-14 sm:py-20">
          <div className="mx-auto grid max-w-7xl gap-8 px-4 sm:px-6 lg:grid-cols-[0.82fr_1.18fr] lg:gap-14">
            <div><p className="public-section-label">Guia para começar</p><h2 className="mt-3 text-3xl font-semibold tracking-tight sm:text-4xl">{segment.workflowTitle}</h2><p className="mt-4 text-muted-foreground">Use estas etapas para organizar a primeira semana. Comece com a sua disponibilidade real e reveja as primeiras marcações antes de expandir.</p></div>
            <ol className="public-process-list">{segment.workflow.map(([title, desc], index) => <li key={title} className="public-process-step"><span aria-hidden="true">0{index + 1}</span><div className="min-w-0"><h3 className="font-semibold">{title}</h3><p className="mt-1 text-sm leading-relaxed text-muted-foreground">{desc}</p></div></li>)}</ol>
          </div>
        </section>

        <section className="mx-auto max-w-7xl px-4 py-14 sm:px-6 sm:py-20">
          <p className="public-section-label">Planos mensais Bellza</p><h2 className="mt-3 text-3xl font-semibold tracking-tight">Escolha quando estiver pronto</h2>
          <div className="mt-7 grid gap-4 md:grid-cols-3">{PRICING_PLANS.map(plan => <article key={plan.id} className="public-card p-6"><h3 className="font-semibold">{plan.name}</h3><p className="mt-2 text-3xl font-semibold tracking-tight">{plan.monthlyPrice}<span className="text-xs font-normal text-muted-foreground">/mês</span></p><p className="mt-3 text-sm leading-relaxed text-muted-foreground">{plan.tagline}</p><ul className="mt-4 space-y-2 text-sm text-muted-foreground">{plan.features.map(feature => <li key={feature} className="flex items-start gap-2"><CheckCircle2 className="mt-0.5 size-4 shrink-0 text-accent" aria-hidden="true" /><span>{feature}</span></li>)}</ul></article>)}</div>
          <p className="mt-4 text-sm text-muted-foreground">Lembretes WhatsApp no Premium, sujeitos à franquia contratada. <a href="/#planos" className="font-semibold underline">Consulte os preços e condições atuais.</a></p>
        </section>

        <section className="mx-auto max-w-4xl px-4 pb-14 sm:px-6 sm:pb-20" aria-labelledby="segment-faq">
          <p className="public-section-label">Perguntas de proprietários de espaços</p><h2 id="segment-faq" className="mt-3 text-3xl font-semibold tracking-tight">Perguntas frequentes</h2>
          <div className="mt-5 grid gap-4">{segment.faqs.map(([q, a]) => <article className="public-card p-5 sm:p-6" key={q}><h3 className="font-semibold">{q}</h3><p className="mt-2 text-sm leading-relaxed text-muted-foreground">{a}</p></article>)}</div>
        </section>

        <section className="mx-auto max-w-7xl px-4 pb-14 sm:px-6 sm:pb-20" aria-label="Guias Bellza">
          <p className="public-section-label">Aprenda com o Blog</p><h2 className="mt-3 text-2xl font-semibold tracking-tight">Guias úteis para o seu espaço</h2>
          <div className="mt-5 grid gap-4 md:grid-cols-3">{segment.articles.map(slug => { const article = getBlogArticle(slug); return article ? <a href={article.url} key={slug} className="public-card block p-5 hover:border-accent/70"><h3 className="font-semibold">{article.title}</h3><p className="mt-2 text-sm leading-relaxed text-muted-foreground">{article.description}</p><span className="mt-3 inline-flex items-center gap-2 text-sm font-semibold">Ler guia <ArrowRight className="size-4" /></span></a> : null; })}</div>
          <Link to="/blog" className="public-btn-secondary mt-5 h-11 px-5">Ver todos os artigos</Link>
        </section>

        <section className="mx-auto max-w-7xl px-4 pb-12 sm:px-6">
          <div className="public-card public-final-cta p-6 text-center sm:p-10"><h2 className="text-balance text-3xl font-semibold tracking-tight">Crie o seu link de reservas.</h2><p className="mx-auto mt-3 max-w-2xl text-muted-foreground">Experimente o Premium durante 14 dias, sem cartão, e veja como a agenda se adapta ao seu espaço.</p><div className="mt-6"><TrialLink /></div></div>
        </section>
        <SegmentLinks segments={SEGMENT_GROWTH.filter(item => item.path !== segment.path)} label="Outros tipos de espaço" />
      </main>
      <LandingFooter brandTone="light" />
    </div>
  );
}
