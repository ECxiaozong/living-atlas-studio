// The native CanvasSketchGeometry outline is a closed chain of midpoint quadratics.
export function freehandPath(points, strokeWidth) {
  if (!points.length) return '';
  const base = Math.max(0.9, strokeWidth * 0.68);
  let pressure = points.find(point => Number.isFinite(point.p))?.p;
  const hasPressure = pressure !== undefined;
  const samples = points.map((point, i) => {
    const prev = points[i - 1], next = points[i + 1];
    if (hasPressure) pressure = Math.max(0.05, Math.min(1, point.p ?? pressure));
    if (points.length < 4 || !prev || !next) return { ...point, p: pressure };
    return { x: prev.x * 0.2 + point.x * 0.6 + next.x * 0.2,
      y: prev.y * 0.2 + point.y * 0.6 + next.y * 0.2, p: pressure };
  });
  const left = [], right = [];
  let radius = base * 0.68;
  const end = samples.length - 1;
  for (const [i, curr] of samples.entries()) {
    const prev = samples[Math.max(0, i - 1)], next = samples[Math.min(end, i + 1)];
    const dx = next.x - prev.x, dy = next.y - prev.y, len = Math.hypot(dx, dy);
    const nx = len > 0.0001 ? -dy / len : 0, ny = len > 0.0001 ? dx / len : 1;
    let taper = 1;
    if (i === 0) taper = 0.48;
    else if (i === end) taper = 0.36;
    else if (end >= 4 && i === 1) taper = 0.78;
    else if (end >= 4 && i === end - 1) taper = 0.72;
    if (hasPressure) {
      const p = prev.p * 0.2 + curr.p * 0.6 + next.p * 0.2;
      radius = base * (0.26 + 1.42 * p ** 0.72) * (0.75 + 0.25 * taper);
    } else {
      const step = i ? Math.hypot(curr.x - prev.x, curr.y - prev.y) : 4;
      radius = radius * 0.45 + base * Math.max(0.56, Math.min(1.22, 1.24 - step / 42)) * taper * 0.55;
    }
    left.push([curr.x + nx * radius, curr.y + ny * radius]);
    right.push([curr.x - nx * radius, curr.y - ny * radius]);
  }
  if (points.every(p => p.x === points[0].x && p.y === points[0].y)) {
    const { x, y } = points[0];
    return `M${x-radius} ${y}a${radius} ${radius} 0 1 0 ${2*radius} 0a${radius} ${radius} 0 1 0 ${-2*radius} 0Z`;
  }
  const outline = left.concat(right.reverse());
  const midpoint = (a, b) => [(a[0] + b[0]) / 2, (a[1] + b[1]) / 2];
  return 'M' + midpoint(outline.at(-1), outline[0]) + outline.map((p, i) =>
    'Q' + p + ' ' + midpoint(p, outline[(i + 1) % outline.length])).join('') + 'Z';
}

// Drop dense, nearly collinear samples while retaining corners and pressure peaks/troughs.
export function simplifyStroke(points, tolerance) {
  if (points.length < 3) return points;
  const kept = [points[0]];
  for (let i = 1; i < points.length - 1; i++) {
    const a = kept.at(-1), b = points[i], c = points[i + 1], prev = points[i - 1];
    const dx = c.x - a.x, dy = c.y - a.y;
    const t = Math.max(0, Math.min(1, ((b.x-a.x)*dx + (b.y-a.y)*dy) / (dx*dx + dy*dy || 1)));
    const extremum = (b.p > prev.p && b.p >= c.p) || (b.p < prev.p && b.p <= c.p);
    const pressureChange = extremum || (b.p === undefined) !== (prev.p === undefined) ||
      (b.p === undefined) !== (c.p === undefined) || Math.abs(b.p - (a.p + (c.p - a.p) * t)) > 0.025;
    if (pressureChange || Math.hypot(b.x-a.x-t*dx, b.y-a.y-t*dy) > tolerance ||
        Math.hypot(b.x-a.x, b.y-a.y) >= 4*tolerance) kept.push(b);
  }
  return [...kept, points.at(-1)];
}
