use crate::rng::Rng;
use crate::sketch::{crossing_span, Crossing, Structure};
use crate::track::{wrapi as wrap, CURB_WIDTH, DECK_HALF, HALF_WIDTH};
use crate::tuning::smoothstep;
use glam::{DVec2, DVec3};

pub const G: f64 = 9.81;
pub const BLOCK: usize = 4;

#[derive(Clone, Debug)]
pub struct ElevationParams {
    pub seed: u64,
    pub candidates: usize,
    pub range_min: f64,
    pub range_max: f64,
    pub max_grade: f64,
    pub crest_g: f64,
    pub sag_g: f64,
    pub max_bank_deg: f64,
    pub cell: f64,
    pub margin: f64,
    pub solid_radius: f64,
    pub flat_before: f64,
    pub flat_after: f64,
    pub flat_taper: f64,
    pub design_grip: f64,
}

impl Default for ElevationParams {
    fn default() -> Self {
        ElevationParams {
            seed: 7,
            candidates: 48,
            range_min: 16.0,
            range_max: 28.0,
            max_grade: 0.11,
            crest_g: 0.35,
            sag_g: 0.9,
            max_bank_deg: 4.5,
            cell: 1.0,
            margin: 250.0,
            solid_radius: 80.0,
            flat_before: 150.0,
            flat_after: 60.0,
            flat_taper: 60.0,
            design_grip: 1.15,
        }
    }
}

#[derive(Clone, Debug, Default)]
pub struct Profile {
    pub seed: u64,
    pub score: f64,
    pub heights: Vec<f64>,
    pub grade: Vec<f64>,
    pub vcurv: Vec<f64>,
    pub bank: Vec<f64>,
    /// A crossing was lifted to clear a corner of its deck (CORNER_CLEARANCE).
    pub pinched: bool,
}

#[derive(Clone, Debug)]
pub struct Terrain {
    pub x0: f64,
    pub z0: f64,
    pub cell: f64,
    pub nx: usize,
    pub nz: usize,
    pub h: Vec<f32>,
    pub solid: Vec<u8>,
}

struct Landscape {
    bumps: Vec<(f64, f64, f64, f64)>,
    waves: Vec<(f64, f64, f64, f64)>,
}

impl Landscape {
    fn new(seed: u64, cx: f64, cz: f64, w: f64, h: f64) -> Landscape {
        let mut r = Rng::new(seed.wrapping_mul(2654435761).wrapping_add(17));
        let mut bumps = Vec::new();
        for _ in 0..7 {
            let x = cx + r.randf_range(-0.7, 0.7) * w;
            let z = cz + r.randf_range(-0.7, 0.7) * h;
            let radius = r.randf_range(110.0, 320.0);
            let amp = r.randf_range(6.0, 18.0) * if r.randf() < 0.5 { -1.0 } else { 1.0 };
            bumps.push((x, z, radius, amp));
        }
        let mut waves = Vec::new();
        for _ in 0..3 {
            let wavelength = r.randf_range(400.0, 900.0);
            let angle = r.randf_range(0.0, std::f64::consts::TAU);
            let k = std::f64::consts::TAU / wavelength;
            waves.push((k * angle.cos(), k * angle.sin(), r.randf_range(0.0, std::f64::consts::TAU), r.randf_range(2.0, 5.0)));
        }
        Landscape { bumps, waves }
    }

    fn eval(&self, x: f64, z: f64) -> f64 {
        let mut h = 0.0;
        for &(bx, bz, radius, amp) in &self.bumps {
            let d2 = (x - bx) * (x - bx) + (z - bz) * (z - bz);
            h += amp * (-d2 / (2.0 * radius * radius)).exp();
        }
        for &(kx, kz, phase, amp) in &self.waves {
            h += amp * (kx * x + kz * z + phase).sin();
        }
        h
    }
}

pub fn speed_estimate(curvature: &[f64], seg: &[f64], grip: f64) -> Vec<f64> {
    let n = curvature.len();
    let mut v: Vec<f64> = curvature.iter().map(|k| (grip * G / k.abs().max(1e-6)).sqrt().min(75.0)).collect();
    for _ in 0..2 {
        for step in 0..n {
            let i = n - 1 - step;
            let j = (i + 1) % n;
            v[i] = v[i].min((v[j] * v[j] + 2.0 * 9.5 * grip * seg[i]).sqrt());
        }
        for i in 0..n {
            let j = (i + 1) % n;
            let a = (9.0 - 0.11 * v[i]).max(1.5);
            v[j] = v[j].min((v[i] * v[i] + 2.0 * a * seg[i]).sqrt());
        }
    }
    v
}

fn gaussian_smooth(h: &[f64], sigma_samples: f64) -> Vec<f64> {
    let n = h.len();
    let reach = (sigma_samples * 3.0).ceil() as i64;
    let weights: Vec<f64> = (-reach..=reach).map(|k| (-(k * k) as f64 / (2.0 * sigma_samples * sigma_samples)).exp()).collect();
    let total: f64 = weights.iter().sum();
    (0..n)
        .map(|i| {
            let mut s = 0.0;
            for (j, k) in (-reach..=reach).enumerate() {
                s += weights[j] * h[wrap(i as i64 + k, n)];
            }
            s / total
        })
        .collect()
}

#[inline]
fn neighbours(i: usize, n: usize) -> (usize, usize) {
    (if i == 0 { n - 1 } else { i - 1 }, if i + 1 == n { 0 } else { i + 1 })
}

#[inline]
fn derivatives_at(h: &[f64], ds: f64, i: usize) -> (f64, f64) {
    let (a, b) = neighbours(i, h.len());
    ((h[b] - h[a]) / (2.0 * ds), (h[b] - 2.0 * h[i] + h[a]) / (ds * ds))
}

fn derivatives(h: &[f64], ds: f64) -> (Vec<f64>, Vec<f64>) {
    (0..h.len()).map(|i| derivatives_at(h, ds, i)).unzip()
}

