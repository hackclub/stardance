// Renders the Wrapped "Finale" bento grid into a PNG and triggers a browser
// download. Extracted from wrapped_slides_controller so the slide controller
// stays focused on deck state; everything here is pure canvas drawing plus a
// couple of DOM reads (the bento cell markup and the CSS custom properties).
const WIDTH = 960;
const PADDING = 48;
const GAP = 18;
const COLS = 3;
const SMALL_HEIGHT = 104;
const HEADER_HEIGHT = 140;

function roundRect(ctx, x, y, width, height, radius) {
  ctx.beginPath();
  ctx.moveTo(x + radius, y);
  ctx.arcTo(x + width, y, x + width, y + height, radius);
  ctx.arcTo(x + width, y + height, x, y + height, radius);
  ctx.arcTo(x, y + height, x, y, radius);
  ctx.arcTo(x, y, x + width, y, radius);
  ctx.closePath();
}

function fitText(ctx, text, x, y, maxWidth) {
  let value = String(text);
  while (ctx.measureText(value).width > maxWidth && value.length > 1) {
    value = `${value.slice(0, -2)}…`;
  }
  ctx.fillText(value, x, y);
}

function drawActivityGraph(ctx, activity, x, y, width, height, palette) {
  roundRect(ctx, x, y, width, height, 24);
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
    roundRect(ctx, dayX, dayY, size, size, Math.min(2, size / 2));
    ctx.fillStyle = colors[day.level] || colors[0];
    ctx.fill();
    if (day.sticky) {
      ctx.strokeStyle = palette.lilac;
      ctx.lineWidth = 1.5;
      ctx.stroke();
    }
  });
}

function readCells(bentoElement) {
  return Array.from(
    bentoElement.querySelectorAll(".wrapped-page__bento-cell"),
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
}

// Lays the non-activity cells into a fixed 3-column grid (the activity cell
// reserves the bottom-right 2×2 slot up front, mirroring the CSS grid).
function layoutCells(cells, rows) {
  const positions = [];
  const occupied = Array.from({ length: rows }, () => Array(COLS).fill(false));
  const cellWidth = (WIDTH - PADDING * 2 - GAP * (COLS - 1)) / COLS;

  const place = (cell, index) => {
    const spanCols = cell.activity ? 2 : 1;
    const spanRows = cell.activity ? 2 : 1;
    for (let r = cell.activity ? rows - spanRows : 0; r < rows; r += 1) {
      for (let c = cell.activity ? COLS - spanCols : 0; c < COLS; c += 1) {
        let fits = true;
        for (let rr = r; rr < r + spanRows; rr += 1) {
          for (let cc = c; cc < c + spanCols; cc += 1) {
            if (rr >= rows || cc >= COLS || occupied[rr][cc]) fits = false;
          }
        }
        if (!fits) continue;
        for (let rr = r; rr < r + spanRows; rr += 1) {
          for (let cc = c; cc < c + spanCols; cc += 1)
            occupied[rr][cc] = true;
        }
        positions[index] = {
          ...cell,
          x: PADDING + c * (cellWidth + GAP),
          y: PADDING + HEADER_HEIGHT + r * (SMALL_HEIGHT + GAP),
          w: cellWidth * spanCols + GAP * (spanCols - 1),
          h: SMALL_HEIGHT * spanRows + GAP * (spanRows - 1),
        };
        return;
      }
    }
  };

  const activityIndex = cells.findIndex((cell) => cell.activity);
  if (activityIndex >= 0) place(cells[activityIndex], activityIndex);
  cells.forEach((cell, index) => {
    if (!cell.activity) place(cell, index);
  });

  return positions;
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

function drawCells(ctx, positions, palette) {
  positions.forEach((cell, index) => {
    if (!cell) return;
    if (cell.activity) {
      drawActivityGraph(ctx, cell, cell.x, cell.y, cell.w, cell.h, palette);
      return;
    }

    const accent = cell.feature
      ? palette.mint
      : index % 4 === 2
        ? palette.lilac
        : palette.muted;
    const fill =
      cell.feature || index % 3 === 1 ? palette.surfaceAlt : palette.surface;
    roundRect(ctx, cell.x, cell.y, cell.w, cell.h, 24);
    ctx.fillStyle = fill;
    ctx.fill();
    ctx.strokeStyle = accent;
    ctx.lineWidth = 2;
    ctx.stroke();

    ctx.fillStyle = palette.offWhite;
    ctx.font = '700 14px "Exo 2", sans-serif';
    ctx.fillText(cell.label.toUpperCase(), cell.x + 24, cell.y + 30);

    ctx.font = `700 ${cell.feature ? 34 : 30}px "Exo 2", sans-serif`;
    fitText(ctx, cell.value, cell.x + 24, cell.y + 71, cell.w - 48);
  });
}

export async function downloadBento(bentoElement) {
  if (document.fonts) {
    await document.fonts.load('700 18px "Exo 2"');
    await document.fonts.load('500 18px "Exo 2"');
  }

  const cells = readCells(bentoElement);
  const normalCount = cells.filter((cell) => !cell.activity).length;
  const rows = Math.ceil((normalCount + 4) / COLS);
  const gridHeight = rows * SMALL_HEIGHT + (rows - 1) * GAP;
  const height = PADDING * 2 + HEADER_HEIGHT + gridHeight;

  const canvas = document.createElement("canvas");
  canvas.width = WIDTH;
  canvas.height = height;
  const ctx = canvas.getContext("2d");
  const palette = paletteFrom(getComputedStyle(document.documentElement));

  ctx.fillStyle = palette.bg;
  ctx.fillRect(0, 0, WIDTH, height);

  const glow = ctx.createRadialGradient(
    WIDTH * 0.8,
    0,
    40,
    WIDTH * 0.8,
    0,
    420,
  );
  glow.addColorStop(0, palette.lilacSoft);
  glow.addColorStop(1, palette.bg);
  ctx.fillStyle = glow;
  ctx.fillRect(0, 0, WIDTH, height);

  ctx.fillStyle = palette.lilac;
  ctx.font = '700 18px "Exo 2", sans-serif';
  ctx.fillText("STARDANCE WRAPPED", PADDING, PADDING + 16);

  ctx.fillStyle = palette.offWhite;
  ctx.font = '700 52px "Exo 2", sans-serif';
  ctx.fillText("Your Stardance, in one glance", PADDING, PADDING + 70);

  const displayName = document
    .querySelector(".wrapped-page__deck-name")
    ?.textContent?.trim();
  if (displayName) {
    ctx.fillStyle = palette.textMuted;
    ctx.font = '500 24px "Exo 2", sans-serif';
    ctx.fillText(displayName, PADDING, PADDING + 110);
  }

  drawCells(ctx, layoutCells(cells, rows), palette);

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
