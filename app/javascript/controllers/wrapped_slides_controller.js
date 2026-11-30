import { Controller } from "@hotwired/stimulus";
import { downloadBento } from "../lib/bento_renderer.js";

// Presents the Wrapped sections as a single deck: one visible slide at a time,
// with dot/arrow/keyboard/swipe navigation. Slides are hidden rather than
// translated so only the active one is in the accessibility tree.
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
    this.hovering = false;
    this.focusWithin = false;
    this.touchPaused = false;

    this.onKeydown = this.onKeydown.bind(this);
    this.onTouchStart = this.onTouchStart.bind(this);
    this.onTouchEnd = this.onTouchEnd.bind(this);
    this.onPointerEnter = this.onPointerEnter.bind(this);
    this.onPointerLeave = this.onPointerLeave.bind(this);
    this.onFocusIn = this.onFocusIn.bind(this);
    this.onFocusOut = this.onFocusOut.bind(this);

    document.addEventListener("keydown", this.onKeydown);
    this.element.addEventListener("touchstart", this.onTouchStart, {
      passive: true,
    });
    this.element.addEventListener("touchend", this.onTouchEnd, {
      passive: true,
    });
    this.element.addEventListener("pointerenter", this.onPointerEnter);
    this.element.addEventListener("pointerleave", this.onPointerLeave);
    this.element.addEventListener("focusin", this.onFocusIn);
    this.element.addEventListener("focusout", this.onFocusOut);

    this.show(0);
  }

  disconnect() {
    this.stopAutoAdvance();
    document.removeEventListener("keydown", this.onKeydown);
    this.element.removeEventListener("touchstart", this.onTouchStart);
    this.element.removeEventListener("touchend", this.onTouchEnd);
    this.element.removeEventListener("pointerenter", this.onPointerEnter);
    this.element.removeEventListener("pointerleave", this.onPointerLeave);
    this.element.removeEventListener("focusin", this.onFocusIn);
    this.element.removeEventListener("focusout", this.onFocusOut);
  }

  previous() {
    this.show(this.activeIndex - 1, { focus: true });
  }

  next() {
    this.show(this.activeIndex + 1, { focus: true });
  }

  goTo(event) {
    const index = Number(event.currentTarget.dataset.index);
    this.show(index, { focus: true });
  }

  show(index, { focus = false } = {}) {
    const lastIndex = this.slideTargets.length - 1;
    if (lastIndex < 0) return;

    const nextIndex = Math.max(0, Math.min(index, lastIndex));
    this.activeIndex = nextIndex;

    this.slideTargets.forEach((slide, slideIndex) => {
      slide.hidden = slideIndex !== nextIndex;
    });

    if (this.hasCounterTarget) {
      this.counterTarget.textContent = `${String(nextIndex + 1).padStart(2, "0")} / ${String(this.slideTargets.length).padStart(2, "0")}`;
    }

    this.dotTargets.forEach((dot, dotIndex) => {
      const active = dotIndex === nextIndex;
      dot.classList.toggle("wrapped-page__dot--active", active);
      dot.setAttribute("aria-current", active ? "step" : "false");
    });

    this.updateButton(
      this.hasPreviousTarget ? this.previousTarget : null,
      nextIndex === 0,
    );
    this.updateButton(
      this.hasNextTarget ? this.nextTarget : null,
      nextIndex === lastIndex,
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

  updateButton(button, disabled) {
    if (!button) return;
    button.disabled = disabled;
    button.classList.toggle("action-btn--disabled", disabled);
  }

  onKeydown(event) {
    if (
      event.defaultPrevented ||
      event.metaKey ||
      event.ctrlKey ||
      event.altKey
    )
      return;
    if (["INPUT", "TEXTAREA", "SELECT"].includes(event.target.tagName)) return;
    if (event.target.isContentEditable) return;

    if (event.key === "ArrowRight") {
      event.preventDefault();
      this.next();
    } else if (event.key === "ArrowLeft") {
      event.preventDefault();
      this.previous();
    }
  }

  onTouchStart(event) {
    // Once someone touches the deck they're reading it at their own pace.
    this.touchPaused = true;
    this.stopAutoAdvance();
    if (event.target.closest(".wrapped-page__table-wrap")) {
      this.touchStartX = null;
      return;
    }
    this.touchStartX = event.changedTouches[0]?.screenX ?? null;
  }

  onTouchEnd(event) {
    if (this.touchStartX === null) return;

    const deltaX =
      (event.changedTouches[0]?.screenX ?? this.touchStartX) - this.touchStartX;
    this.touchStartX = null;

    if (Math.abs(deltaX) < 50) return;
    if (deltaX < 0) this.next();
    else this.previous();
  }

  onPointerEnter(event) {
    if (event.pointerType === "touch") return;
    this.hovering = true;
    this.stopAutoAdvance();
  }

  onPointerLeave(event) {
    if (event.pointerType === "touch") return;
    this.hovering = false;
    this.updateAutoAdvance();
  }

  onFocusIn() {
    this.focusWithin = true;
    this.stopAutoAdvance();
  }

  onFocusOut(event) {
    if (this.element.contains(event.relatedTarget)) return;
    this.focusWithin = false;
    this.updateAutoAdvance();
  }

  updateAutoAdvance() {
    if (this.hovering || this.focusWithin || this.touchPaused) {
      this.stopAutoAdvance();
    } else {
      this.startAutoAdvance();
    }
  }

  startAutoAdvance() {
    this.stopAutoAdvance();
    if (this.hovering || this.focusWithin || this.touchPaused) return;
    if (window.matchMedia("(prefers-reduced-motion: reduce)").matches) return;
    if (this.activeIndex >= this.slideTargets.length - 1) return;

    this.autoAdvanceTimer = window.setTimeout(() => {
      if (this.activeIndex < this.slideTargets.length - 1) {
        // No focus move: moving focus here would pause the timer every slide.
        this.show(this.activeIndex + 1);
      }
    }, this.autoAdvanceMs);
  }

  stopAutoAdvance() {
    if (this.autoAdvanceTimer) {
      window.clearTimeout(this.autoAdvanceTimer);
      this.autoAdvanceTimer = null;
    }
  }

  async downloadBento() {
    if (!this.hasBentoTarget) return;

    const button = this.hasDownloadButtonTarget
      ? this.downloadButtonTarget
      : null;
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
