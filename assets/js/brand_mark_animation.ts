const ANIMATIONS = [
  "peek",
  "wobble",
  "hop",
  "sidestep",
  "spin",
  "flip",
  "puzzle",
  "drop",
  "transporter",
] as const;
const MIN_DELAY_MS = 8_000;
const MAX_DELAY_MS = 30_000;

// Now and then, and whenever it is clicked, makes a .brand-mark's minion duck, wobble, hop, sidestep,
// spin, flip, drop from the sky, beam out and back in a transporter shimmer or shuffle like a
// sliding-tile puzzle inside its box, by setting data-animation until the moving copy's animation ends.
// A click on the minion plays an animation instead of following the surrounding link.
// Returns a cleanup function.
export function animateBrandMark(mark: HTMLElement): () => void {
  const moving = mark.querySelector(".brand-window img");
  let timer: number | undefined;
  const play = () => {
    // The CSS turns the animations off then, so animationend would never clear data-animation.
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    const choices = ANIMATIONS.filter((a) => a !== mark.dataset.lastAnimation);
    const animation = choices[Math.floor(Math.random() * choices.length)];
    mark.dataset.animation = mark.dataset.lastAnimation = animation;
  };
  const schedule = () => {
    timer = window.setTimeout(
      play,
      MIN_DELAY_MS + Math.random() * (MAX_DELAY_MS - MIN_DELAY_MS),
    );
  };
  const onClick = (event: MouseEvent) => {
    event.preventDefault();
    event.stopPropagation();
    if (mark.dataset.animation) return;
    window.clearTimeout(timer);
    play();
  };
  const onAnimationEnd = () => {
    delete mark.dataset.animation;
    schedule();
  };
  moving?.addEventListener("animationend", onAnimationEnd);
  mark.addEventListener("click", onClick);
  schedule();
  return () => {
    window.clearTimeout(timer);
    moving?.removeEventListener("animationend", onAnimationEnd);
    mark.removeEventListener("click", onClick);
    delete mark.dataset.animation;
  };
}

export const BrandMarkHook = {
  mounted(this: { el: HTMLElement; stop?: () => void }) {
    this.stop = animateBrandMark(this.el);
  },
  destroyed(this: { stop?: () => void }) {
    this.stop?.();
  },
};
