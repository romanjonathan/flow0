// Perlin noise flow field on a grid. Particles move only up/down/left/right
// and never enter a cell that another trail (or their own) already occupies.
// The third noise dimension (zoff) advances each frame so the field evolves.

int numParticles = 0;       // set automatically: one line per cell around each chip
int cell = 7;             // grid cell size in pixels
float noiseScale = 0.02;    // noise units per cell (lower = longer straight runs)
float zoff = 0;
float zStep = 0.003;        // how fast the field evolves
boolean showChips = true;   // draw the chips (false leaves them as invisible keep-out areas)
float centerBias = -1.0;    // pull relative to the nearest chip: negative = away from it, positive = toward it, 0 = none
float edgeBias = 0.8;       // extra push away from the board center, toward the edges (0 = off)
int minChips = 1, maxChips = 5;
int minChipSize = 10, maxChipSize = 32;  // chip width/height range, in cells
int chipGap = 4;                          // minimum cells between chips, and between a chip and the border

int cols, rows;
boolean[][] occupied;
int filled = 0;
int[] gx, gy;
int[] firstDir;
ArrayList<int[]> chips = new ArrayList<int[]>();  // each chip: {x0, y0, x1, y1} in cells (x1, y1 exclusive)
float dotSize = 4;        // diameter of the start/end solder pads in pixels

// circuit board palette
color boardColor  = color(8, 40, 24);      // dark solder-mask green
color traceColor  = color(255);            // white traces and pads
color chipOutline = color(255, 90);        // faint chip border

// 8 directions, clockwise from right:
// right, down-right, down, down-left, left, up-left, up, up-right
int[] dx = {1, 1, 0, -1, -1, -1, 0, 1};
int[] dy = {0, 1, 1, 1, 0, -1, -1, -1};

// diagonal segments claimed, keyed by their top-left cell, so two diagonals
// can't cross in an X between cells
boolean[][] diagBackslash;  // \ segments
boolean[][] diagSlash;      // / segments

void setup() {
  size(800, 800);
  cols = width / cell;
  rows = height / cell;
  resetGrid();
}

void resetGrid() {
  background(boardColor);
  occupied = new boolean[cols][rows];
  diagBackslash = new boolean[cols][rows];
  diagSlash = new boolean[cols][rows];
  filled = 0;

  placeChips();

  startLines();
}

// scatter 1-5 randomly sized rectangular chips on the board (non-overlapping, kept off the border)
// and mark their cells as taken so no line can enter them
void placeChips() {
  chips.clear();
  int target = int(random(minChips, maxChips + 1));
  for (int c = 0; c < target; c++) {
    for (int attempt = 0; attempt < 200; attempt++) {
      int w = int(random(minChipSize, maxChipSize + 1));
      int h = int(random(minChipSize, maxChipSize + 1));
      int cx0 = int(random(chipGap, cols - w - chipGap + 1));
      int cy0 = int(random(chipGap, rows - h - chipGap + 1));
      int cx1 = cx0 + w;
      int cy1 = cy0 + h;
      boolean overlaps = false;
      for (int[] o : chips) {
        if (cx0 < o[2] + chipGap && cx1 > o[0] - chipGap &&
            cy0 < o[3] + chipGap && cy1 > o[1] - chipGap) { overlaps = true; break; }
      }
      if (!overlaps) {
        chips.add(new int[] {cx0, cy0, cx1, cy1});
        break;
      }
    }
  }

  for (int[] ch : chips) {
    for (int x = ch[0]; x < ch[2]; x++) {
      for (int y = ch[1]; y < ch[3]; y++) occupied[x][y] = true;
    }
    if (showChips) {
      pushStyle();
      stroke(chipOutline);
      strokeWeight(1);
      fill(boardColor);
      rect(ch[0] * cell, ch[1] * cell, (ch[2] - ch[0]) * cell, (ch[3] - ch[1]) * cell);
      popStyle();
    }
  }
}

// vector from the nearest chip's closest point to cell (x,y), normalized (0,0 if no chips)
PVector awayFromChips(int x, int y) {
  float best = 1e9;
  PVector away = new PVector(0, 0);
  for (int[] ch : chips) {
    float px = constrain(x, ch[0], ch[2] - 1);
    float py = constrain(y, ch[1], ch[3] - 1);
    float ax = x - px;
    float ay = y - py;
    float dd = ax * ax + ay * ay;
    if (dd < best && dd > 0) {
      best = dd;
      away.set(ax, ay);
    }
  }
  away.normalize();
  return away;
}

boolean free(int x, int y) {
  return x >= 0 && x < cols && y >= 0 && y < rows && !occupied[x][y];
}

// can particle at (x,y) step in direction dir without hitting a cell or crossing a diagonal?
boolean canMove(int x, int y, int dir) {
  int nx = x + dx[dir];
  int ny = y + dy[dir];
  if (!free(nx, ny)) return false;
  if (dx[dir] != 0 && dy[dir] != 0) {
    int tx = min(x, nx);
    int ty = min(y, ny);
    boolean backslash = dx[dir] * dy[dir] > 0;
    if (backslash ? diagSlash[tx][ty] : diagBackslash[tx][ty]) return false;
  }
  return true;
}

