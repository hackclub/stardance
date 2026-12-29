import { Controller } from "@hotwired/stimulus";
import { downloadBento } from "../lib/bento_renderer.js";

export default class extends Controller {
  static targets = [
    "slide",
    "counter",
    "dot",
    "previous",
    "next",
    "bento",
    "downloadButton",
  ];

  connect() {
    this.activeIndex = 0;
    this.touchStartX = null;
    this.autoAdvanceMs = 7000;
    this.paused = new Set();

    this.abort = new AbortController();
    const on = (target, type, handler, opts) =>
      target.addEventListener(type, handler, {
        signal: this.abort.signal,
        ...opts,
      });

    on(document, "keydown", (e) => this.onKeydown(e));
    on(this.element, "touchstart", (e) => this.onTouchStart(e), {
      passive: true,
    });
    on(this.element, "touchend", (e) => this.onTouchEnd(e), { passive: true });
    on(
      this.element,
      "pointerenter",
      (e) => e.pointerType !== "touch" && this.setPause("hover", true),
    );
    on(
      this.element,
      "pointerleave",
      (e) => e.pointerType !== "touch" && this.setPause("hover", false),
    );
    on(this.element, "focusin", () => this.setPause("focus", true));
    on(this.element, "focusout", (e) => {
      if (!this.element.contains(e.relatedTarget))
        this.setPause("focus", false);
    });

    this.show(0);
  }

  disconnect() {
    this.stopAutoAdvance();
    this.abort.abort();
  }

  previous() {
    this.show(this.activeIndex - 1, { focus: true });
  }

  next() {
    this.show(this.activeIndex + 1, { focus: true });
  }

  goTo(event) {
    this.show(Number(event.currentTarget.dataset.index), { focus: true });
  }

  show(index, { focus = false } = {}) {
    const lastIndex = this.slideTargets.length - 1;
    if (lastIndex < 0) return;

    const nextIndex = Math.max(0, Math.min(index, lastIndex));
    this.activeIndex = nextIndex;

    this.slideTargets.forEach((slide, i) => (slide.hidden = i !== nextIndex));

    if (this.hasCounterTarget) {
      this.counterTarget.textContent = `${String(nextIndex + 1).padStart(2, "0")} / ${String(this.slideTargets.length).padStart(2, "0")}`;
    }

    this.dotTargets.forEach((dot, i) => {
      dot.classList.toggle("wrapped-page__dot--active", i === nextIndex);
      dot.setAttribute("aria-current", i === nextIndex ? "step" : "false");
    });

    [
      [this.previousTargets, nextIndex === 0],
      [this.nextTargets, nextIndex === lastIndex],
    ].forEach(([buttons, disabled]) =>
      buttons.forEach((b) => {
        b.disabled = disabled;
        b.classList.toggle("action-btn--disabled", disabled);
      }),
    );

    const activeSlide = this.slideTargets[nextIndex];
    activeSlide.scrollTop = 0;

    if (focus) {
      const heading = activeSlide.querySelector("h1, h2");
      heading?.setAttribute("tabindex", "-1");
      heading?.focus({ preventScroll: true });
    }

    this.updateAutoAdvance();
  }

  onKeydown(event) {
    const dir = { ArrowRight: 1, ArrowLeft: -1 }[event.key];
    if (
      !dir ||
      event.defaultPrevented ||
      event.metaKey ||
      event.ctrlKey ||
      event.altKey ||
      ["INPUT", "TEXTAREA", "SELECT"].includes(event.target.tagName) ||
      event.target.isContentEditable
    )
      return;

    event.preventDefault();
    this.show(this.activeIndex + dir, { focus: true });
  }

  onTouchStart(event) {
    this.setPause("touch", true);
    this.touchStartX = event.target.closest(".wrapped-page__table-wrap")
      ? null
      : (event.changedTouches[0]?.screenX ?? null);
  }

  onTouchEnd(event) {
    if (this.touchStartX === null) return;

    const deltaX =
      (event.changedTouches[0]?.screenX ?? this.touchStartX) - this.touchStartX;
    this.touchStartX = null;

    if (Math.abs(deltaX) < 50) return;
    deltaX < 0 ? this.next() : this.previous();
  }

  setPause(reason, on) {
    this.paused[on ? "add" : "delete"](reason);
    this.updateAutoAdvance();
  }

  updateAutoAdvance() {
    this.stopAutoAdvance();
    if (
      this.paused.size ||
      window.matchMedia("(prefers-reduced-motion: reduce)").matches ||
      this.activeIndex >= this.slideTargets.length - 1
    )
      return;

    this.autoAdvanceTimer = window.setTimeout(
      () => this.show(this.activeIndex + 1),
      this.autoAdvanceMs,
    );
  }

  stopAutoAdvance() {
    window.clearTimeout(this.autoAdvanceTimer);
    this.autoAdvanceTimer = null;
  }

  async downloadBento() {
    if (!this.hasBentoTarget) return;

    const button = this.downloadButtonTargets[0];
    const label = button?.querySelector(".action-btn__label");
    const originalLabel = label?.textContent;
    if (button) button.disabled = true;
    if (label) label.textContent = "Preparing...";

    try {
      await downloadBento(this.bentoTarget);
    } finally {
      if (button) button.disabled = false;
      if (label) label.textContent = originalLabel;
    }
  }
}
