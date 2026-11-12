// Hand-drawn strokes, the same way the app draws them: lines bow, lean and wiggle a little off true,
// box sides cross at the corners, and circles overlap where they close. Each wobble comes from a
// fixed seed, so a shape looks the same every time it's drawn. Everything here decorates what's
// already on the page; without it the page still reads, with plain borders.
(function () {
  const SVG = 'http://www.w3.org/2000/svg';

  // The points of a line that bows, leans and wiggles sideways, running past each end by overshoot.
  function linePoints(x1, y1, x2, y2, seed, overshoot = 0, rough = 1) {
    const length = Math.max(Math.hypot(x2 - x1, y2 - y1), 1);
    const ax = (x2 - x1) / length, ay = (y2 - y1) / length;
    const total = length + 2 * overshoot;
    const bow = rough * Math.min(2.5, total * 0.012) * (Math.sin(seed * 12.99) < 0 ? -1 : 1);
    const lean = rough * Math.min(2, total * 0.05) * (Math.cos(seed * 7.31) < 0 ? -1 : 1);
    const wiggle = rough * Math.min(1, total * 0.03);
    const steps = Math.max(4, Math.floor(total / 5));
    const points = [];
    for (let step = 0; step <= steps; step++) {
      const t = step / steps;
      const wave = 0.6 * Math.sin(8.2 * t + seed) + 0.4 * Math.sin(18.3 * t + 1.7 * seed);
      const side = bow * Math.sin(Math.PI * t) + lean * (t - 0.5) + wiggle * wave;
      const distance = total * t - overshoot;
      points.push([x1 + ax * distance - ay * side, y1 + ay * distance + ax * side]);
    }
    return points;
  }

  // A smooth curve through points, with quadratic segments meeting halfway between them.
  function curve(points, close) {
    const f = (n) => n.toFixed(1);
    let d = `M${f(points[0][0])} ${f(points[0][1])}`;
    for (let i = 1; i < points.length - 1; i++) {
      const [x, y] = points[i], [nx, ny] = points[i + 1];
      d += `Q${f(x)} ${f(y)} ${f((x + nx) / 2)} ${f((y + ny) / 2)}`;
    }
    const last = points[points.length - 1];
    return d + `L${f(last[0])} ${f(last[1])}` + (close ? 'Z' : '');
  }

  const line = (x1, y1, x2, y2, seed, overshoot, rough) => curve(linePoints(x1, y1, x2, y2, seed, overshoot, rough));

  // A box as four strokes whose ends cross at the corners.
  function rect(x, y, width, height, seed, overshoot = 3, rough = 1) {
    const corners = [[x, y], [x + width, y], [x + width, y + height], [x, y + height]];
    return corners.map((corner, side) => {
      const next = corners[(side + 1) % 4];
      return line(corner[0], corner[1], next[0], next[1], seed + side * 2.1, overshoot, rough);
    }).join('');
  }

  // A circle in one stroke that runs past its start, or a closed one for filling.
  function circle(cx, cy, radius, seed, closed) {
    const sweep = closed ? 2 * Math.PI : 2 * Math.PI + 0.55, drift = closed ? 0 : Math.min(2, radius * 0.12);
    const wobble = Math.min(0.9, radius * 0.07);
    const points = [];
    for (let step = 0; step <= 72; step++) {
      const t = step / 72, angle = -Math.PI / 2 + sweep * t;
      const wave = 0.6 * Math.sin(3 * angle + seed) + 0.4 * Math.sin(5 * angle + 2 * seed);
      const r = radius + wobble * wave + drift * (t - 0.5);
      points.push([cx + r * Math.cos(angle), cy + r * Math.sin(angle)]);
    }
    return curve(points, closed);
  }

  // Corner marks, each two short strokes that cross a little at the corner.
  function corners(x, y, width, height, length, seed) {
    const marks = [[x, y, 1, 1], [x + width, y, -1, 1], [x + width, y + height, -1, -1], [x, y + height, 1, -1]];
    return marks.map(([cx, cy, dx, dy], index) => {
      const s = seed + index * 1.3;
      return line(cx - dx * 2.5, cy, cx + dx * length, cy, s) + line(cx, cy - dy * 2.5, cx, cy + dy * length, s + 0.7);
    }).join('');
  }

  // A stick figure: a round head, a body, and arms and legs out a little.
  function person(x, y, width, height, seed) {
    const at = (px, py) => [x + width * px, y + height * py];
    const head = Math.min(width * 0.46, height * 0.27), middle = x + width / 2;
    const neck = [middle, y + head], hip = at(0.5, 0.64), shoulders = [middle, neck[1] + height * 0.07];
    const limb = (from, to, s) => line(from[0], from[1], to[0], to[1], seed + s);
    return circle(middle, y + head / 2, head / 2, seed) + limb(neck, hip, 1) + limb(shoulders, at(0.08, 0.5), 2) +
      limb(shoulders, at(0.92, 0.5), 3) + limb(hip, at(0.16, 1), 4) + limb(hip, at(0.84, 1), 5);
  }

  // An arrow from one point to another, and a check mark.
  function arrow(x1, y1, x2, y2, seed) {
    const angle = Math.atan2(y2 - y1, x2 - x1), head = Math.min(9, Math.hypot(x2 - x1, y2 - y1) * 0.45);
    const wing = (turn) => [x2 - head * Math.cos(angle + turn), y2 - head * Math.sin(angle + turn)];
    const [a, b] = [wing(0.5), wing(-0.5)];
    return line(x1, y1, x2, y2, seed) + line(a[0], a[1], x2, y2, seed + 1) + line(b[0], b[1], x2, y2, seed + 2);
  }
  const check = (x, y, size, seed) => line(x - size * 0.5, y, x - size * 0.12, y + size * 0.4, seed) + line(x - size * 0.12, y + size * 0.4, x + size * 0.55, y - size * 0.45, seed + 1);

  function path(d, attributes) {
    const element = document.createElementNS(SVG, 'path');
    element.setAttribute('d', d);
    for (const [name, value] of Object.entries(attributes || {})) element.setAttribute(name, value);
    return element;
  }

  // Draws a hand-drawn outline around an element, or a line under it, and keeps it fitted as the
  // element changes size. Outlines are drawn twice over, a little apart, like going over a line again.
  function decorate(element) {
    const kind = element.dataset.doodle, seed = Number(element.dataset.seed || 1);
    const svg = document.createElementNS(SVG, 'svg');
    svg.setAttribute('class', 'doodle-svg doodle-' + kind);
    svg.setAttribute('aria-hidden', 'true');
    element.appendChild(svg);
    element.classList.add('doodled');
    const draw = () => {
      const width = element.offsetWidth, height = element.offsetHeight, pad = 8;
      if (!width || !height) return;
      svg.setAttribute('viewBox', `${-pad} ${-pad} ${width + 2 * pad} ${height + 2 * pad}`);
      svg.replaceChildren();
      if (kind === 'box') {
        svg.appendChild(path(rect(0, 0, width, height, seed, 4, 1.3)));
        svg.appendChild(path(rect(1.5, -1, width - 2, height + 1.5, seed + 5.3, 2, 1.3), { opacity: 0.55 }));
      } else if (kind === 'ring') {
        const radius = Math.min(width, height) / 2 - 1;
        svg.appendChild(path(circle(width / 2, height / 2, radius, seed, false)));
      } else if (kind === 'underline') {
        svg.appendChild(path(line(0, height + 2, width, height + 1, seed, 0, 1.6)));
        svg.appendChild(path(line(width * 0.06, height + 6, width * 0.96, height + 5, seed + 3, 0, 1.6), { opacity: 0.7 }));
      } else if (kind === 'rule') {
        svg.appendChild(path(line(0, height / 2, width, height / 2, seed, 0, 1.6)));
      }
    };
    draw();
    new ResizeObserver(draw).observe(element);
  }

  // The camera screen in small, as the app's intro draws it: the 3:4 picture over the hint and the
  // shutter. where is how far the subject is from where it belongs, from 1 down to 0, lined up.
  function miniCamera(svg) {
    const where = Number(svg.dataset.mini), linedUp = where === 0;
    const W = 120, H = 216, finder = 160;
    svg.setAttribute('viewBox', `-6 -6 ${W + 12} ${H + 12}`);
    const add = (d, attributes) => svg.appendChild(path(d, Object.assign({ fill: 'none', 'stroke-linecap': 'round', 'stroke-linejoin': 'round' }, attributes)));
    const block = (y, height, fill) => {
      const r = document.createElementNS(SVG, 'rect');
      for (const [name, value] of Object.entries({ x: 0, y, width: W, height, fill })) r.setAttribute(name, value);
      svg.appendChild(r);
    };
    block(0, finder, '#2b2b2b');
    block(finder, H - finder, '#000');
    const faint = { stroke: 'rgba(255,255,255,.22)', 'stroke-width': 1.6 };
    add(line(0, finder * 0.7, W, finder * 0.7, 2), faint);
    add(circle(W * 0.84, finder * 0.2, 8, 4), faint);
    const target = { x: 60, y: 42, width: 34, height: 86 }, dx = -29 * where, dy = 16 * where;
    add(person(target.x + dx + 6, target.y + dy + 6, target.width - 12, target.height - 12, 1), { stroke: 'rgba(255,255,255,.9)', 'stroke-width': 2.4 });
    if (!linedUp) add(rect(target.x + dx, target.y + dy, target.width, target.height, 4, 2), { stroke: '#ff9500', 'stroke-width': 1.8 });
    add(corners(target.x, target.y, target.width, target.height, 9, 6), { stroke: linedUp ? '#34c759' : '#fff', 'stroke-width': 2.4 });
    const tone = linedUp ? '#34c759' : '#fff';
    if (linedUp) add(check(W / 2, finder + 15, 15, 3), { stroke: tone, 'stroke-width': 2.6 });
    else add(arrow(W / 2 + 7, finder + 11, W / 2 - 7, finder + 19, 3), { stroke: tone, 'stroke-width': 2.4 });
    add(circle(W / 2, finder + 39, 11, 1), { stroke: tone, 'stroke-width': 1.8 });
    add(circle(W / 2, finder + 39, 7.5, 2, true), { fill: '#fff', stroke: 'none' });
    add(rect(0, 0, W, H, 3, 3, 1.2), { class: 'ink', 'stroke-width': 2.6 });
  }

  // One composition as a small diagram: a 3:4 frame, the rule's lines, and where the subject goes.
  function diagram(svg) {
    const W = 90, H = 120, kind = svg.dataset.diagram;
    svg.setAttribute('viewBox', `-6 -6 ${W + 12} ${H + 12}`);
    const add = (d, cls, extra) => svg.appendChild(path(d, Object.assign({ class: cls, fill: 'none', 'stroke-linecap': 'round', 'stroke-linejoin': 'round' }, extra)));
    const guide = (d) => add(d, 'guide'), draw = (d) => add(d, 'drawn');
    const dot = (x, y) => add(circle(x, y, 5, 2, true), 'subject');
    const across = (y, s) => line(0, y, W, y, s), down = (x, s) => line(x, 0, x, H, s);
    const grid = (share) => [down(W * share, 1), down(W * (1 - share), 2), across(H * share, 3), across(H * (1 - share), 4)].join('');
    if (kind === 'auto') {
      guide(grid(1 / 3));
      const points = [];
      for (let i = 0; i < 10; i++) {
        const angle = -Math.PI / 2 + i * Math.PI / 5, r = i % 2 ? 9 : 21;
        points.push([W / 2 + r * Math.cos(angle), H / 2 + r * Math.sin(angle)]);
      }
      draw(points.map((p, i) => { const n = points[(i + 1) % 10]; return line(p[0], p[1], n[0], n[1], i + 1); }).join(''));
    } else if (kind === 'thirds') { guide(grid(1 / 3)); dot(W / 3, H * 2 / 3);
    } else if (kind === 'golden') { guide(grid(0.382)); dot(W * 0.618, H * 0.382);
    } else if (kind === 'center') { guide(down(W / 2, 1) + across(H / 2, 2)); dot(W / 2, H / 2);
    } else if (kind === 'triangles') {
      const foot = W * W / (W * W + H * H);
      guide(line(W, 0, 0, H, 1) + line(0, 0, W - foot * W, foot * H, 2) + line(W, H, foot * W, H - foot * H, 3));
      dot(W - foot * W, foot * H);
    } else if (kind === 'spiral') {
      // Quarter circles through a golden rectangle's shrinking squares, winding into one corner.
      const phi = (1 + Math.sqrt(5)) / 2, points = [];
      let cx = 1, cy = 1, radius = 1;
      for (let quarter = 0; quarter < 9; quarter++) {
        for (let step = quarter ? 1 : 0; step <= 12; step++) {
          const angle = Math.PI + (quarter + step / 12) * Math.PI / 2;
          points.push([cy + radius * Math.sin(angle), (cx + radius * Math.cos(angle)) / phi]);
        }
        const end = Math.PI + (quarter + 1) * Math.PI / 2, shift = radius - radius / phi;
        cx += shift * Math.cos(end); cy += shift * Math.sin(end); radius /= phi;
      }
      guide(curve(points.map(([x, y]) => [x * W, (1 - y) * H])));
      const eye = points[points.length - 1];
      dot(eye[0] * W, (1 - eye[1]) * H);
    } else if (kind === 'horizon') {
      guide(across(H / 3, 3) + across(H * 2 / 3, 4));
      draw(across(H * 2 / 3, 7) + circle(W * 0.66, H * 2 / 3 - 15, 9, 1) + line(12, H * 0.8, 34, H * 0.8, 2) + line(46, H * 0.88, 74, H * 0.88, 5));
    } else if (kind === 'vanishing') {
      const px = W / 2, py = H * 0.36;
      draw(line(6, H, px, py, 1) + line(W - 6, H, px, py, 2) + [0.2, 0.42, 0.62, 0.8].map((t, i) => {
        const y = py + (H - py) * (1 - t), half = (W / 2 - 6) * (1 - t);
        return line(px - half, y, px + half, y, i + 3);
      }).join(''));
      dot(px, py);
    } else if (kind === 'symmetry') {
      guide(down(W / 2, 1));
      draw(line(18, H * 0.82, 18, H * 0.36, 2) + line(W - 18, H * 0.82, W - 18, H * 0.36, 3) + line(18, H * 0.36, W / 2, H * 0.18, 4) +
        line(W - 18, H * 0.36, W / 2, H * 0.18, 5) + line(8, H * 0.82, W - 8, H * 0.82, 6));
    } else if (kind === 'reflection') {
      draw(across(H / 2, 1) + line(14, H / 2, 40, H * 0.22, 2) + line(40, H * 0.22, 66, H / 2, 3) + circle(W * 0.78, H * 0.26, 7, 1));
      guide(line(14, H / 2, 40, H * 0.78, 4) + line(40, H * 0.78, 66, H / 2, 5) + circle(W * 0.78, H * 0.74, 7, 3));
    } else if (kind === 'frame') {
      draw(rect(16, 18, W - 32, H - 36, 2, 2) + rect(22, 24, W - 44, H - 48, 5, 1) + line(22, H * 0.62, W - 22, H * 0.62, 3));
      dot(W / 2, H * 0.44);
    } else if (kind === 'circular') {
      draw(circle(W / 2, H / 2, 30, 1) + circle(W / 2, H / 2, 22, 3));
      dot(W / 2, H / 2);
    }
    add(rect(0, 0, W, H, 3, 3, 1.2), 'ink', { 'stroke-width': 2.6 });
  }

  document.querySelectorAll('[data-doodle]').forEach(decorate);
  document.querySelectorAll('svg[data-mini]').forEach(miniCamera);
  document.querySelectorAll('svg[data-diagram]').forEach(diagram);
  document.documentElement.classList.add('doodles');
})();