void markDiagonal(int x, int y, int dir) {
  if (dx[dir] == 0 || dy[dir] == 0) return;
  int tx = min(x, x + dx[dir]);
  int ty = min(y, y + dy[dir]);
  if (dx[dir] * dy[dir] > 0) diagBackslash[tx][ty] = true;
  else diagSlash[tx][ty] = true;
}

void claim(int x, int y) {
  occupied[x][y] = true;
  filled++;
}

// solid solder pad marking the start or end of a line
void dot(int x, int y) {
  pushStyle();
  noStroke();
  fill(traceColor);
  ellipse(x * cell + cell / 2, y * cell + cell / 2, dotSize, dotSize);
  popStyle();
}

// surround every chip completely with starts: one line on each cell of the ring
// just outside it (corners included), each heading directly away from the chip
void startLines() {
  ArrayList<int[]> starts = new ArrayList<int[]>();  // {x, y, outwardDir}
  for (int[] ch : chips) {
    int l = ch[0] - 1, r = ch[2], t = ch[1] - 1, b = ch[3];
    for (int x = l; x <= r; x++) {
      for (int y = t; y <= b; y++) {
        boolean onRing = (x == l || x == r || y == t || y == b);
        if (!onRing || !free(x, y)) continue;
        int sx = (x == l) ? -1 : (x == r) ? 1 : 0;
        int sy = (y == t) ? -1 : (y == b) ? 1 : 0;
        int outward = 0;
        for (int d = 0; d < 8; d++) {
          if (dx[d] == sx && dy[d] == sy) { outward = d; break; }
        }
        starts.add(new int[] {x, y, outward});
      }
    }
  }

  numParticles = starts.size();
  gx = new int[numParticles];
  gy = new int[numParticles];
  firstDir = new int[numParticles];
  for (int i = 0; i < numParticles; i++) {
    int[] st = starts.get(i);
    gx[i] = st[0];
    gy[i] = st[1];
    firstDir[i] = st[2];
    claim(st[0], st[1]);
    dot(st[0], st[1]);
  }
}

void draw() {
  stroke(traceColor);  // fully opaque so overlapping segment ends don't show as seams
  strokeWeight(cell * 0.22);
  strokeCap(ROUND);  // round caps make each joint a smooth curve

  for (int i = 0; i < numParticles; i++) {
    if (gx[i] < 0) continue;  // finished (or never started)

    // preferred direction from noise, snapped to 8 directions
    float n = noise(gx[i] * noiseScale, gy[i] * noiseScale, zoff);
    // blend the noise heading with a push away from the nearest chip, then snap to 8 directions
    float a = n * TWO_PI;
    PVector away = awayFromChips(gx[i], gy[i]);
    float pull = -centerBias;  // centerBias < 0 pushes away from the nearest chip
    float ox = gx[i] - cols / 2.0;
    float oy = gy[i] - rows / 2.0;
    float od = sqrt(ox * ox + oy * oy);
    float vx = cos(a) + pull * away.x + (od > 0 ? edgeBias * ox / od : 0);
    float vy = sin(a) + pull * away.y + (od > 0 ? edgeBias * oy / od : 0);
    int d = (int(round(atan2(vy, vx) / QUARTER_PI)) + 8) % 8;
    if (firstDir[i] >= 0) { d = firstDir[i]; firstDir[i] = -1; }

    // try preferred direction, then 45-degree turns either side (random order)
    int turn = random(1) < 0.5 ? 1 : 7;
    int[] options = {d, (d + turn) % 8, (d + 8 - turn) % 8};

    boolean moved = false;
    for (int k = 0; k < options.length; k++) {
      if (canMove(gx[i], gy[i], options[k])) {
        int nx = gx[i] + dx[options[k]];
        int ny = gy[i] + dy[options[k]];
        line(gx[i] * cell + cell / 2, gy[i] * cell + cell / 2,
             nx * cell + cell / 2, ny * cell + cell / 2);
        markDiagonal(gx[i], gy[i], options[k]);
        gx[i] = nx;
        gy[i] = ny;
        claim(nx, ny);
        moved = true;
        break;
      }
    }

    // boxed in: cap the line with a dot and retire it
    if (!moved) {
      dot(gx[i], gy[i]);
      gx[i] = -1;
    }
  }

  zoff += zStep;
}

void keyPressed() {
  if (key == ' ') {
    noiseSeed((long) random(100000));
    resetGrid();
  }
  if (key == 's') saveFrame("flow0-####.png");
  if (key == 'p' || key == 'P') {
    // save the current canvas as a timestamped PNG in the sketch folder
    save("flow0-" + year() + nf(month(), 2) + nf(day(), 2) + "-"
         + nf(hour(), 2) + nf(minute(), 2) + nf(second(), 2) + ".png");
  }
}