fn flat_weight(i: usize, n: usize, ds: f64, p: &ElevationParams) -> f64 {
    let s = i as f64 * ds;
    let total = n as f64 * ds;
    let rel = if s > total * 0.5 { s - total } else { s };
    let dist = if rel < -p.flat_before {
        -p.flat_before - rel
    } else if rel > p.flat_after {
        rel - p.flat_after
    } else {
        0.0
    };
    let t = (1.0 - dist / p.flat_taper).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

fn shape_profile(h0: &[f64], speed: &[f64], ds: f64, p: &ElevationParams) -> Vec<f64> {
    let n = h0.len();
    let mut h = gaussian_smooth(h0, 30.0 / ds);
    let mut flat_sum = 0.0;
    let mut flat_w = 0.0;
    let weights: Vec<f64> = (0..n).map(|i| flat_weight(i, n, ds, p)).collect();
    for i in 0..n {
        if weights[i] > 0.999 {
            flat_sum += h[i];
            flat_w += 1.0;
        }
    }
    let plateau = if flat_w > 0.0 { flat_sum / flat_w } else { 0.0 };
    for i in 0..n {
        h[i] += (plateau - h[i]) * weights[i];
    }
    let mut radius: i64 = 4;
    let mut mark = vec![false; n];
    let mut src = vec![0.0; n];
    for round in 0..600 {
        for i in 0..n {
            if weights[i] > 0.999 {
                h[i] = plateau;
            }
        }
        let worst = (0..n).fold(0.0f64, |m, i| m.max(derivatives_at(&h, ds, i).0.abs()));
        if worst > p.max_grade {
            let k = p.max_grade / worst;
            for v in h.iter_mut() {
                *v = plateau + (*v - plateau) * k;
            }
        }
        mark.fill(false);
        let mut any = false;
        for i in 0..n {
            let load = derivatives_at(&h, ds, i).1 * speed[i] * speed[i] / G;
            if load < -p.crest_g || load > p.sag_g {
                any = true;
                for k in -radius..=radius {
                    mark[wrap(i as i64 + k, n)] = true;
                }
            }
        }
        if !any {
            break;
        }
        if round % 20 == 19 {
            radius = (radius * 2).min(64);
        }
        for _ in 0..4 {
            src.copy_from_slice(&h);
            for j in 0..n {
                if mark[j] {
                    let (a, b) = neighbours(j, n);
                    h[j] = 0.25 * src[a] + 0.5 * src[j] + 0.25 * src[b];
                }
            }
        }
    }
    h
}

fn score_profile(h: &[f64], speed: &[f64], ds: f64, p: &ElevationParams) -> f64 {
    let n = h.len();
    let (grade, vcurv) = derivatives(h, ds);
    let lo = h.iter().cloned().fold(f64::INFINITY, f64::min);
    let hi = h.iter().cloned().fold(f64::NEG_INFINITY, f64::max);
    let range = hi - lo;
    let mut score = 0.0;
    if range < p.range_min {
        score -= (p.range_min - range) * 3.0;
    } else if range > p.range_max {
        score -= (range - p.range_max) * 3.0;
    } else {
        score += 4.0;
    }
    let mut extrema = Vec::new();
    for i in 0..n {
        let a = h[wrap(i as i64 - 1, n)];
        let b = h[(i + 1) % n];
        if (h[i] > a && h[i] >= b) || (h[i] < a && h[i] <= b) {
            extrema.push(i);
        }
    }
    let mut events: usize = 0;
    for k in 0..extrema.len() {
        let i = extrema[k];
        let j = extrema[(k + 1) % extrema.len()];
        if (h[i] - h[j]).abs() >= 2.5 {
            events += 1;
        }
    }
    score += (events.min(8) as f64) * 0.8 - (events.saturating_sub(10) as f64) * 1.0;
    let mut best_sag: f64 = 0.0;
    for i in 0..n {
        if speed[i] > 35.0 {
            best_sag = best_sag.max(vcurv[i] * speed[i] * speed[i] / G);
        }
    }
    if best_sag >= 0.45 {
        score += 4.0;
    } else {
        score += best_sag * 6.0;
    }
    let look = (120.0 / ds) as i64;
    let mut blind = false;
    let mut uphill_braking = 0.0;
    let mut braking = 0.0;
    for i in 0..n {
        let v_next = speed[wrap(i as i64 + look, n)];
        let is_brake = v_next < speed[i] * 0.8;
        if is_brake {
            braking += 1.0;
            if grade[i] > 0.01 {
                uphill_braking += 1.0;
            }
        }
        if vcurv[i] < 0.0 && h[i] >= h[wrap(i as i64 - 1, n)] && h[i] >= h[(i + 1) % n] && speed[i] > 30.0 {
            for k in (40.0 / ds) as i64..=(150.0 / ds) as i64 {
                let j = wrap(i as i64 + k, n);
                if speed[wrap(j as i64 + look, n)] < speed[j] * 0.75 {
                    blind = true;
                    break;
                }
            }
        }
    }
    if blind {
        score += 3.0;
    }
    if braking > 0.0 {
        score += 2.0 * uphill_braking / braking;
    }
    let steep = grade.iter().filter(|g| g.abs() > 0.08).count() as f64 / n as f64;
    score -= (steep - 0.2).max(0.0) * 10.0;
    score
}

/// How far the ground under a deck stays below the road on top.
pub const DECK_GAP: f64 = 0.35;
/// Vertical distance between the two road surfaces where the track crosses itself
/// (5.2 m headroom under a 1.3 m deck).
pub const CLEARANCE: f64 = 6.5;
/// The least an isolated crossing's deck may stand above the road underneath, anywhere over
/// the opening. On a slope or a skew one corner of the deck hangs much lower than its middle,
/// and a tunnel's roof (1.15 m under the deck) has to pass below that corner.
pub const CORNER_CLEARANCE: f64 = 4.5;
/// How far above that a corner is lifted once it needs it.
const CORNER_SPARE: f64 = 0.6;
/// Half-width of the opening under an isolated crossing: out to a tunnel's walls.
const OPENING_HALF: f64 = HALF_WIDTH + CURB_WIDTH + 2.0;

/// All pairs of stations whose decks could overlap at one crossing. Computed
/// once for the whole profile search, independent of which road ends up on top.
struct Overlap {
    pairs: Vec<(usize, usize)>,
    /// An isolated crossing's deck over its opening, with `a` on top and with `b` on top:
    /// (station of the upper road, metres off its centre line, station of the lower road).
    corners: [Vec<(usize, f64, usize)>; 2],
}

impl Overlap {
    fn new(c: &Crossing, points: &[DVec3], sides: &[DVec3]) -> Self {
        if c.kind != Structure::Flyover {
            return Self { pairs: Vec::new(), corners: [Self::corners(c.a, c.b, c.angle, points, sides), Self::corners(c.b, c.a, c.angle, points, sides)] };
        }
        let n = points.len();
        // Allow for the width of BOTH roads. A curved, banked deck can run
        // over the outside lane long after its centre line has crossed.
        let reach = 2 * crossing_span(c.angle) as i64;
        let mut pairs = Vec::new();
        for da in -reach..=reach {
            let a = wrap(c.a as i64 + da, n);
            for db in -reach..=reach {
                let b = wrap(c.b as i64 + db, n);
                let d = points[a] - points[b];
                if d.x * d.x + d.z * d.z <= (2.0 * DECK_HALF + 1.0).powi(2) {
                    pairs.push((a, b));
                }
            }
        }
        Self { pairs, corners: Default::default() }
    }

    fn corners(over: usize, under: usize, angle: f64, points: &[DVec3], sides: &[DVec3]) -> Vec<(usize, f64, usize)> {
        let n = points.len();
        let span = crossing_span(angle) as i64 + 2;
        let mut out = Vec::new();
        for m in -2 * span..=2 * span {
            let u = wrap(under as i64 + m, n);
            for l in [-1.0, -0.5, 0.0, 0.5, 1.0] {
                let q = points[u] + sides[u] * (l * OPENING_HALF);
                let flat = |o: usize| (points[o].x - q.x).powi(2) + (points[o].z - q.z).powi(2);
                let (k, o) = (-span..=span).map(|k| (k, wrap(over as i64 + k, n))).min_by(|a, b| flat(a.1).total_cmp(&flat(b.1))).unwrap();
                let d = q - points[o];
                let lat = d.x * sides[o].x + d.z * sides[o].z;
                // Nearest to an end of the span means past it, where the road is on the ground.
                // The roof is laid level for 2 m beyond the parapets.
                if k.abs() < span && lat.abs() < DECK_HALF + 2.0 {
                    out.push((o, lat.clamp(-DECK_HALF, DECK_HALF), u));
                }
            }
        }
        out
    }

    /// Where an isolated crossing's deck most lacks CORNER_CLEARANCE, and by how much.
    fn pinch(&self, c: &Crossing, h: &[f64], bank: &[f64]) -> (usize, usize, f64) {
        let mut worst = (c.over, c.under, 0.0);
        for &(o, lat, u) in &self.corners[if c.over == c.a { 0 } else { 1 }] {
            let short = CORNER_CLEARANCE - (h[o] + lat * bank[o] - h[u]);
            if short > worst.2 {
                worst = (o, u, short);
            }
        }
        worst
    }

    fn tightest(&self, c: &Crossing, h: &[f64]) -> (usize, usize, f64) {
        let mut worst = (c.over, c.under, h[c.over] - h[c.under]);
        for &(a, b) in &self.pairs {
            let (o, u) = if c.over == c.a { (a, b) } else { (b, a) };
            if h[o] - h[u] < worst.2 {
                worst = (o, u, h[o] - h[u]);
            }
        }
        worst
    }
}

fn gaussian_bump(h: &mut [f64], centre: usize, amp: f64, sigma: f64, ds: f64) {
    let n = h.len();
    let reach = (3.5 * sigma / ds).ceil() as i64;
    for k in -reach..=reach {
        let x = k as f64 * ds;
        h[wrap(centre as i64 + k, n)] += amp * (-x * x / (2.0 * sigma * sigma)).exp();
    }
}

/// Enforces the gradient and vertical-load rules by smoothing only where they are broken,
/// so a grade separation is not flattened away by the global rescale `shape_profile` uses.
/// Points with `hold` keep their height. Returns the worst remaining violation.
fn enforce_local(h: &mut [f64], speed: &[f64], ds: f64, p: &ElevationParams, hold: &[bool]) -> f64 {
    let n = h.len();
    // After the first sweep only the smoothed samples and their immediate
    // neighbours can have a new grade or curvature. Include held points in
    // the next check too: a violation there may persist for several rounds.
    let mut check: Vec<usize> = (0..n).collect();
    let mut next = Vec::new();
    let mut seen = vec![0; n];
    let mut smooth = vec![0; n];
    let mut tmp = vec![0.0; n];
    let mut worst = 0.0f64;
    for round in 1..=400 {
        worst = 0.0;
        let radius: i64 = if round <= 100 { 3 } else { 8 };
        next.clear();
        for &i in &check {
            let (grade, vcurv) = derivatives_at(h, ds, i);
            let load = vcurv * speed[i] * speed[i] / G;
            let v = (grade.abs() / p.max_grade - 1.0).max(-load / p.crest_g - 1.0).max(load / p.sag_g - 1.0);
            if v > 1e-3 {
                worst = worst.max(v);
                for k in -radius - 1..=radius + 1 {
                    let j = wrap(i as i64 + k, n);
                    if seen[j] != round {
                        seen[j] = round;
                        next.push(j);
                    }
                    if k.abs() <= radius && !hold[j] {
                        smooth[j] = round;
                    }
                }
            }
        }
        if next.is_empty() {
            return 0.0;
        }
        std::mem::swap(&mut check, &mut next);
        for _ in 0..2 {
            for &j in &check {
                tmp[j] = h[j];
            }
            for &j in &check {
                if smooth[j] == round {
                    let (a, b) = neighbours(j, n);
                    h[j] = 0.25 * tmp[a] + 0.5 * tmp[j] + 0.25 * tmp[b];
                }
            }
        }
    }
    worst
}

/// Lifts one road over the other at every crossing. The road whose landscape is higher
/// goes over, so the earthworks are as small as possible. `find_crossings`
/// already picked the structures. Each road gets a Gaussian hump (over) or
/// dip (under) wide enough to respect the crest, compression and gradient rules at the
/// speed the car arrives, then the rules are re-enforced locally and the gap re-checked.
/// `end` returns the separated profile and a score penalty for earthworks and any missing
/// clearance. It runs a round at a time, so the profile search can stop between rounds.
struct Separation {
    base: Vec<f64>,
    flat: Vec<bool>,
    bank: Vec<f64>,
    round: usize,
    worst: f64,
    /// A corner of a deck had to be lifted.
    pinched: bool,
}

impl Separation {
    fn begin(h: &[f64], h0: &[f64], bank: Vec<f64>, cross: &mut [Crossing], ds: f64, p: &ElevationParams) -> Separation {
        let n = h.len();
        // Compare the same station on each branch throughout a stack, so
        // sloping approaches cannot give A over B, B over C and C over A.
        for c in cross.iter_mut() {
            let [a, b] = c.branches;
            let a_up = h[a] - h[b] + 0.3 * (h0[a] - h0[b]);
            (c.over, c.under) = if a_up >= 0.0 { (c.a, c.b) } else { (c.b, c.a) };
        }
        let base = h.to_vec();
        // The level start/finish zone gives way near a crossing: clearance matters more than a level grid.
        let near = (140.0 / ds) as usize;
        let flat: Vec<bool> = (0..n)
            .map(|i| {
                flat_weight(i, n, ds, p) > 0.999
                    && cross.iter().all(|c| [c.a, c.b].iter().all(|&k| {
                        let d = (i + n - k) % n;
                        d.min(n - d) > near
                    }))
            })
            .collect();
        Separation { base, flat, bank, round: 0, worst: 0.0, pinched: false }
    }

    /// One round of humps and dips; true once the gaps are all clear or the rounds run out.
    fn round(&mut self, h: &mut [f64], cross: &[Crossing], overlaps: &[Overlap], speed: &[f64], ds: f64, p: &ElevationParams) -> bool {
        self.round += 1;
        let mut any = false;
        for (c, overlap) in cross.iter().zip(overlaps) {
            let (mut over, mut under, gap) = overlap.tightest(c, h);
            let mut need = CLEARANCE + 0.3 - gap;
            let pinch = overlap.pinch(c, h, &self.bank);
            // The middle first: lifting that usually clears the corners too.
            if need <= 0.0 && pinch.2 > 0.0 {
                (over, under, need) = (pinch.0, pinch.1, pinch.2 + CORNER_SPARE);
                self.pinched = true;
            }
            if need <= 0.0 || (c.kind == Structure::Flyover && need < 0.001) {
                continue;
            }
            any = true;
            // Split the lift so both humps need about the same length: the crest on the over road
            // is limited by crest_g at its speed, the dip's shoulders by about 0.45 of its depth.
            let (vo, vu) = (speed[over].max(12.0), speed[under].max(12.0));
            let wo = 1.0 / (vo * vo / p.crest_g);
            let wu = 1.0 / (0.446 * vu * vu / p.crest_g);
            let share_over = wo / (wo + wu);
            for (idx, amp, crest_like) in [(over, need * share_over, 1.0), (under, -need * (1.0 - share_over), 0.446)] {
                let v = speed[idx].max(12.0);
                let a = amp.abs();
                let s_load = (crest_like * a * v * v / (G * p.crest_g * 0.8)).sqrt();
                let s_grade = 0.607 * a / (0.8 * p.max_grade);
                // Lift a whole approach together; a narrow correction at one
                // edge of a stack would just move the pinch to the other edge.
                let sigma = s_load.max(s_grade).max(if c.kind == Structure::Flyover { 55.0 } else { 12.0 });
                gaussian_bump(h, idx, amp, sigma, ds);
            }
        }
        self.worst = enforce_local(h, speed, ds, p, &self.flat);
        !any || self.round >= 60
    }

    fn end(&self, h: &[f64], cross: &[Crossing], overlaps: &[Overlap], ds: f64) -> (Vec<f64>, f64) {
        let n = h.len();
        let mut deficit_left = 0.0;
        for (c, overlap) in cross.iter().zip(overlaps) {
            deficit_left += (CLEARANCE - overlap.tightest(c, h).2).max(overlap.pinch(c, h, &self.bank).2).max(0.0);
        }
        let earth: f64 = (0..n).map(|i| (h[i] - self.base[i]).abs()).sum::<f64>() * ds / n as f64;
        // A multi-level climb can be much steeper than a single bridge.
        // Prefer a feasible profile even if it needs more earthworks.
        let penalty = if cross.iter().any(|c| c.kind == Structure::Flyover) { 100.0 } else { 1.0 };
        (h.to_vec(), earth * 0.5 + penalty * (deficit_left * 20.0 + self.worst * 10.0))
    }
}

pub fn bank_profile(points: &[DVec3], tangents: &[DVec3], sides: &[DVec3], speed: &[f64], cross: &[f64], ds: f64, p: &ElevationParams) -> Vec<f64> {
    let n = points.len();
    let max = p.max_bank_deg.to_radians().tan();
    let raw: Vec<f64> = (0..n)
        .map(|i| {
            let dt = (tangents[(i + 1) % n] - tangents[wrap(i as i64 - 1, n)]) / (2.0 * ds);
            let k_side = dt.dot(sides[i]);
            let lat = speed[i] * speed[i] * k_side.abs();
            let mag = (lat / G * 0.06).min(max);
            let into_turn = -k_side.signum() * mag;
            (into_turn + 0.35 * cross[i]).clamp(-max, max)
        })
        .collect();
    let tight: Vec<f64> = (0..n)
        .map(|i| {
            let dt = (tangents[(i + 1) % n] - tangents[wrap(i as i64 - 1, n)]) / (2.0 * ds);
            smoothstep(14.0, 40.0, 1.0 / dt.length().max(1e-6))
        })
        .collect();
    let fade: Vec<f64> = (0..n).map(|i| (-8..=8).map(|k| tight[wrap(i as i64 + k, n)]).fold(1.0f64, f64::min)).collect();
    let smooth = gaussian_smooth(&raw, 15.0 / ds);
    (0..n).map(|i| smooth[i] * fade[i] * (1.0 - flat_weight(i, n, ds, p))).collect()
}

/// The search for a height profile, in steps: it tries `p.candidates` landscapes and keeps
/// the best, and a step is one candidate, or one round of lifting the roads apart at the
/// crossings when the track has any. The web build has no threads, so it runs a few steps a frame
/// (`track::ElevationBuild`). The results are the same as one call, step for step.
pub struct ProfileSearch {
    p: ElevationParams,
    points: Vec<DVec3>,
    tangents: Vec<DVec3>,
    sides: Vec<DVec3>,
    ds: f64,
    speed: Vec<f64>,
    hold: Vec<bool>,
    centre: (f64, f64),
    half: (f64, f64),
    crossings: Vec<Crossing>,
    overlaps: Vec<Overlap>,
    next: u64,
    current: Option<Candidate>,
    best: Option<(Profile, Vec<Crossing>)>,
}

/// A candidate whose roads are still being lifted apart.
struct Candidate {
    seed: u64,
    h: Vec<f64>,
    left: f64,
    cross: Vec<Crossing>,
    sep: Separation,
}

impl ProfileSearch {
    pub fn new(points: &[DVec3], tangents: &[DVec3], sides: &[DVec3], curvature: &[f64], bounds: (f64, f64, f64, f64), p: &ElevationParams, crossings: &[Crossing]) -> ProfileSearch {
        let n = points.len();
        let seg: Vec<f64> = (0..n).map(|i| points[i].distance(points[(i + 1) % n])).collect();
        let ds = seg.iter().sum::<f64>() / n as f64;
        let speed = speed_estimate(curvature, &seg, p.design_grip);
        let (bx, bz, bw, bh) = bounds;
        let hold: Vec<bool> = (0..n).map(|i| flat_weight(i, n, ds, p) > 0.999).collect();
        ProfileSearch {
            p: p.clone(),
            points: points.to_vec(),
            tangents: tangents.to_vec(),
            sides: sides.to_vec(),
            ds,
            speed,
            hold,
            centre: (bx + bw * 0.5, bz + bh * 0.5),
            half: (bw * 0.5, bh * 0.5),
            crossings: crossings.to_vec(),
            overlaps: crossings.iter().map(|c| Overlap::new(c, points, sides)).collect(),
            next: 0,
            current: None,
            best: None,
        }
    }

    fn candidates(&self) -> u64 {
        self.p.candidates.max(1) as u64
    }

    pub fn done(&self) -> bool {
        self.current.is_none() && self.next >= self.candidates()
    }

    /// 0..1, by candidates tried.
    pub fn progress(&self) -> f64 {
        let started = self.next as f64 - if self.current.is_some() { 0.5 } else { 0.0 };
        (started / self.candidates() as f64).clamp(0.0, 1.0)
    }

    /// Does the next piece of work; true once every candidate has been tried.
    pub fn step(&mut self) -> bool {
        if let Some(mut c) = self.current.take() {
            if c.sep.round(&mut c.h, &c.cross, &self.overlaps, &self.speed, self.ds, &self.p) {
                let (sep, cost) = c.sep.end(&c.h, &c.cross, &self.overlaps, self.ds);
                let score = score_profile(&sep, &self.speed, self.ds, &self.p) - cost - c.left * 10.0;
                self.offer(c.seed, score, sep, c.cross, c.sep.pinched);
            } else {
                self.current = Some(c);
            }
            return self.done();
        }
        if self.next >= self.candidates() {
            return true;
        }
        let (ds, p) = (self.ds, &self.p);
        let seed = p.seed.wrapping_mul(1000).wrapping_add(self.next);
        self.next += 1;
        let land = Landscape::new(seed, self.centre.0, self.centre.1, self.half.0, self.half.1);
        let h0: Vec<f64> = self.points.iter().map(|q| land.eval(q.x, q.z)).collect();
        let mut h = shape_profile(&h0, &self.speed, ds, p);
        let left = enforce_local(&mut h, &self.speed, ds, p, &self.hold);
        let mut cross = self.crossings.clone();
        if cross.is_empty() {
            let score = score_profile(&h, &self.speed, ds, p) - left * 10.0;
            self.offer(seed, score, h, cross, false);
        } else {
            let bank = self.bank(&land);
            let sep = Separation::begin(&h, &h0, bank, &mut cross, ds, &self.p);
            self.current = Some(Candidate { seed, h, left, cross, sep });
        }
        self.done()
    }

    fn offer(&mut self, seed: u64, score: f64, heights: Vec<f64>, cross: Vec<Crossing>, pinched: bool) {
        if self.best.as_ref().map_or(true, |b| score > b.0.score) {
            self.best = Some((Profile { seed, score, heights, pinched, ..Default::default() }, cross));
        }
    }

    /// The banking on this landscape, which doesn't depend on the profile.
    fn bank(&self, land: &Landscape) -> Vec<f64> {
        let cross: Vec<f64> = self.points.iter().zip(&self.sides)
            .map(|(&p, &side)| {
                let a = p + side * 12.0;
                let b = p - side * 12.0;
                (land.eval(a.x, a.z) - land.eval(b.x, b.z)) / 24.0
            })
            .collect();
        bank_profile(&self.points, &self.tangents, &self.sides, &self.speed, &cross, self.ds, &self.p)
    }

    /// The best profile, with its grade, curvature and banking, and the crossings as it
    /// separated them. Only once `step` has returned true.
    pub fn finish(mut self, crossings: &mut [Crossing]) -> Profile {
        let (mut prof, chosen) = self.best.take().unwrap();
        crossings.copy_from_slice(&chosen);
        let n = self.points.len();
        for (c, overlap) in crossings.iter_mut().zip(&self.overlaps) {
            if c.kind == Structure::Flyover {
                // Leave room beyond the other road for bearings and a sloped
                // approach. The cut for an isolated portal ends much sooner.
                c.span = crossing_span(c.angle);
                for &(a, b) in &overlap.pairs {
                    let d = c.over.abs_diff(if c.over == c.a { a } else { b });
                    c.span = c.span.max(d.min(n - d) + (20.0 / self.ds).ceil() as usize);
                }
            }
        }
        let (grade, vcurv) = derivatives(&prof.heights, self.ds);
        prof.grade = grade;
        prof.vcurv = vcurv;
        prof.bank = self.bank(&Landscape::new(prof.seed, self.centre.0, self.centre.1, self.half.0, self.half.1));
        prof
    }
}

fn blended_base(points: &[DVec3], sides: &[DVec3], heights: &[f64], bank: &[f64], offset: &[f64], skip: &[bool], blend_joint: bool, near: usize, x: f64, z: f64, band: f64) -> (f64, f64, f64) {
    let n = points.len();
    let p = DVec2::new(x, z);
    const REACH: i64 = 40;
    let mut cands = Vec::with_capacity((2 * REACH + 1) as usize);
    for off in -REACH..=REACH {
        let a = wrap(near as i64 + off, n);
        let b = (a + 1) % n;
        // On a sloping flyover keep one approach segment under the slab.
        // Ending the blend at the joint would leave a flat lip in the road.
        if !skip.is_empty() && (skip[a] && skip[b] || !blend_joint && (skip[a] || skip[b])) {
            continue;
        }
        let pa = DVec2::new(points[a].x, points[a].z);
        let pb = DVec2::new(points[b].x, points[b].z);
        let ab = pb - pa;
        let t = ((p - pa).dot(ab) / ab.length_squared().max(1e-9)).clamp(0.0, 1.0);
        let foot = pa + ab * t;
        let side = sides[a].lerp(sides[b], t).normalize();
        let d = (p - foot).dot(DVec2::new(side.x, side.z));
        let dist = (p - foot).length();
        let lateral = d.clamp(-band, band);
        let h = heights[a] + (heights[b] - heights[a]) * t + lateral * (bank[a] + (bank[b] - bank[a]) * t);
        let o = offset[a] + (offset[b] - offset[a]) * t;
        cands.push((dist, h, o));
    }
    let best = cands.iter().map(|c| c.0).fold(f64::INFINITY, f64::min);
    // `skip` never drops every segment: `find_crossings` keeps decks apart.
    debug_assert!(best.is_finite());
    let sigma = 1.0 + 0.3 * (best - band).max(0.0);
    let mut num = 0.0;
    let mut num_o = 0.0;
    let mut den = 0.0;
    for (dist, h, o) in cands {
        let w = (-((dist - best) / sigma).powi(2)).exp();
        num += w * h;
        num_o += w * o;
        den += w;
    }
    (best, num / den, num_o / den)
}

pub const PAD_FADE: f64 = 32.0;

#[derive(Clone, Copy, Debug)]
pub struct RectPad {
    pub origin: DVec2,
    pub along: DVec2,
    pub across: DVec2,
    pub a0: f64,
    pub a1: f64,
    pub c1: f64,
    pub height_index: usize,
    pub own_from: usize,
    pub own_len: usize,
}

impl RectPad {
    pub fn weight(&self, x: f64, z: f64) -> f64 {
        let q = DVec2::new(x, z) - self.origin;
        let (a, c) = (q.dot(self.along), q.dot(self.across));
        if c < 0.0 {
            return 0.0;
        }
        let da = (self.a0 - a).max(a - self.a1).max(0.0);
        let dc = (c - self.c1).max(0.0);
        1.0 - smoothstep(0.0, PAD_FADE, (da * da + dc * dc).sqrt())
    }
}

fn pad_weight(pads: &[(f64, usize, usize, f64)], n: usize, k: usize, lat: f64) -> f64 {
    let mut w: f64 = 0.0;
    for &(side, from, len, outer) in pads {
        let across = lat * side;
        if across <= 0.0 {
            continue;
        }
        let off = (k + n - from) % n;
        let outside = if off < len { 0.0 } else { (off - len + 1).min(n - off) as f64 * 2.0 };
        let along = 1.0 - smoothstep(0.0, PAD_FADE, outside);
        w = w.max(along * (1.0 - smoothstep(outer, outer + PAD_FADE, across)));
    }
    w
}

pub(crate) fn lattice(ix: i64, iz: i64, seed: u64) -> f64 {
    let mut h = (ix as u64).wrapping_mul(0x9E37_79B9_7F4A_7C15) ^ (iz as u64).wrapping_mul(0xC2B2_AE3D_27D4_EB4F) ^ seed.wrapping_mul(0x1656_67B1_9E37_79F9);
    h ^= h >> 31;
    h = h.wrapping_mul(0xBF58_476D_1CE4_E5B9);
    h ^= h >> 29;
    (h >> 11) as f64 / (1u64 << 53) as f64 * 2.0 - 1.0
}

pub(crate) fn value_noise(x: f64, z: f64, size: f64, seed: u64) -> f64 {
    let (fx, fz) = (x / size, z / size);
    let (ix, iz) = (fx.floor(), fz.floor());
    let (tx, tz) = (fx - ix, fz - iz);
    let (sx, sz) = (tx * tx * (3.0 - 2.0 * tx), tz * tz * (3.0 - 2.0 * tz));
    let (ix, iz) = (ix as i64, iz as i64);
    let a = lattice(ix, iz, seed) + (lattice(ix + 1, iz, seed) - lattice(ix, iz, seed)) * sx;
    let b = lattice(ix, iz + 1, seed) + (lattice(ix + 1, iz + 1, seed) - lattice(ix, iz + 1, seed)) * sx;
    a + (b - a) * sz
}

pub fn rolls(x: f64, z: f64, seed: u64) -> f64 {
    3.2 * value_noise(x, z, 150.0, seed ^ 0x2B) + 1.6 * value_noise(x, z, 60.0, seed ^ 0x6D)
}

pub fn micro_relief(x: f64, z: f64, seed: u64) -> f64 {
    0.32 * value_noise(x, z, 21.0, seed ^ 0x51) + 0.07 * value_noise(x, z, 8.5, seed ^ 0x93)
}

/// The terrain around a height profile, in steps like `ProfileSearch`: a step is a few track points of the
/// nearest-point stamp, one row of the ground, one smoothing sweep or one row of relief.
/// The terrain is the same as one call's.
pub struct TerrainBuild {
    points: Vec<DVec3>,
    sides: Vec<DVec3>,
    prof: Profile,
    road_half: f64,
    pads: Vec<(f64, usize, usize, f64)>,
    rects: Vec<RectPad>,
    p: ElevationParams,
    skip: Vec<bool>,
    flyovers: Vec<bool>,
    x0: f64,
    z0: f64,
    nx: usize,
    nz: usize,
    land: Landscape,
    reach: f64,
    span: i64,
    nearest_d2: Vec<f64>,
    nearest_k: Vec<usize>,
    offset_at: Vec<f64>,
    h: Vec<f64>,
    dist: Vec<f64>,
    flat: Vec<f64>,
    tmp: Vec<f64>,
    /// 0 stamping the track points, 1 the ground, 2 smoothing, 3 relief, 4 done; `at` is
    /// the next point, row or sweep.
    stage: u8,
    at: usize,
}

/// Track points stamped per step.
const STAMP_STEP: usize = 64;
const SWEEPS: usize = 40;

impl TerrainBuild {
    /// `skip` marks track points the terrain must ignore: the stretch of road carried
    /// over another by a bridge or tunnel roof. The ground there follows the road below.
    pub fn new(points: &[DVec3], sides: &[DVec3], prof: Profile, bounds: (f64, f64, f64, f64), road_half: f64, pads: &[(f64, usize, usize, f64)], rects: &[RectPad], p: &ElevationParams, skip: &[bool], flyovers: Vec<bool>) -> TerrainBuild {
        let (bx, bz, bw, bh) = bounds;
        let x0 = bx - p.margin;
        let z0 = bz - p.margin;
        let nx = ((bw + 2.0 * p.margin) / p.cell).ceil() as usize + 1;
        let nz = ((bh + 2.0 * p.margin) / p.cell).ceil() as usize + 1;
        let land = Landscape::new(prof.seed, bx + bw * 0.5, bz + bh * 0.5, bw * 0.5, bh * 0.5);
        let reach = 115.0;
        let span = (reach / p.cell).ceil() as i64;
        TerrainBuild {
            points: points.to_vec(),
            sides: sides.to_vec(),
            prof,
            road_half,
            pads: pads.to_vec(),
            rects: rects.to_vec(),
            p: p.clone(),
            skip: skip.to_vec(),
            flyovers,
            x0,
            z0,
            nx,
            nz,
            land,
            reach,
            span,
            nearest_d2: vec![f64::INFINITY; nx * nz],
            nearest_k: vec![0usize; nx * nz],
            offset_at: Vec::new(),
            h: Vec::new(),
            dist: Vec::new(),
            flat: Vec::new(),
            tmp: Vec::new(),
            stage: 0,
            at: 0,
        }
    }

    /// 0..1 through the work, roughly by time.
    pub fn progress(&self) -> f64 {
        let part = |done: usize, of: usize| done as f64 / of.max(1) as f64;
        match self.stage {
            0 => 0.05 * part(self.at, self.points.len()),
            1 => 0.05 + 0.65 * part(self.at, self.nz),
            2 => 0.7 + 0.25 * part(self.at, SWEEPS),
            3 => 0.95 + 0.05 * part(self.at, self.nz),
            _ => 1.0,
        }
    }

    /// Does the next piece of work; true once only `finish` is left.
    pub(crate) fn step_with_workers(&mut self, workers: usize) -> bool {
        match self.stage {
            0 => self.stamp(),
            1 => self.ground_rows(workers),
            2 => self.sweep(),
            3 => self.relief_row(),
            _ => return true,
        }
        self.stage == 4
    }

    /// The nearest track point to each grid vertex within reach.
    fn stamp(&mut self) {
        let (x0, z0, nx, nz, reach, span) = (self.x0, self.z0, self.nx, self.nz, self.reach, self.span);
        let cell = self.p.cell;
        let end = (self.at + STAMP_STEP).min(self.points.len());
        for k in self.at..end {
            let q = self.points[k];
            if !self.skip.is_empty() && self.skip[k] {
                continue;
            }
            let ci = ((q.x - x0) / cell).round() as i64;
            let cj = ((q.z - z0) / cell).round() as i64;
            for j in (cj - span).max(0)..=(cj + span).min(nz as i64 - 1) {
                let z = z0 + j as f64 * cell;
                let dz2 = (q.z - z) * (q.z - z);
                if dz2 > reach * reach {
                    continue;
                }
                let row = j as usize * nx;
                for i in (ci - span).max(0)..=(ci + span).min(nx as i64 - 1) {
                    let x = x0 + i as f64 * cell;
                    let d2 = (q.x - x) * (q.x - x) + dz2;
                    let idx = row + i as usize;
                    if d2 < self.nearest_d2[idx] {
                        self.nearest_d2[idx] = d2;
                        self.nearest_k[idx] = k;
                    }
                }
            }
        }
        self.at = end;
        if end == self.points.len() {
            let (points, land, prof) = (&self.points, &self.land, &self.prof);
            self.offset_at = (0..points.len()).map(|i| prof.heights[i] - land.eval(points[i].x, points[i].z)).collect();
            self.h = vec![0.0f64; nx * nz];
            self.dist = vec![f64::INFINITY; nx * nz];
            self.flat = vec![0.0f64; nx * nz];
            self.stage = 1;
            self.at = 0;
        }
    }

    /// Heights depend on the finished road and the nearest-point stamp, never
    /// another ground row. The smoothing sweeps start only after the join.
    fn ground_rows(&mut self, workers: usize) {
        let n = self.points.len();
        let (points, sides, prof, skip, land, p) = (&self.points, &self.sides, &self.prof, &self.skip, &self.land, &self.p);
        let (x0, z0, nx) = (self.x0, self.z0, self.nx);
        let band = self.road_half;
        let fill = |j: usize, h: &mut [f64], dist: &mut [f64], flat: &mut [f64]| {
            for i in 0..nx {
                let x = x0 + i as f64 * p.cell;
                let z = z0 + j as f64 * p.cell;
                let idx = j * nx + i;
                if self.nearest_d2[idx].is_infinite() {
                    h[i] = land.eval(x, z);
                    continue;
                }
                let k = self.nearest_k[idx];
                let (ad, base, off) = blended_base(points, sides, &prof.heights, &prof.bank, &self.offset_at, skip, !self.flyovers.is_empty(), k, x, z, band);
                dist[i] = ad;
                let lat = (DVec2::new(x - points[k].x, z - points[k].z)).dot(DVec2::new(sides[k].x, sides[k].z));
                let pad = pad_weight(&self.pads, n, k, lat);
                flat[i] = pad;
                if ad <= band {
                    h[i] = base;
                } else {
                    let natural = land.eval(x, z) + off * (1.0 - smoothstep(band, 110.0, ad));
                    h[i] = base + (natural - base) * smoothstep(0.0, 40.0, ad - band) * (1.0 - pad);
                    for r in &self.rects {
                        let own = (k + n - r.own_from) % n < r.own_len;
                        let w = r.weight(x, z) * if own { 1.0 } else { smoothstep(band + 2.0, band + 18.0, ad) };
                        if w > 0.0 {
                            h[i] += (prof.heights[r.height_index] - h[i]) * w;
                            flat[i] = flat[i].max(w);
                        }
                    }
                }
            }
        };
        if workers == 1 {
            let row = self.at * nx..(self.at + 1) * nx;
            fill(self.at, &mut self.h[row.clone()], &mut self.dist[row.clone()], &mut self.flat[row]);
            self.at += 1;
        } else {
            let rows = self.nz.div_ceil(workers);
            let chunk = nx * rows;
            std::thread::scope(|scope| {
                let bands = self.h.chunks_mut(chunk).zip(self.dist.chunks_mut(chunk)).zip(self.flat.chunks_mut(chunk));
                for (band, ((h, dist), flat)) in bands.enumerate() {
                    scope.spawn(move || {
                        let lines = h.chunks_mut(nx).zip(dist.chunks_mut(nx)).zip(flat.chunks_mut(nx));
                        for (r, ((h, dist), flat)) in lines.enumerate() {
                            fill(band * rows + r, h, dist, flat);
                        }
                    });
                }
            });
            self.at = self.nz;
        }
        if self.at == self.nz {
            self.tmp = self.h.clone();
            self.stage = 2;
            self.at = 0;
        }
    }

    /// One sweep of smoothing the ground off the road.
    fn sweep(&mut self) {
        let (nx, nz) = (self.nx, self.nz);
        let band = self.road_half;
        let (h, tmp, dist, flat) = (&self.h, &mut self.tmp, &self.dist, &self.flat);
        for j in 1..nz - 1 {
            for i in 1..nx - 1 {
                let idx = j * nx + i;
                // Open spans have no retaining walls to hide the step from
                // one approach to the next. Grade the slopes broadly first,
                // then finish at cell resolution. Retain a cell beyond the
                // guardrail so its foot never straddles the break in slope.
                if !self.flyovers.is_empty() && self.flyovers[self.nearest_k[idx]] && dist[idx] > band + self.p.cell && dist[idx] < 45.0 {
                    let r = if self.at < SWEEPS / 2 { 4 } else { 1 };
                    if i >= r && i + r < nx && j >= r && j + r < nz {
                        let avg = 0.25 * (h[idx - r] + h[idx + r] + h[idx - nx * r] + h[idx + nx * r]);
                        tmp[idx] = h[idx] + (avg - h[idx]) * 0.8 * (1.0 - flat[idx]);
                        continue;
                    }
                }
                if dist[idx] <= band + 2.0 {
                    tmp[idx] = h[idx];
                    continue;
                }
                let w = smoothstep(band + 2.0, band + 12.0, dist[idx]) * (1.0 - flat[idx]);
                let avg = 0.25 * (h[idx - 1] + h[idx + 1] + h[idx - nx] + h[idx + nx]);
                tmp[idx] = h[idx] + (avg - h[idx]) * w;
            }
        }
        std::mem::swap(&mut self.h, &mut self.tmp);
        self.at += 1;
        if self.at == SWEEPS {
            self.stage = 3;
            self.at = 0;
        }
    }

    /// Small bumps and rolls on one row, away from the road.
    fn relief_row(&mut self) {
        let (x0, z0, nx) = (self.x0, self.z0, self.nx);
        let band = self.road_half;
        let (cell, seed) = (self.p.cell, self.prof.seed);
        let j = self.at;
        for i in 0..nx {
            let idx = j * nx + i;
            if !self.dist[idx].is_finite() {
                continue;
            }
            let w = smoothstep(band + 8.0, band + 30.0, self.dist[idx]) * (1.0 - self.flat[idx]);
            if w > 0.0 {
                let x = x0 + i as f64 * cell;
                let z = z0 + j as f64 * cell;
                let roll = smoothstep(band + 20.0, band + 70.0, self.dist[idx]);
                self.h[idx] += w * micro_relief(x, z, seed) + w * roll * rolls(x, z, seed);
            }
        }
        self.at += 1;
        if self.at == self.nz {
            self.stage = 4;
            self.at = 0;
        }
    }

    /// The terrain, lifted profile and nearest non-deck track point within the stamp radius.
    pub fn finish(self) -> (Terrain, Profile, Vec<usize>) {
        let TerrainBuild { points, sides, mut prof, road_half, p, skip, flyovers, x0, z0, nx, nz, mut h, dist, nearest_k, .. } = self;
        let n = points.len();
        let lo = h.iter().cloned().fold(f64::INFINITY, f64::min);
        let lift = 0.6 - lo;
        let span_x = (nx - 1) as f64 * p.cell;
        let span_z = (nz - 1) as f64 * p.cell;
        let fade = p.margin * 0.8;
        for j in 0..nz {
            for i in 0..nx {
                let idx = j * nx + i;
                let x = i as f64 * p.cell;
                let z = j as f64 * p.cell;
                let edge = x.min(z).min(span_x - x).min(span_z - z);
                h[idx] = (h[idx] + lift) * smoothstep(0.0, fade, edge);
            }
        }
        for v in prof.heights.iter_mut() {
            *v += lift;
        }
        // Under a deck the ground must stay below the road on top, or the wheels (which take
        // the nearer of deck and terrain) ride up onto a lip where the embankment meets the
        // structure. Cover the deck's full width plus a cell, so no terrain triangle that
        // reaches under the deck edge can poke through it.
        if !skip.is_empty() {
            let reach_lat = road_half + p.cell + 0.5;
            let r = (reach_lat.hypot(2.0) / p.cell).ceil() as i64 + 1;
            for k in 0..n {
                // On a grade, the flat end of the embankment can poke through
                // the first section of the slab where it overlaps the ground.
                let joint = !flyovers.is_empty() && !skip[k] && (skip[(k + n - 1) % n] || skip[(k + 1) % n]);
                if !skip[k] && !joint {
                    continue;
                }
                let (a, b) = (points[(k + n - 1) % n], points[(k + 1) % n]);
                let tan = DVec2::new(b.x - a.x, b.z - a.z).normalize_or_zero();
                let side = DVec2::new(sides[k].x, sides[k].z);
                let q = points[k];
                let half_step = 0.5 * DVec2::new(b.x - q.x, b.z - q.z).length().max(DVec2::new(q.x - a.x, q.z - a.z).length()) + 0.1;
                let ci = ((q.x - x0) / p.cell).round() as i64;
                let cj = ((q.z - z0) / p.cell).round() as i64;
                for j in (cj - r).max(0)..=(cj + r).min(nz as i64 - 1) {
                    for i in (ci - r).max(0)..=(ci + r).min(nx as i64 - 1) {
                        let d = DVec2::new(x0 + i as f64 * p.cell - q.x, z0 + j as f64 * p.cell - q.z);
                        let lat = d.dot(side);
                        // The outer edge of a bend travels farther than the
                        // centre. Overlap cuts by a cell to leave no spikes.
                        let along = d.dot(tan);
                        let extra = if flyovers.is_empty() || joint { 0.0 } else { p.cell };
                        if along.abs() > half_step + extra || lat.abs() > reach_lat {
                            continue;
                        }
                        let road = prof.heights[k] + lat.clamp(-road_half, road_half) * prof.bank[k];
                        let idx = j as usize * nx + i as usize;
                        let ceiling = if joint {
                            // Ease back to the road at the last overlap point.
                            let into = if skip[(k + 1) % n] { along } else { -along };
                            road + prof.grade[k] * along - DECK_GAP * smoothstep(-half_step * 2.0, half_step, into)
                        } else {
                            road - DECK_GAP
                        };
                        h[idx] = h[idx].min(ceiling);
                    }
                }
            }
        }
        let cx = nx - 1;
        let cz = nz - 1;
        let mut solid = vec![0u8; cx * cz];
        for j in 0..cz {
            for i in 0..cx {
                let near = [j * nx + i, j * nx + i + 1, (j + 1) * nx + i, (j + 1) * nx + i + 1].iter().any(|&v| dist[v] <= p.solid_radius);
                solid[j * cx + i] = near as u8;
            }
        }
        let bx = cx / BLOCK;
        let bz = cz / BLOCK;
        for j in 0..cz {
            for i in 0..cx {
                if i >= bx * BLOCK || j >= bz * BLOCK {
                    solid[j * cx + i] = 1;
                }
            }
        }
        for bj in 0..bz {
            for bi in 0..bx {
                let any = (0..BLOCK).any(|dj| (0..BLOCK).any(|di| solid[(bj * BLOCK + dj) * cx + bi * BLOCK + di] == 1));
                if any {
                    for dj in 0..BLOCK {
                        for di in 0..BLOCK {
                            solid[(bj * BLOCK + dj) * cx + bi * BLOCK + di] = 1;
                        }
                    }
                }
            }
        }
        (Terrain { x0, z0, cell: p.cell, nx, nz, h: h.iter().map(|v| *v as f32).collect(), solid }, prof, nearest_k)
    }
}

impl Terrain {
    /// TerrainBuild marks partial and mixed blocks entirely solid. Each solid cell
    /// contributes two triangles, as does each whole block of non-solid cells.
    pub fn collision_triangle_count(&self) -> usize {
        let fine = self.solid.iter().filter(|&&s| s == 1).count();
        2 * (fine + (self.solid.len() - fine) / (BLOCK * BLOCK))
    }

    /// Stream in grid order so the engine can fill its packed buffer directly.
    pub fn visit_collision_triangles(&self, mut emit: impl FnMut([DVec3; 3])) {
        for j in 0..self.nz - 1 {
            for i in 0..self.nx - 1 {
                let pair = if self.is_solid(i, j) {
                    self.triangles(i, j, 1)
                } else if i % BLOCK == 0 && j % BLOCK == 0 {
                    self.triangles(i, j, BLOCK)
                } else {
                    continue;
                };
                for tri in pair {
                    emit(tri);
                }
            }
        }
    }

    #[inline]
    pub fn vertex(&self, i: usize, j: usize) -> DVec3 {
        DVec3::new(self.x0 + i as f64 * self.cell, self.h[j * self.nx + i] as f64, self.z0 + j as f64 * self.cell)
    }

    /// The two triangles of a square `step` cells wide.
    fn triangles(&self, i: usize, j: usize, step: usize) -> [[DVec3; 3]; 2] {
        let v00 = self.vertex(i, j);
        let v10 = self.vertex(i + step, j);
        let v01 = self.vertex(i, j + step);
        let v11 = self.vertex(i + step, j + step);
        [[v00, v01, v11], [v00, v11, v10]]
    }

    pub fn is_solid(&self, i: usize, j: usize) -> bool {
        i + 1 < self.nx && j + 1 < self.nz && self.solid[j * (self.nx - 1) + i] == 1
    }

    pub fn ray(&self, origin: DVec3, dir: DVec3, max_dist: f64) -> Option<(DVec3, DVec3)> {
        let end = origin + dir * max_dist;
        let min_x = origin.x.min(end.x);
        let max_x = origin.x.max(end.x);
        let min_z = origin.z.min(end.z);
        let max_z = origin.z.max(end.z);
        let i0 = ((min_x - self.x0) / self.cell).floor() as i64;
        let i1 = ((max_x - self.x0) / self.cell).floor() as i64;
        let j0 = ((min_z - self.z0) / self.cell).floor() as i64;
        let j1 = ((max_z - self.z0) / self.cell).floor() as i64;
        let mut best: Option<(f64, DVec3)> = None;
        let mut blocks: Vec<(usize, usize)> = Vec::new();
        for j in j0.max(0)..=j1.min(self.nz as i64 - 2) {
            for i in i0.max(0)..=i1.min(self.nx as i64 - 2) {
                let (iu, ju) = (i as usize, j as usize);
                let tris = if self.is_solid(iu, ju) {
                    self.triangles(iu, ju, 1)
                } else {
                    let block = (iu / BLOCK, ju / BLOCK);
                    if blocks.contains(&block) {
                        continue;
                    }
                    blocks.push(block);
                    self.triangles(block.0 * BLOCK, block.1 * BLOCK, BLOCK)
                };
                for tri in tris {
                    if let Some((t, nrm)) = ray_triangle(origin, dir, &tri) {
                        if t <= max_dist && best.map_or(true, |b| t < b.0) {
                            best = Some((t, nrm));
                        }
                    }
                }
            }
        }
        best.map(|(t, nrm)| (origin + dir * t, nrm))
    }

    pub fn height_at(&self, x: f64, z: f64) -> Option<f64> {
        self.ray(DVec3::new(x, 1000.0, z), DVec3::NEG_Y, 2000.0).map(|(p, _)| p.y)
    }
}

pub fn ray_triangle(origin: DVec3, dir: DVec3, tri: &[DVec3; 3]) -> Option<(f64, DVec3)> {
    let e1 = tri[1] - tri[0];
    let e2 = tri[2] - tri[0];
    let mut normal = e1.cross(e2);
    if normal.y < 0.0 {
        normal = -normal;
    }
    let normal = normal.normalize();
    if dir.dot(normal) >= 0.0 {
        return None;
    }
    let pv = dir.cross(e2);
    let det = e1.dot(pv);
    if det.abs() < 1e-12 {
        return None;
    }
    let inv = 1.0 / det;
    let tv = origin - tri[0];
    let u = tv.dot(pv) * inv;
    if !(-1e-9..=1.0 + 1e-9).contains(&u) {
        return None;
    }
    let qv = tv.cross(e1);
    let v = dir.dot(qv) * inv;
    if v < -1e-9 || u + v > 1.0 + 1e-9 {
        return None;
    }
    let t = e2.dot(qv) * inv;
    if t < 0.0 {
        return None;
    }
    Some((t, normal))
}
