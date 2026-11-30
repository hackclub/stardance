const WIDTH = 960;
const PADDING = 48;

const font = (weight, px) => `${weight} ${px}px "Exo 2", sans-serif`;

const roundRect = (ctx, x, y, w, h, r) => {
  ctx.beginPath();
  ctx.roundRect(x, y, w, h, r);
};

function text(ctx, value, x, y, fill, f, maxWidth = Infinity) {
  ctx.fillStyle = fill;
  ctx.font = f;
  value = String(value);
  while (ctx.measureText(value).width > maxWidth && value.length > 1) {
    value = `${value.slice(0, -2)}…`;
  }
  ctx.fillText(value, x, y);
}

function drawActivity(ctx, { x, y, w, h, label, summary, days }, p) {
  text(ctx, label.toUpperCase(), x + 24, y + 36, p.offWhite, font(700, 16));
  text(ctx, summary, x + 24, y + 62, p.offWhite, font(500, 16));
  if (!days?.length) return;

  const cols = Math.ceil(days.length / 7);
  const gap = 4;
  const size = Math.max(
    3,
    Math.min(14, (w - 48 - (cols - 1) * gap) / cols, (h - 92 - 6 * gap) / 7),
  );
  const startX = x + (w - (cols * size + (cols - 1) * gap)) / 2;
  const levels = [p.bg, p.blueSoft, p.blue, p.mint, p.yellow];

  days.forEach((day, i) => {
    const dx = startX + Math.floor(i / 7) * (size + gap);
    const dy = y + 82 + (i % 7) * (size + gap);
    roundRect(ctx, dx, dy, size, size, Math.min(2, size / 2));
    ctx.fillStyle = levels[day.level] || levels[0];
    ctx.fill();
    if (day.sticky) {
      ctx.strokeStyle = p.lilac;
      ctx.lineWidth = 1.5;
      ctx.stroke();
    }
  });
}

function readCells(bentoElement) {
  const read = (cell, selector) =>
    cell.querySelector(selector)?.textContent.trim() || "";

  return Array.from(
    bentoElement.querySelectorAll(".wrapped-page__bento-cell"),
  ).map((cell) => {
    const activity = cell.hasAttribute("data-wrapped-bento-activity");
    return {
      label: read(cell, ".wrapped-page__bento-label"),
      value: read(cell, ".wrapped-page__bento-value"),
      feature: cell.classList.contains("wrapped-page__bento-cell--feature"),
      activity,
      summary: activity ? cell.dataset.wrappedBentoSummary || "" : "",
      days: activity ? JSON.parse(cell.dataset.wrappedBentoDays || "[]") : [],
    };
  });
}

function layoutCells(cells) {
  const gap = 18;
  const cols = 3;
  const rowH = 104;
  const top = PADDING + 140;
  const rows = Math.ceil((cells.filter((c) => !c.activity).length + 4) / cols);
  const colW = (WIDTH - PADDING * 2 - gap * (cols - 1)) / cols;

  const box = (c, r, span = 1) => ({
    x: PADDING + c * (colW + gap),
    y: top + r * (rowH + gap),
    w: colW * span + gap * (span - 1),
    h: rowH * span + gap * (span - 1),
  });

  const activity = cells.find((c) => c.activity);
  const slots = [];
  for (let r = 0; r < rows; r++) {
    for (let c = 0; c < cols; c++) {
      if (!activity || r < rows - 2 || c < cols - 2) slots.push(box(c, r));
    }
  }

  let next = 0;
  const positions = cells.map((cell) => {
    if (!cell.activity) return { ...cell, ...slots[next++] };
    return cell === activity
      ? { ...cell, ...box(cols - 2, rows - 2, 2) }
      : null;
  });

  return { positions, height: top + PADDING + rows * rowH + (rows - 1) * gap };
}

function paletteFrom(css) {
  const color = (name) => css.getPropertyValue(name).trim();
  return {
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
}

function drawCells(ctx, positions, p) {
  positions.forEach((cell, i) => {
    if (!cell) return;
    const { x, y, w, h, activity, feature } = cell;

    roundRect(ctx, x, y, w, h, 24);
    ctx.fillStyle =
      !activity && (feature || i % 3 === 1) ? p.surfaceAlt : p.surface;
    ctx.fill();
    ctx.strokeStyle =
      activity || feature ? p.mint : i % 4 === 2 ? p.lilac : p.muted;
    ctx.lineWidth = 2;
    ctx.stroke();

    if (activity) {
      drawActivity(ctx, cell, p);
    } else {
      text(
        ctx,
        cell.label.toUpperCase(),
        x + 24,
        y + 30,
        p.offWhite,
        font(700, 14),
      );
      text(
        ctx,
        cell.value,
        x + 24,
        y + 71,
        p.offWhite,
        font(700, feature ? 34 : 30),
        w - 48,
      );
    }
  });
}

export async function downloadBento(bentoElement) {
  await Promise.all(
    [700, 500].map((weight) => document.fonts?.load(font(weight, 18))),
  );

  const { positions, height } = layoutCells(readCells(bentoElement));
  const canvas = Object.assign(document.createElement("canvas"), {
    width: WIDTH,
    height,
  });
  const ctx = canvas.getContext("2d");
  const p = paletteFrom(getComputedStyle(document.documentElement));

  ctx.fillStyle = p.bg;
  ctx.fillRect(0, 0, WIDTH, height);

  const glow = ctx.createRadialGradient(
    WIDTH * 0.8,
    0,
    40,
    WIDTH * 0.8,
    0,
    420,
  );
  glow.addColorStop(0, p.lilacSoft);
  glow.addColorStop(1, p.bg);
  ctx.fillStyle = glow;
  ctx.fillRect(0, 0, WIDTH, height);

  text(ctx, "STARDANCE WRAPPED", PADDING, PADDING + 16, p.lilac, font(700, 18));
  text(
    ctx,
    "Your Stardance, in one glance",
    PADDING,
    PADDING + 70,
    p.offWhite,
    font(700, 52),
  );
  const name = document
    .querySelector(".wrapped-page__deck-name")
    ?.textContent?.trim();
  if (name) text(ctx, name, PADDING, PADDING + 110, p.textMuted, font(500, 24));

  drawCells(ctx, positions, p);

  const blob = await new Promise((resolve) =>
    canvas.toBlob(resolve, "image/png"),
  );
  if (!blob) return;
  const link = Object.assign(document.createElement("a"), {
    href: URL.createObjectURL(blob),
    download: "stardance-wrapped-bento.png",
  });
  document.body.appendChild(link);
  link.click();
  link.remove();
  window.setTimeout(() => URL.revokeObjectURL(link.href), 0);
}
