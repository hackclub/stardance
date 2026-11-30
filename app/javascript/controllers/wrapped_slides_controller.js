import { Controller } from "@hotwired/stimulus";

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
      await this.renderBentoImage();
    } finally {
      if (button) button.disabled = false;
      if (label) label.textContent = originalLabel;
    }
  }

  async renderBentoImage() {
    if (document.fonts) {
      await document.fonts.load('700 18px "Exo 2"');
      await document.fonts.load('500 18px "Exo 2"');
    }

    const cells = Array.from(
      this.bentoTarget.querySelectorAll(".wrapped-page__bento-cell"),
    ).map((cell) => {
      const valueNode = cell.querySelector(".wrapped-page__bento-value");
      const labelNode = cell.querySelector(".wrapped-page__bento-label");
      const activity = cell.hasAttribute("data-wrapped-bento-activity");
      return {
        label: labelNode?.textContent?.trim() || "",
        value: valueNode?.textContent?.trim() || "",
        feature: cell.classList.contains("wrapped-page__bento-cell--feature"),
        activity: activity,
        summary: activity ? cell.dataset.wrappedBentoSummary || "" : "",
        days: activity ? JSON.parse(cell.dataset.wrappedBentoDays || "[]") : [],
      };
    });
    const width = 960;
    const padding = 48;
    const gap = 18;
    const cols = 3;
    const cellWidth = (width - padding * 2 - gap * (cols - 1)) / cols;
    const smallHeight = 104;
    const headerHeight = 140;
    const normalCount = cells.filter((cell) => !cell.activity).length;
    const rows = Math.ceil((normalCount + 4) / cols);
    const gridHeight = rows * smallHeight + (rows - 1) * gap;
    const height = padding * 2 + headerHeight + gridHeight;
    const canvas = document.createElement("canvas");
    canvas.width = width;
    canvas.height = height;
    const ctx = canvas.getContext("2d");

    const styles = getComputedStyle(document.documentElement);
    const color = (name) => styles.getPropertyValue(name).trim();
    const palette = {
      bg: color("--color-set-1-bg"),
      surface: color("--color-set-2-bg"),
      surfaceAlt: color("--color-set-3-bg"),
      muted: color("--color-set-2-fg-secondary"),
      textMuted: color("--color-set-3-fg-secondary"),
      offWhite: color("--color-brand-off-white"),
      mint: color("--color-brand-mint"),
      lilac: color("--color-brand-lilac"),
      lilacSoft: color("--color-brand-lilac-soft"),
      blue: color("--color-brand-blue"),
      blueSoft: color("--color-brand-blue-soft"),
      yellow: color("--color-brand-yellow"),
    };

    ctx.fillStyle = palette.bg;
    ctx.fillRect(0, 0, width, height);

    const glow = ctx.createRadialGradient(
      width * 0.8,
      0,
      40,
      width * 0.8,
      0,
      420,
    );
    glow.addColorStop(0, palette.lilacSoft);
    glow.addColorStop(1, palette.bg);
    ctx.fillStyle = glow;
    ctx.fillRect(0, 0, width, height);

    ctx.fillStyle = palette.lilac;
    ctx.font = '700 18px "Exo 2", sans-serif';
    ctx.fillText("STARDANCE WRAPPED", padding, padding + 16);

    ctx.fillStyle = palette.offWhite;
    ctx.font = '700 52px "Exo 2", sans-serif';
    ctx.fillText("Your Stardance, in one glance", padding, padding + 70);

    const displayName = document
      .querySelector(".wrapped-page__deck-name")
      ?.textContent?.trim();
    if (displayName) {
      ctx.fillStyle = palette.textMuted;
      ctx.font = '500 24px "Exo 2", sans-serif';
      ctx.fillText(displayName, padding, padding + 110);
    }

    const positions = [];
    const occupied = Array.from({ length: rows }, () =>
      Array(cols).fill(false),
    );
    const place = (cell, index) => {
      const spanCols = cell.activity ? 2 : 1;
      const spanRows = cell.activity ? 2 : 1;
      const startRow = cell.activity ? rows - spanRows : 0;
      const startCol = cell.activity ? cols - spanCols : 0;
      for (let r = startRow; r < rows; r += 1) {
        for (let c = startCol; c < cols; c += 1) {
          let fits = true;
          for (let rr = r; rr < r + spanRows; rr += 1) {
            for (let cc = c; cc < c + spanCols; cc += 1) {
              if (rr >= rows || cc >= cols || occupied[rr][cc]) fits = false;
            }
          }
          if (!fits) continue;
          for (let rr = r; rr < r + spanRows; rr += 1) {
            for (let cc = c; cc < c + spanCols; cc += 1)
              occupied[rr][cc] = true;
          }
          const x = padding + c * (cellWidth + gap);
          const y = padding + headerHeight + r * (smallHeight + gap);
          const w = cellWidth * spanCols + gap * (spanCols - 1);
          const h = smallHeight * spanRows + gap * (spanRows - 1);
          positions[index] = { ...cell, x, y, w, h };
          return;
        }
      }
    };

    const activityIndex = cells.findIndex((cell) => cell.activity);
    if (activityIndex >= 0) place(cells[activityIndex], activityIndex);
    cells.forEach((cell, index) => {
      if (!cell.activity) place(cell, index);
    });

    positions.forEach((cell, index) => {
      if (!cell) return;
      if (cell.activity) {
        this.drawActivityGraph(
          ctx,
          cell,
          cell.x,
          cell.y,
          cell.w,
          cell.h,
          palette,
        );
        return;
      }

      const accent = cell.feature
        ? palette.mint
        : index % 4 === 2
          ? palette.lilac
          : palette.muted;
      const fill =
        cell.feature || index % 3 === 1 ? palette.surfaceAlt : palette.surface;
      this.roundRect(ctx, cell.x, cell.y, cell.w, cell.h, 24);
      ctx.fillStyle = fill;
      ctx.fill();
      ctx.strokeStyle = accent;
      ctx.lineWidth = 2;
      ctx.stroke();

      ctx.fillStyle = palette.offWhite;
      ctx.font = '700 14px "Exo 2", sans-serif';
      ctx.fillText(cell.label.toUpperCase(), cell.x + 24, cell.y + 30);

      ctx.font = `700 ${cell.feature ? 34 : 30}px "Exo 2", sans-serif`;
      this.fitText(ctx, cell.value, cell.x + 24, cell.y + 71, cell.w - 48);
    });

    const blob = await new Promise((resolve) =>
      canvas.toBlob(resolve, "image/png"),
    );
    if (!blob) return;
    const url = URL.createObjectURL(blob);
    const link = document.createElement("a");
    link.href = url;
    link.download = "stardance-wrapped-bento.png";
    document.body.appendChild(link);
    link.click();
    link.remove();
    window.setTimeout(() => URL.revokeObjectURL(url), 0);
  }

  drawActivityGraph(ctx, activity, x, y, width, height, palette) {
    this.roundRect(ctx, x, y, width, height, 24);
    ctx.fillStyle = palette.surface;
    ctx.fill();
    ctx.strokeStyle = palette.mint;
    ctx.lineWidth = 2;
    ctx.stroke();

    ctx.fillStyle = palette.offWhite;
    ctx.font = '700 16px "Exo 2", sans-serif';
    ctx.fillText(activity.label.toUpperCase(), x + 24, y + 36);
    ctx.font = '500 16px "Exo 2", sans-serif';
    ctx.fillText(activity.summary, x + 24, y + 62);

    const days = activity.days || [];
    if (days.length === 0) return;

    const columns = Math.ceil(days.length / 7);
    const gap = 4;
    const maxWidth = (width - 48 - (columns - 1) * gap) / columns;
    const maxHeight = (height - 92 - 6 * gap) / 7;
    const size = Math.max(3, Math.min(14, maxWidth, maxHeight));
    const graphWidth = columns * size + (columns - 1) * gap;
    const startX = x + (width - graphWidth) / 2;
    const startY = y + 82;
    const colors = [
      palette.bg,
      palette.blueSoft,
      palette.blue,
      palette.mint,
      palette.yellow,
    ];

    days.forEach((day, index) => {
      const column = Math.floor(index / 7);
      const row = index % 7;
      const dayX = startX + column * (size + gap);
      const dayY = startY + row * (size + gap);
      this.roundRect(ctx, dayX, dayY, size, size, Math.min(2, size / 2));
      ctx.fillStyle = colors[day.level] || colors[0];
      ctx.fill();
      if (day.sticky) {
        ctx.strokeStyle = palette.lilac;
        ctx.lineWidth = 1.5;
        ctx.stroke();
      }
    });
  }

  roundRect(ctx, x, y, width, height, radius) {
    ctx.beginPath();
    ctx.moveTo(x + radius, y);
    ctx.arcTo(x + width, y, x + width, y + height, radius);
    ctx.arcTo(x + width, y + height, x, y + height, radius);
    ctx.arcTo(x, y + height, x, y, radius);
    ctx.arcTo(x, y, x + width, y, radius);
    ctx.closePath();
  }

  fitText(ctx, text, x, y, maxWidth) {
    let value = String(text);
    while (ctx.measureText(value).width > maxWidth && value.length > 1) {
      value = `${value.slice(0, -2)}…`;
    }
    ctx.fillText(value, x, y);
  }
}
