import { DEMO_VIDEO, DEMO_VIDEO_READY } from "../../constants";
import { HeroCarousel } from "./hero-carousel";
import { CtaBlock, Eyebrow } from "./primitives";

export function Hero() {
  // DOM order is headline-then-specimen, so on a phone the H1 + sign-up CTA
  // paint first (above the fold); the two-column desktop layout keeps the text
  // on the left and the specimen on the right.
  return (
    <section className="grid grid-cols-1 items-center gap-10 pt-8 pb-16 sm:gap-12 sm:pt-10 lg:grid-cols-[1.05fr_0.95fr] lg:gap-16 lg:pt-16 lg:pb-24">
      <div>
        <Eyebrow>The life-context engine</Eyebrow>
        <h1 className="mt-5 font-display text-[clamp(2.75rem,8.5vw,5rem)] leading-[0.98] tracking-[-0.02em] text-balance text-[var(--color-ink)]">
          Your life,{" "}
          <em className="italic text-[var(--color-accent)]">in context.</em>
        </h1>
        <p className="mt-6 max-w-xl text-[16px] leading-relaxed text-pretty text-[var(--fg-muted)] sm:mt-7 sm:text-[17px]">
          Capture anything — links, photos, notes, repositories, videos,
          documents, voice memos — and Lesswhelmed drafts a clean, organized post into
          your private catalog. Every capture becomes private context about your
          life, and the longer you use it, the more it understands.
        </p>
        <div className="mt-8 sm:mt-9">
          <CtaBlock />
        </div>
      </div>

      <div>
        <HeroMedia />
      </div>
    </section>
  );
}

// The hero artifact, framed as a catalog specimen. By default it's an
// auto-cycling carousel of real in-app screenshots (HeroCarousel). Flip
// DEMO_VIDEO_READY in constants.ts to fall back to the legacy looping video.
function HeroMedia() {
  if (!DEMO_VIDEO_READY) {
    return <HeroCarousel />;
  }
  return (
    <figure className="paper-card mx-auto w-full max-w-[360px] p-3">
      <figcaption className="hairline-b flex items-center justify-between gap-3 pb-2 font-mono text-[10px] uppercase tracking-[0.2em] text-[var(--fg-subtle)]">
        <span>Specimen · Demo</span>
        <span className="text-[var(--color-accent)]">Capture → Context</span>
      </figcaption>
      <div className="relative mt-3 aspect-[1320/2868] w-full overflow-hidden bg-[var(--color-paper-sunken)]">
        <video
          className="h-full w-full object-cover"
          aria-label="Product demo: capture to catalog"
          poster={DEMO_VIDEO.poster}
          autoPlay
          muted
          loop
          playsInline
          preload="metadata"
        >
          <source src={DEMO_VIDEO.webm} type="video/webm" />
          <source src={DEMO_VIDEO.mp4} type="video/mp4" />
        </video>
      </div>
    </figure>
  );
}
