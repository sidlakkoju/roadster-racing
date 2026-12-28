use crate::elevation::{ElevationParams, Profile, ProfileSearch, RectPad, Terrain, TerrainBuild};
use crate::sketch::{find_crossings, Crossing, Structure};
use crate::ground::DRY_SAND_GRIP;
use crate::tuning::smoothstep as ease;
use glam::{DVec3, Vec3};
use std::sync::Arc;

pub const SAMPLE_SPACING: f64 = 2.0;
pub const HALF_WIDTH: f64 = 6.5;
pub const CURB_WIDTH: f64 = 1.4;
pub const VERGE_WIDTH: f64 = 45.0;
pub const CURB_CURVATURE: f64 = 1.0 / 90.0;
pub const ROAD_GRIP: f64 = 1.0;
pub const CURB_GRIP: f64 = 0.92;
// Gameplay tuning for a uniformly wet circuit on treaded tires. Painted
// kerbs lose a little more bite, but stay grippier than unpaved grass.
pub const WET_ROAD_GRIP: f64 = 0.82;
pub const WET_CURB_GRIP: f64 = 0.70;
pub const GRASS_GRIP: f64 = 0.62;
pub const GRAVEL_GRIP: f64 = 0.5;
/// Extra rolling resistance (fraction of wheel load) on loose gravel: the tyre climbs out of its own rut.
pub const GRAVEL_ROLLING: f64 = 0.12;
/// Sinkage drag (fraction of wheel load) as the tyre ploughs through gravel, growing with speed up to GRAVEL_SINK_SPEED.
pub const GRAVEL_SINKAGE: f64 = 0.33;
pub const GRAVEL_SINK_SPEED: f64 = 30.0;
pub const GRAVEL_GAP: f64 = 1.5;
pub const GRAVEL_DEPTH: f64 = 18.0;
pub const RUNOFF_DEPTH: f64 = 10.0;
pub const ZONE_CURVATURE: f64 = 1.0 / 400.0;
pub const ZONE_MIN_TURN_DEG: f64 = 15.0;
pub const FAST_CORNER_RADIUS: f64 = 25.0;
pub const ZONE_LEAD: i64 = 8;
pub const ZONE_TRAIL: i64 = 25;
pub const FIELD_REACH: f64 = 48.0;
pub const START_SHIFT: f64 = 150.0;
pub const CURB_EXTEND: i64 = 6;
pub const ROAD_STRIP: f64 = 1.0;
pub const ROAD_LIFT: f64 = 0.012;
pub const TERRAIN_DROP: f64 = 0.02;
pub const UNDER_ROAD_SINK: f64 = 0.3;
pub const FINE_CORRIDOR: f64 = HALF_WIDTH + CURB_WIDTH + 3.0;
pub const STRAIGHT_CURVATURE: f64 = 1.0 / 500.0;
pub const PIT_WALL_GAP: f64 = 2.5;
pub const PIT_WALL_DEPTH: f64 = 2.5;
pub const PIT_LANE_WIDTH: f64 = 13.5;
pub const PIT_TAPER: f64 = 30.0;
pub const PIT_LANE_MAX_BEFORE: f64 = 110.0;
pub const PIT_LANE_MAX_AFTER: f64 = 50.0;
pub const PADDOCK_DEPTH: f64 = 60.0;
pub const STAND_DEPTH: f64 = 28.0;
pub const PAD_MARGIN: f64 = 10.0;
pub const GRAVEL_TAPER: f64 = 12.0;
pub const RUNOFF_TAPER: f64 = 16.0;
pub const EDGE_DILATE: i64 = 4;
pub const EDGE_BLUR: i64 = 4;
pub const PIT_ROAD_WIDTH: f64 = 6.0;
pub const PIT_DIVERGE: f64 = 26.0;
pub const PIT_DECEL: f64 = 12.0;
pub const PIT_SWING: f64 = 32.0;
pub const PIT_JOIN: f64 = 12.0;
pub const PIT_ACCEL: f64 = 45.0;
pub const PIT_MERGE: f64 = 30.0;
pub const PIT_NOSE_CLEAR: f64 = 1.2;
pub const PIT_SWING_START: f64 = 0.25;
pub const PIT_NOSE_ROUND: f64 = 3.0;
pub const PIT_ROAD_PAD: f64 = 24.0;
pub const PIT_CURB_CLEAR: f64 = 3.0;
pub const KERB_GAP_FILL: usize = 6;
pub const PIT_BUILDING_LENGTH: f64 = 130.0;
/// Venue sizes S, M, L (`FurnitureCatalog.VENUES` in the game holds the matching models):
/// pit building length and the shortest pit lane each needs: the garages must face the lane,
/// not the entry or exit road. L is the built-in circuit's.
pub const VENUE_BUILDING: [f64; 3] = [58.0, 94.0, PIT_BUILDING_LENGTH];
pub const VENUE_LANE_MIN: [f64; 3] = [60.0, 96.0, 132.0];
/// Depth of the pit side without the paddock behind the garages (lane, building, a service road).
pub const PIT_ONLY_DEPTH: f64 = 20.0;
/// How close another stretch of track may come to the venue: road, kerb and room for a barrier.
pub const VENUE_CLEAR: f64 = HALF_WIDTH + CURB_WIDTH + 8.0;
pub const PADDOCK_PAD_EXTRA: f64 = 15.0;
/// Paved returns either side of the garages, inside the flat pad (build_buildings.py).
const PADDOCK_RETURN: f64 = 13.0;
pub const GRAVEL_SINK: f64 = 0.13;
pub const GRAVEL_LIP: f64 = 0.6;
pub const GRAVEL_WANDER_IN: f64 = 0.9;
pub const GRAVEL_WANDER_OUT: f64 = 0.3;

pub const DEFAULT_CONTROL_POINTS: [(f64, f64); 23] = [
    (-200.0, 0.0), (150.0, 0.0), (230.0, -15.0), (260.0, -70.0),
    (255.0, -130.0), (215.0, -165.0), (150.0, -170.0), (120.0, -200.0),
    (135.0, -235.0), (110.0, -270.0), (40.0, -280.0), (-20.0, -255.0),
    (-60.0, -200.0), (-120.0, -190.0), (-170.0, -230.0), (-215.0, -240.0),
    (-245.0, -210.0), (-235.0, -170.0), (-200.0, -150.0), (-180.0, -110.0),
    (-230.0, -60.0), (-258.0, -24.0), (-250.0, -2.0),
];
pub const DEFAULT_ORIGIN_OFFSET: (f64, f64, f64) = (0.0, 0.0, 520.0);

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Surface {
    Road,
    Curb,
    Grass,
    Gravel,
    /// Only beyond the circuit, on the coast (see ground.rs).
    Sand,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Default)]
pub enum Zone {
    #[default]
    None,
    Gravel,
    Tarmac,
}

pub struct SurfaceField {
    pub x0: f64,
    pub z0: f64,
    pub cell: f64,
    pub nx: usize,
    pub nz: usize,
    pub data: Vec<f32>,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Paddock {
    pub side: f64,
    pub entry: f64,
    pub lane_from: f64,
    pub lane_to: f64,
    pub exit: f64,
    pub wall: f64,
    pub lane_inner: f64,
    pub lane_outer: f64,
    pub pad_outer: f64,
    pub stand_outer: f64,
    pub entry_swing: f64,
    pub entry_join: f64,
    pub entry_nose: f64,
    pub exit_swing: f64,
    pub exit_join: f64,
    pub exit_nose: f64,
    pub building_length: f64,
    /// 0 = S, 1 = M, 2 = L (see `VENUE_BUILDING`).
    pub size: u8,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct PitBand {
    pub paved_inner: f64,
    pub paved_outer: f64,
    pub road_inner: f64,
    pub road_outer: f64,
}

impl Paddock {
    pub fn nose_lat(&self) -> f64 {
        self.wall + PIT_NOSE_CLEAR
    }

    pub fn band(&self, s: f64) -> Option<PitBand> {
        if s < self.entry || s > self.exit {
            return None;
        }
        let span = self.lane_outer - HALF_WIDTH;
        let (road_inner, road_outer, nose) = if s < self.lane_from {
            let inner = HALF_WIDTH + (self.lane_inner - HALF_WIDTH) * ease(self.entry_swing, self.entry_join, s);
            (inner, HALF_WIDTH + span * ease(self.entry, self.lane_from, s), s - self.entry_nose)
        } else if s <= self.lane_to {
            (self.lane_inner, self.lane_outer, PIT_NOSE_ROUND)
        } else {
            let inner = HALF_WIDTH + (self.lane_inner - HALF_WIDTH) * (1.0 - ease(self.exit_swing, self.exit_join, s));
            (inner, HALF_WIDTH + span * (1.0 - ease(self.lane_to, self.exit, s)), self.exit_nose - s)
        };
        let paved_inner = if nose <= 0.0 {
            HALF_WIDTH
        } else if nose < PIT_NOSE_ROUND {
            let t = 1.0 - nose / PIT_NOSE_ROUND;
            HALF_WIDTH + (road_inner - HALF_WIDTH) * (1.0 - t * t).sqrt()
        } else {
            road_inner
        };
        let apron = if s >= self.lane_from && s <= self.lane_to { HALF_WIDTH } else { road_inner };
        Some(PitBand { paved_inner: paved_inner.min(road_inner).min(apron), paved_outer: road_outer, road_inner, road_outer })
    }

    fn on_apron(&self, along: f64, across: f64) -> bool {
        let past_end = along.abs() - 0.5 * self.building_length;
        if past_end <= 0.0 {
            return (self.lane_outer..=self.pad_outer).contains(&across);
        }
        // Each side apron overlaps the tapered edge of the pit road by 95 cm.
        self.pad_outer - self.lane_outer >= PADDOCK_DEPTH
            && past_end <= PADDOCK_RETURN
            && (self.lane_outer - 0.95..=self.pad_outer).contains(&across)
    }

    pub fn is_paved(&self, s: f64, lat_p: f64) -> bool {
        if self.on_apron(s - self.centre(), lat_p) {
            return true;
        }
        self.band(s).is_some_and(|b| lat_p >= b.paved_inner && lat_p <= b.paved_outer)
    }

    pub fn centre(&self) -> f64 {
        0.5 * (self.lane_from + self.lane_to)
    }

    pub fn paddock_span(&self) -> (f64, f64) {
        let half = (0.5 * self.building_length).max(0.5 * (self.lane_to - self.lane_from));
        (self.centre() - half - PADDOCK_PAD_EXTRA, self.centre() + half + PADDOCK_PAD_EXTRA)
    }

    pub fn pads(&self) -> [Pad; 3] {
        [
            Pad { side: self.side, from: self.entry - PAD_MARGIN, to: self.lane_from, outer: PIT_ROAD_PAD },
            Pad { side: self.side, from: self.lane_to, to: self.exit + PAD_MARGIN, outer: PIT_ROAD_PAD },
            Pad { side: -self.side, from: self.lane_from, to: self.lane_to, outer: self.stand_outer },
        ]
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Pad {
    pub side: f64,
    pub from: f64,
    pub to: f64,
    pub outer: f64,
}

/// A pit lane may follow a gentle bend (radius over 300 m) when the track has no straight
/// long enough; many real pit lanes do.
pub const GENTLE_CURVATURE: f64 = 1.0 / 300.0;

fn find_paddock(curvature: &[f64], zone: &[Zone], curbed: &[u8], station: &[f64], length: f64) -> Option<Paddock> {
    find_paddock_within(curvature, zone, curbed, station, length, STRAIGHT_CURVATURE).or_else(|| find_paddock_within(curvature, zone, curbed, station, length, GENTLE_CURVATURE))
}

fn find_paddock_within(curvature: &[f64], zone: &[Zone], curbed: &[u8], station: &[f64], length: f64, max_curvature: f64) -> Option<Paddock> {
    let n = curvature.len();
    let straight = |i: usize| curvature[i].abs() < max_curvature && zone[i] == Zone::None;
    if !straight(0) {
        return None;
    }
    let mut a = 0usize;
    while a < n && straight(wrapi(-(a as i64) - 1, n)) {
        a += 1;
    }
    let mut b = 0usize;
    while b < n && straight((b + 1) % n) {
        b += 1;
    }
    if a + b >= n {
        return None;
    }
    let before = length - station[n - a];
    let after = station[b];
    let lane_from = -(before - 5.0 - PIT_TAPER).min(PIT_LANE_MAX_BEFORE);
    let lane_to = (after - 40.0 - PIT_TAPER).min(PIT_LANE_MAX_AFTER);
    let lane_len = lane_to - lane_from;
    // The pit building is centred on the lane and must stay on the straight (the built-in
    // circuit's 130 m building reaches 3 m past the lane at the start end, and fits).
    let centre = 0.5 * (lane_from + lane_to);
    let room = 2.0 * (centre + before - 20.0).min(after - 20.0 - centre);
    let Some(size) = (0..3).rev().find(|&k| lane_len >= VENUE_LANE_MIN[k] && VENUE_BUILDING[k] <= room) else {
        return None;
    };
    let turning: f64 = curvature.iter().sum();
    let side = if turning >= 0.0 { -1.0 } else { 1.0 };
    let wall = HALF_WIDTH + PIT_WALL_GAP;
    let lane_inner = wall + PIT_WALL_DEPTH;
    let lane_outer = lane_inner + PIT_LANE_WIDTH;
    let rel = |i: usize| if station[i] > length * 0.5 { station[i] - length } else { station[i] };
    let mut curb_before = -length * 0.5;
    let mut curb_after = length * 0.5;
    for i in 0..n {
        if curbed[i] == 1 {
            let s = rel(i);
            if s < 0.0 {
                curb_before = curb_before.max(s + SAMPLE_SPACING);
            } else {
                curb_after = curb_after.min(s - SAMPLE_SPACING);
            }
        }
    }
    let entry_room = lane_from - PIT_JOIN - (curb_before + PIT_CURB_CLEAR);
    let entry_need = PIT_SWING + PIT_DECEL + PIT_DIVERGE;
    let ek = (entry_room / entry_need).clamp(0.3, 1.0);
    let entry_join = lane_from - PIT_JOIN * ek;
    let entry = entry_join - (PIT_SWING + PIT_DECEL + PIT_DIVERGE) * ek;
    let entry_swing = entry + (entry_join - entry) * PIT_SWING_START;
    let exit_room = (curb_after - PIT_CURB_CLEAR) - (lane_to + PIT_JOIN);
    let exit_need = PIT_SWING + PIT_ACCEL + PIT_MERGE;
    let xk = (exit_room / exit_need).clamp(0.3, 1.0);
    let exit_swing = lane_to + PIT_JOIN * xk;
    let exit = exit_swing + (PIT_SWING + PIT_ACCEL + PIT_MERGE) * xk;
    let exit_join = (exit_swing + (entry_join - entry_swing)).min(exit - 6.0);
    let nose_lat = wall + PIT_NOSE_CLEAR;
    let swing_at = |frac: f64| {
        let mut lo = 0.0;
        let mut hi = 1.0;
        for _ in 0..40 {
            let mid = 0.5 * (lo + hi);
            if mid * mid * (3.0 - 2.0 * mid) < frac {
                lo = mid;
            } else {
                hi = mid;
            }
        }
        0.5 * (lo + hi)
    };
    let t = swing_at((nose_lat - HALF_WIDTH) / (lane_inner - HALF_WIDTH));
    let entry_nose = entry_swing + (entry_join - entry_swing) * t;
    let exit_nose = exit_join - (exit_join - exit_swing) * t;
    Some(Paddock {
        side,
        entry,
        lane_from,
        lane_to,
        exit,
        wall,
        lane_inner,
        lane_outer,
        pad_outer: lane_outer + PADDOCK_DEPTH,
        stand_outer: wall + STAND_DEPTH,
        entry_swing,
        entry_join,
        entry_nose,
        exit_swing,
        exit_join,
        exit_nose,
        building_length: VENUE_BUILDING[size],
        size: size as u8,
    })
}

fn fill_kerb_gaps(curbed: &[u8]) -> Vec<u8> {
    let n = curbed.len();
    let mut out = curbed.to_vec();
    for i in 0..n {
        if curbed[i] == 0 && curbed[(i + n - 1) % n] == 1 {
            let mut j = 0;
            while j <= KERB_GAP_FILL && curbed[(i + j) % n] == 0 {
                j += 1;
            }
            if j <= KERB_GAP_FILL {
                for k in 0..j {
                    out[(i + k) % n] = 1;
                }
            }
        }
    }
    out
}

fn zone_edges(curbed: &[u8], zone: &[Zone], zone_side: &[i8], station: &[f64]) -> (Vec<f64>, Vec<f64>, Vec<f64>) {
    let n = curbed.len();
    let edge: Vec<f64> = (0..n).map(|i| HALF_WIDTH + if curbed[i] == 1 { CURB_WIDTH } else { 0.0 }).collect();
    let dilated: Vec<f64> = (0..n).map(|i| (-EDGE_DILATE..=EDGE_DILATE).map(|k| edge[wrapi(i as i64 + k, n)]).fold(f64::MIN, f64::max)).collect();
    let smooth: Vec<f64> = (0..n).map(|i| (-EDGE_BLUR..=EDGE_BLUR).map(|k| dilated[wrapi(i as i64 + k, n)]).sum::<f64>() / (2 * EDGE_BLUR + 1) as f64).collect();
    let length = station[n];
    let mut g_in = vec![0.0; n];
    let mut g_out = vec![0.0; n];
    let mut r_out = vec![0.0; n];
    let mut near_side = vec![0i8; n];
    for i in 0..n {
        let mut best = (usize::MAX, 0i8);
        for k in 0..n as i64 / 2 {
            for d in [k, -k] {
                let j = wrapi(i as i64 + d, n);
                if zone_side[j] != 0 && best.0 == usize::MAX {
                    best = (k as usize, zone_side[j]);
                }
            }
            if best.0 != usize::MAX {
                break;
            }
        }
        near_side[i] = if best.1 == 0 { 1 } else { best.1 };
    }
    for i in 0..n {
        let sd = near_side[i] as f64;
        g_in[i] = sd * (smooth[i] + GRAVEL_GAP);
        g_out[i] = g_in[i];
        r_out[i] = sd * HALF_WIDTH;
    }
    let mut start = 0;
    while start < n && zone[start] == zone[wrapi(start as i64 - 1, n)] && zone_side[start] == zone_side[wrapi(start as i64 - 1, n)] {
        start += 1;
    }
    if start == n {
        start = 0;
    }
    let mut i = start;
    while i < start + n {
        let a = i;
        let (kind, sd) = (zone[a % n], zone_side[a % n]);
        let mut b = a + 1;
        while b < start + n && zone[b % n] == kind && zone_side[b % n] == sd {
            b += 1;
        }
        i = b;
        if kind == Zone::None || sd == 0 {
            continue;
        }
        let at = |k: usize| station[k % n] + if k >= n { length } else { 0.0 };
        let side = sd as f64;
        for k in a..b {
            let j = k % n;
            let u = (at(k) - at(a)).min(at(b - 1) - at(k)).max(0.0);
            match kind {
                Zone::Gravel => {
                    let st = at(k);
                    let wander_in = GRAVEL_WANDER_IN * (0.5 + 0.3 * (st / 7.3 + 1.1).sin() + 0.2 * (st / 2.9 + 0.4).sin());
                    let wander_out = GRAVEL_WANDER_OUT * (0.6 * (st / 11.7 + 2.3).sin() + 0.4 * (st / 4.3 + 0.9).sin());
                    let full = if u <= 1e-6 { 0.0 } else { 0.4 + 0.6 * (u / GRAVEL_TAPER).clamp(0.0, 1.0) };
                    let inner = smooth[j] + GRAVEL_GAP + wander_in * full;
                    let w = ((GRAVEL_DEPTH + wander_out) * full - wander_in * full).max(0.0);
                    g_in[j] = side * inner;
                    g_out[j] = side * (inner + w);
                }
                Zone::Tarmac => {
                    let w = (smooth[j] - HALF_WIDTH + RUNOFF_DEPTH) * ease(0.0, RUNOFF_TAPER, u);
                    r_out[j] = side * (HALF_WIDTH + w);
                }
                Zone::None => {}
            }
        }
    }
    (g_in, g_out, r_out)
}

#[derive(Clone, Copy, Debug, Default)]
pub struct Rect2 {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl Rect2 {
    fn expand(self, px: f64, py: f64) -> Rect2 {
        let x0 = self.x.min(px);
        let y0 = self.y.min(py);
        let x1 = (self.x + self.w).max(px);
        let y1 = (self.y + self.h).max(py);
        Rect2 { x: x0, y: y0, w: x1 - x0, h: y1 - y0 }
    }

    fn grow(self, by: f64) -> Rect2 {
        Rect2 { x: self.x - by, y: self.y - by, w: self.w + 2.0 * by, h: self.h + 2.0 * by }
    }

    pub fn has_point(&self, px: f64, py: f64) -> bool {
        px >= self.x && py >= self.y && px < self.x + self.w && py < self.y + self.h
    }
}

#[derive(Clone, Debug)]
pub struct Track {
    /// The layout this track was built from (its hash identifies caches and AI tunes).
    pub control_points: Vec<(f64, f64)>,
    pub points: Vec<DVec3>,
    pub tangents: Vec<DVec3>,
    pub sides: Vec<DVec3>,
    pub curvature: Vec<f64>,
    pub curbed: Vec<u8>,
    pub kerb: Vec<u8>,
    pub zone: Vec<Zone>,
    pub zone_side: Vec<i8>,
    pub length: f64,
    pub bounds: Rect2,
    /// Tarmac away from the circuit (the playground's lot, runway and taxiway).
    pub paved: Vec<Rect2>,
    pub heights: Vec<f64>,
    pub grade: Vec<f64>,
    pub vcurv: Vec<f64>,
    pub bank: Vec<f64>,
    pub elevation_seed: u64,
    /// The profile was lifted to clear a corner of a crossing's deck (elevation::CORNER_CLEARANCE).
    pub pinched: bool,
    pub terrain: Option<Arc<Terrain>>,
    pub station: Vec<f64>,
    pub paddock: Option<Paddock>,
    pub gravel_in: Vec<f64>,
    pub gravel_out: Vec<f64>,
    pub runoff_out: Vec<f64>,
    /// Where the track passes over itself (empty for a track that never crosses).
    pub crossings: Vec<Crossing>,
    /// Driving surface of the over roads at the crossings, which the terrain cannot carry.
    pub deck: Vec<[DVec3; 3]>,
    deck_grid: DeckGrid,
}

/// Which of `Track::deck`'s triangles lie over each square of the ground. Building a track casts
/// millions of rays at the deck and a race casts one per wheel per step, so `deck_ray` cannot
/// afford to try every triangle.
#[derive(Clone, Debug, Default)]
struct DeckGrid {
    x0: f64,
    z0: f64,
    nx: usize,
    nz: usize,
    /// Where each cell's triangles start in `tris`, and one more entry for the end of the last.
    start: Vec<u32>,
    tris: Vec<u32>,
}

impl DeckGrid {
    const CELL: f64 = 4.0;
    /// Every triangle's box is widened by this, far more than `ray_triangle`'s tolerance.
    const PAD: f64 = 0.01;

    fn new(deck: &[[DVec3; 3]]) -> DeckGrid {
        if deck.is_empty() {
            return DeckGrid::default();
        }
        let bounds = |points: &mut dyn Iterator<Item = DVec3>| {
            let (lo, hi) = points.fold((DVec3::INFINITY, DVec3::NEG_INFINITY), |(lo, hi), p| (lo.min(p), hi.max(p)));
            (lo - DVec3::splat(DeckGrid::PAD), hi + DVec3::splat(DeckGrid::PAD))
        };
        let (lo, hi) = bounds(&mut deck.iter().flatten().copied());
        let count = |size: f64| (size / DeckGrid::CELL) as usize + 1;
        let mut grid = DeckGrid { x0: lo.x, z0: lo.z, nx: count(hi.x - lo.x), nz: count(hi.z - lo.z), ..Default::default() };
        let mut cells: Vec<Vec<u32>> = vec![Vec::new(); grid.nx * grid.nz];
        for (k, tri) in deck.iter().enumerate() {
            let (a, b) = bounds(&mut tri.iter().copied());
            grid.visit(a, b, |c| cells[c].push(k as u32));
        }
        grid.start.push(0);
        for cell in cells {
            grid.tris.extend(cell);
            grid.start.push(grid.tris.len() as u32);
        }
        grid
    }

    /// Calls `f` with every cell that the ground box between two corners touches.
    fn visit(&self, a: DVec3, b: DVec3, mut f: impl FnMut(usize)) {
        let span = |lo: f64, hi: f64, origin: f64, count: usize| {
            let at = |v: f64| ((v - origin) / DeckGrid::CELL).floor() as i64;
            at(lo).max(0)..=at(hi).min(count as i64 - 1)
        };
        for j in span(a.z.min(b.z), a.z.max(b.z), self.z0, self.nz) {
            for i in span(a.x.min(b.x), a.x.max(b.x), self.x0, self.nx) {
                f(j as usize * self.nx + i as usize);
            }
        }
    }
}

/// Extra rolling resistance coefficient of a surface, on top of the tyre's own.
pub fn rolling_of(kind: Surface) -> f64 {
    match kind {
        Surface::Gravel => GRAVEL_ROLLING,
        _ => 0.0,
    }
}

/// Drag coefficient (fraction of wheel load) from the tyre sinking into the surface at `speed` m/s.
pub fn sinkage_of(kind: Surface, speed: f64) -> f64 {
    match kind {
        Surface::Gravel => GRAVEL_SINKAGE * (speed / GRAVEL_SINK_SPEED).min(1.0),
        _ => 0.0,
    }
}

/// Half-width of a bridge or tunnel-roof deck: road, kerb and a 1 m strip to the parapet.
pub const DECK_HALF: f64 = HALF_WIDTH + CURB_WIDTH + 1.0;

pub fn grip_of(kind: Surface) -> f64 {
    match kind {
        Surface::Road => ROAD_GRIP,
        Surface::Curb => CURB_GRIP,
        Surface::Grass => GRASS_GRIP,
        Surface::Gravel => GRAVEL_GRIP,
        Surface::Sand => DRY_SAND_GRIP,
    }
}

fn runoff_zones(curvature: &[f64]) -> (Vec<Zone>, Vec<i8>) {
    let n = curvature.len();
    let mut zone = vec![Zone::None; n];
    let mut side = vec![0i8; n];
    let mut i = 0;
    while i < n {
        if curvature[i].abs() <= ZONE_CURVATURE {
            i += 1;
            continue;
        }
        let sign = curvature[i].signum();
        let mut j = i;
        let mut turn = 0.0;
        let mut min_r = f64::MAX;
        while j < n && curvature[j].abs() > ZONE_CURVATURE && curvature[j].signum() == sign {
            turn += curvature[j] * SAMPLE_SPACING;
            min_r = min_r.min(1.0 / curvature[j].abs());
            j += 1;
        }
        if turn.abs().to_degrees() > ZONE_MIN_TURN_DEG {
            let kind = if min_r >= FAST_CORNER_RADIUS { Zone::Gravel } else { Zone::Tarmac };
            for k in (i as i64 - ZONE_LEAD)..(j as i64 + ZONE_TRAIL) {
                let w = wrapi(k, n);
                if zone[w] == Zone::None || kind == Zone::Gravel {
                    zone[w] = kind;
                    side[w] = sign as i8;
                }
            }
        }
        i = j.max(i + 1);
    }
    (zone, side)
}

pub(crate) fn wrapi(v: i64, n: usize) -> usize {
    v.rem_euclid(n as i64) as usize
}

fn catmull_rom(p0: Vec3, p1: Vec3, p2: Vec3, p3: Vec3, t: f64) -> Vec3 {
    let t2 = t * t;
    let t3 = t2 * t;
    0.5 * ((2.0 * p1) + (-p0 + p2) * t as f32 + (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 as f32 + (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3 as f32)
}

fn gd_normalized(v: Vec3) -> Vec3 {
    let lsq = v.length_squared();
    if lsq == 0.0 {
        return Vec3::ZERO;
    }
    let l = lsq.sqrt();
    Vec3::new(v.x / l, v.y / l, v.z / l)
}

fn signed_angle_to(a: Vec3, b: Vec3, axis: Vec3) -> f32 {
    let c = a.cross(b);
    let unsigned = c.length().atan2(a.dot(b));
    if c.dot(axis) < 0.0 {
        -unsigned
    } else {
        unsigned
    }
}

impl Default for Track {
    fn default() -> Self {
        Track::new(&DEFAULT_CONTROL_POINTS, DEFAULT_ORIGIN_OFFSET)
    }
}

impl Track {
    pub fn new(control_points: &[(f64, f64)], origin_offset: (f64, f64, f64)) -> Track {
        let off = Vec3::new(origin_offset.0 as f32, origin_offset.1 as f32, origin_offset.2 as f32);
        let cps: Vec<Vec3> = control_points.iter().map(|c| Vec3::new(c.0 as f32, 0.0, c.1 as f32) + off).collect();
        let n = cps.len();
        let mut dense: Vec<Vec3> = Vec::new();
        for i in 0..n {
            let p0 = cps[wrapi(i as i64 - 1, n)];
            let p1 = cps[i];
            let p2 = cps[wrapi(i as i64 + 1, n)];
            let p3 = cps[wrapi(i as i64 + 2, n)];
            let steps = 8.max((p1.distance(p2) as f64 / 0.5) as i64);
            for s in 0..steps {
                dense.push(catmull_rom(p0, p1, p2, p3, s as f64 / steps as f64));
            }
        }
        let mut points: Vec<Vec3> = vec![dense[0]];
        let mut acc = 0.0f64;
        for i in 1..dense.len() {
            acc += dense[i].distance(dense[i - 1]) as f64;
            if acc >= SAMPLE_SPACING {
                points.push(dense[i]);
                acc = 0.0;
            }
        }
        let mut shift = 0usize;
        let mut run = 0.0f64;
        while run < START_SHIFT && shift < points.len() - 1 {
            run += points[shift].distance(points[shift + 1]) as f64;
            shift += 1;
        }
        points.rotate_left(shift);
        let count = points.len();
        let mut tangents32 = vec![Vec3::ZERO; count];
        let mut length = 0.0f64;
        for i in 0..count {
            let prev = points[wrapi(i as i64 - 1, count)];
            let next = points[wrapi(i as i64 + 1, count)];
            tangents32[i] = gd_normalized(next - prev);
            length += points[i].distance(next) as f64;
        }
        let mut bounds = Rect2 { x: points[0].x as f64, y: points[0].z as f64, w: 0.0, h: 0.0 };
        for p in &points {
            bounds = bounds.expand(p.x as f64, p.z as f64);
        }
        bounds = bounds.grow(VERGE_WIDTH);
        let mut curvature = vec![0.0f64; count];
        for i in 0..count {
            let a = tangents32[wrapi(i as i64 - 2, count)];
            let b = tangents32[wrapi(i as i64 + 2, count)];
            curvature[i] = (signed_angle_to(a, b, Vec3::Y) / (SAMPLE_SPACING as f32 * 4.0)) as f64;
        }
        let mut curbed = vec![0u8; count];
        for i in 0..count {
            for k in -CURB_EXTEND..=CURB_EXTEND {
                if curvature[wrapi(i as i64 + k, count)].abs() > CURB_CURVATURE {
                    curbed[i] = 1;
                    break;
                }
            }
        }
        let sides = tangents32.iter().map(|t| gd_normalized(t.cross(Vec3::Y)).as_dvec3()).collect();
        let (zone, zone_side) = runoff_zones(&curvature);
        let mut station = vec![0.0f64; count + 1];
        for i in 0..count {
            station[i + 1] = station[i] + points[i].distance(points[(i + 1) % count]) as f64;
        }
        let kerb = fill_kerb_gaps(&curbed);
        let paddock = find_paddock(&curvature, &zone, &kerb, &station, length);
        let (gravel_in, gravel_out, runoff_out) = zone_edges(&kerb, &zone, &zone_side, &station);
        Track {
            control_points: control_points.to_vec(),
            points: points.iter().map(|p| p.as_dvec3()).collect(),
            tangents: tangents32.iter().map(|t| t.as_dvec3()).collect(),
            sides,
            curvature,
            curbed,
            kerb,
            zone,
            zone_side,
            length,
            bounds,
            paved: Vec::new(),
            heights: vec![0.0; count],
            grade: vec![0.0; count],
            vcurv: vec![0.0; count],
            bank: vec![0.0; count],
            elevation_seed: 0,
            pinched: false,
            terrain: None,
            station,
            paddock,
            gravel_in,
            gravel_out,
            runoff_out,
            crossings: Vec::new(),
            deck: Vec::new(),
            deck_grid: DeckGrid::default(),
        }
        .with_crossings()
        .with_fitted_venue()
    }

    /// A drawn track can bend back close to its own start straight. Shrinks or moves the
    /// venue until nothing else on the track runs through it: first the largest size on the
    /// inside of the lap, then the other side, then without the paddock behind the garages,
    /// then smaller sizes. Grandstands across the track are dropped (`stand_outer` = 0) if
    /// they would not fit. The built-in circuit fits at the first try and is unchanged.
    fn with_fitted_venue(mut self) -> Track {
        let Some(first) = self.paddock else {
            return self;
        };
        let lane_outer = first.lane_outer;
        let mut tries = Vec::new();
        for size in (0..=first.size).rev() {
            for side in [first.side, -first.side] {
                for outer in [first.pad_outer, lane_outer + PIT_ONLY_DEPTH] {
                    tries.push(Paddock { size, building_length: VENUE_BUILDING[size as usize], side, pad_outer: outer, ..first });
                }
            }
        }
        self.paddock = tries.into_iter().find(|p| self.venue_clear(p, true));
        if let Some(p) = self.paddock {
            if !self.venue_clear(&p, false) {
                self.paddock = Some(Paddock { stand_outer: 0.0, ..p });
            }
        }
        self
    }

    /// Whether the pit side (`pit = true`) or the grandstand side of a venue is clear of
    /// every other part of the track.
    fn venue_clear(&self, p: &Paddock, pit: bool) -> bool {
        let (a0, a1) = p.paddock_span();
        // (from, to, side, inner, outer) rectangles in the track frame.
        let rects = if pit {
            vec![(p.entry, p.exit, p.side, HALF_WIDTH, p.lane_outer + 2.0), (a0, a1, p.side, p.lane_outer, p.pad_outer)]
        } else {
            vec![(p.lane_from.min(-50.0), p.lane_to.max(50.0), -p.side, HALF_WIDTH, p.stand_outer)]
        };
        let (s_lo, s_hi) = rects.iter().fold((f64::MAX, f64::MIN), |(lo, hi), r| (lo.min(r.0), hi.max(r.1)));
        // Our own straight is allowed to be near, of course.
        let own = |k: usize| {
            let s = self.s_rel_at(k as f64);
            s > s_lo - 80.0 && s < s_hi + 80.0
        };
        let others: Vec<DVec3> = (0..self.n()).filter(|&k| !own(k)).map(|k| self.points[k]).collect();
        for (s0, s1, sd, lat0, lat1) in rects {
            let mut s = s0;
            while s <= s1 {
                let (c, side) = self.frame_at(s);
                let mut lat = lat0;
                while lat <= lat1 {
                    let q = c + side * (lat * sd);
                    if others.iter().any(|o| Self::flat_dist2(*o, q) < VENUE_CLEAR * VENUE_CLEAR) {
                        return false;
                    }
                    lat += 4.0;
                }
                s += 4.0;
            }
        }
        true
    }

    fn with_crossings(mut self) -> Track {
        self.crossings = find_crossings(&self, 0);
        self
    }

    /// Track points carried by a structure (the over road at each crossing).
    pub fn on_deck(&self) -> Vec<bool> {
        self.deck_mask(false)
    }

    fn deck_mask(&self, flyovers_only: bool) -> Vec<bool> {
        let n = self.n();
        let mut skip = vec![false; n];
        for c in &self.crossings {
            if flyovers_only && c.kind != Structure::Flyover {
                continue;
            }
            for k in -(c.span as i64)..=c.span as i64 {
                skip[wrapi(c.over as i64 + k, n)] = true;
            }
        }
        skip
    }

    /// Both the spans and roads underneath a stack, including the requested
    /// approach length in samples. Empty for tracks without stacked crossings.
    pub(crate) fn flyover_mask(&self, approach: i64) -> Vec<bool> {
        let mut mask = Vec::new();
        for c in self.crossings.iter().filter(|c| c.kind == Structure::Flyover) {
            mask.resize(self.n(), false);
            let reach = c.span as i64 + approach;
            for centre in [c.over, c.under] {
                for k in -reach..=reach {
                    mask[wrapi(centre as i64 + k, self.n())] = true;
                }
            }
        }
        mask
    }

    fn build_deck(&mut self) {
        let n = self.n();
        let mut tris = Vec::new();
        // Build the union once, even where one deck crosses several roads.
        // Extend two points at both ends onto the approach embankment.
        let deck = self.on_deck();
        let row = |i: usize| {
            let (p, side) = (self.points[i], self.sides[i]);
            [-DECK_HALF, -HALF_WIDTH, 0.0, HALF_WIDTH, DECK_HALF]
                .map(|lat| DVec3::new(p.x + side.x * lat, self.heights[i] + lat * self.bank[i], p.z + side.z * lat))
        };
        for k in 0..n {
            if !(-1..=2).any(|d| deck[wrapi(k as i64 + d, n)]) {
                continue;
            }
            let (r0, r1) = (row(k), row((k + 1) % n));
            for j in 0..r0.len() - 1 {
                // Wound like the terrain (normal up), so `collision_faces` flips both alike.
                tris.push([r0[j], r1[j + 1], r1[j]]);
                tris.push([r0[j], r0[j + 1], r1[j + 1]]);
            }
        }
        self.deck_grid = DeckGrid::new(&tris);
        self.deck = tris;
    }

    pub fn with_elevation(control_points: &[(f64, f64)], origin_offset: (f64, f64, f64), params: &ElevationParams) -> Track {
        let mut t = Track::new(control_points, origin_offset);
        t.apply_elevation(params);
        t
    }

    pub fn default_elevated() -> Track {
        Track::with_elevation(&DEFAULT_CONTROL_POINTS, DEFAULT_ORIGIN_OFFSET, &ElevationParams::default())
    }

    pub fn apply_elevation(&mut self, params: &ElevationParams) {
        let mut build = self.elevation_build(params);
        // On a native build the independent ground rows can run concurrently.
        // Leave cores for the running scene, and keep paced builds single-row.
        #[cfg(not(target_family = "wasm"))]
        let workers = std::thread::available_parallelism().map_or(1, |n| n.get().div_ceil(2).min(6));
        #[cfg(target_family = "wasm")]
        let workers = 1;
        while !build.step_with_workers(self, workers) {}
    }

    /// `apply_elevation` in steps (`ElevationBuild::step`), for the web build, which has no
    /// threads and runs a few a frame. The track comes out the same.
    pub fn elevation_build(&self, params: &ElevationParams) -> ElevationBuild {
        let b = self.bounds;
        let search = ProfileSearch::new(&self.points, &self.tangents, &self.sides, &self.curvature, (b.x, b.y, b.w, b.h), params, &self.crossings);
        ElevationBuild { params: params.clone(), stage: ElevationStage::Search(search) }
    }

    /// Takes the profile the search found and starts the terrain around it.
    fn start_terrain(&mut self, search: ProfileSearch, params: &ElevationParams) -> TerrainBuild {
        let b = self.bounds;
        let bounds = (b.x, b.y, b.w, b.h);
        let mut crossings = self.crossings.clone();
        let prof = search.finish(&mut crossings);
        self.crossings = crossings;
        let skip = if self.crossings.is_empty() { Vec::new() } else { self.on_deck() };
        // There is no run-off strip next to a parapet, or space for a gravel
        // trap between the piers below it. Taper the zones on the approaches
        // so their paint and the physical surface agree on every level.
        let flyovers = self.flyover_mask(12);
        for (i, &confined) in flyovers.iter().enumerate() {
            if confined {
                self.zone[i] = Zone::None;
                self.zone_side[i] = 0;
            }
        }
        if !flyovers.is_empty() {
            (self.gravel_in, self.gravel_out, self.runoff_out) = zone_edges(&self.kerb, &self.zone, &self.zone_side, &self.station);
        }
        let pads: Vec<(f64, usize, usize, f64)> = self.paddock.map(|p| p.pads().iter().map(|pad| self.pad_span(pad)).collect()).unwrap_or_default();
        let rects: Vec<RectPad> = self.paddock_rect().into_iter().collect();
        TerrainBuild::new(&self.points, &self.sides, prof, bounds, HALF_WIDTH + CURB_WIDTH + 1.5, &pads, &rects, params, &skip, flyovers)
    }

    /// Applies the profile and terrain, once the gravel traps are sunk into it.
    fn finish_elevation(&mut self, prof: Profile, terrain: Terrain) {
        self.heights = prof.heights;
        self.grade = prof.grade;
        self.vcurv = prof.vcurv;
        self.bank = prof.bank;
        self.elevation_seed = prof.seed;
        self.pinched = prof.pinched;
        self.terrain = Some(Arc::new(terrain));
        if !self.crossings.is_empty() {
            self.build_deck();
        }
    }

    /// Use the same nearest road as the terrain. Searching only stretches with gravel
    /// can let a trap beside the upper road cut a trench across the road below.
    fn gravel_row(&self, t: &mut Terrain, nearest: &[usize], j: usize) {
        // Allow for the nearest sample being along the road from the foot of the perpendicular.
        let reach = HALF_WIDTH + CURB_WIDTH + GRAVEL_GAP + GRAVEL_DEPTH + GRAVEL_WANDER_OUT + SAMPLE_SPACING;
        let z = t.z0 + j as f64 * t.cell;
        for i in 0..t.nx {
            let k = nearest[j * t.nx + i];
            let x = t.x0 + i as f64 * t.cell;
            let p = DVec3::new(x, self.points[k].y, z);
            if Self::flat_dist2(p, self.points[k]) > reach * reach {
                continue;
            }
            let (lat, fi) = self.locate(p, k);
            let d = self.gravel_depth(lat, fi);
            if d > 0.0 && lat.abs() > HALF_WIDTH + CURB_WIDTH {
                let w = ease(0.0, GRAVEL_LIP, d);
                let wave = 0.025 * ((x * 0.37 + z * 0.21).sin() * (x * 0.13 - z * 0.29).cos()) * ease(0.0, 2.0, d);
                t.h[j * t.nx + i] -= (GRAVEL_SINK * w + wave) as f32;
            }
        }
    }

    fn pad_span(&self, pad: &Pad) -> (f64, usize, usize, f64) {
        let n = self.points.len();
        let from = self.index_at(pad.from);
        let to = self.index_at(pad.to);
        (pad.side, from, (to + n - from) % n + 1, pad.outer)
    }

    pub fn index_at(&self, s: f64) -> usize {
        let n = self.points.len();
        let s = s.rem_euclid(self.length);
        let i = self.station.partition_point(|&v| v <= s);
        i.saturating_sub(1).min(n - 1)
    }

    pub fn ground_ray(&self, origin: DVec3, dir: DVec3, max_dist: f64) -> Option<(DVec3, DVec3)> {
        let deck = self.deck_ray(origin, dir, max_dist);
        if let Some(t) = &self.terrain {
            if let Some(hit) = t.ray(origin, dir, max_dist) {
                return match deck {
                    Some(d) if d.0.distance_squared(origin) < hit.0.distance_squared(origin) => Some(d),
                    _ => Some(hit),
                };
            }
        }
        if deck.is_some() {
            return deck;
        }
        if dir.y < -1e-6 && origin.y >= 0.0 {
            let d = origin.y / -dir.y;
            if d <= max_dist {
                let mut c = origin + dir * d;
                c.y = 0.0;
                return Some((c, DVec3::Y));
            }
        }
        None
    }

    pub fn deck_ray(&self, origin: DVec3, dir: DVec3, max_dist: f64) -> Option<(DVec3, DVec3)> {
        let mut best: Option<(f64, u32, DVec3)> = None;
        self.deck_grid.visit(origin, origin + dir * max_dist, |c| {
            let cell = self.deck_grid.start[c] as usize..self.deck_grid.start[c + 1] as usize;
            for &k in &self.deck_grid.tris[cell] {
                if let Some((t, nrm)) = crate::elevation::ray_triangle(origin, dir, &self.deck[k as usize]) {
                    // The first triangle wins a tie on the edge between two.
                    if t <= max_dist && best.map_or(true, |b| (t, k) < (b.0, b.1)) {
                        best = Some((t, k, nrm));
                    }
                }
            }
        });
        best.map(|(t, _, nrm)| (origin + dir * t, nrm))
    }

    fn visual_terrain_heights(&self, stride: usize) -> Option<Vec<f32>> {
        let t = self.terrain.as_ref()?;
        let reach = stride.max(1) as f64 * t.cell * std::f64::consts::SQRT_2;
        let cover = HALF_WIDTH - reach - 0.25;
        let mut h = t.h.clone();
        if cover <= 0.0 {
            return Some(h);
        }
        // At a skew crossing a single triangle of the high bank can stick through
        // the lower road's lining. Keep the drawn verge at the lower road grade
        // through the wall plus one cell diagonal. Leave the heightfield used by
        // the wheels and the structure's own cliff trace untouched.
        let wall = HALF_WIDTH + CURB_WIDTH + 2.0;
        let margin = wall + t.cell * std::f64::consts::SQRT_2;
        let radius = (margin / t.cell).ceil() as i64 + 1;
        for c in &self.crossings {
            let span = c.span as i64 + 2;
            for offset in -span..=span {
                let k = wrapi(c.under as i64 + offset, self.n());
                let p = self.points[k];
                let ci = ((p.x - t.x0) / t.cell).round() as i64;
                let cj = ((p.z - t.z0) / t.cell).round() as i64;
                for j in (cj - radius).max(0)..=(cj + radius).min(t.nz as i64 - 1) {
                    for i in (ci - radius).max(0)..=(ci + radius).min(t.nx as i64 - 1) {
                        let d = DVec3::new(t.x0 + i as f64 * t.cell - p.x, 0.0, t.z0 + j as f64 * t.cell - p.z);
                        let lat = d.dot(self.sides[k]);
                        if lat.abs() > margin || lat.abs() < HALF_WIDTH + CURB_WIDTH || d.dot(self.tangents[k]).abs() > SAMPLE_SPACING {
                            continue;
                        }
                        let v = &mut h[j as usize * t.nx + i as usize];
                        *v = v.min((self.heights[k] + lat * self.bank[k] + 0.2) as f32);
                    }
                }
            }
        }
        let mut sunk = vec![false; h.len()];
        self.mark_near(t, cover, 1, 0.0, |i, j| sunk[j * t.nx + i] = true);
        for (v, s) in h.iter_mut().zip(sunk) {
            if s {
                *v -= UNDER_ROAD_SINK as f32;
            }
        }
        Some(h)
    }

    fn mark_near(&self, t: &Terrain, radius: f64, step: usize, offset: f64, mut mark: impl FnMut(usize, usize)) {
        let n = self.points.len();
        let size = step as f64 * t.cell;
        let (ci, cj) = ((t.nx - 1) / step, (t.nz - 1) / step);
        for k in 0..n {
            let a = self.points[k];
            let b = self.points[(k + 1) % n];
            let ab = glam::DVec2::new(b.x - a.x, b.z - a.z);
            let len2 = ab.length_squared().max(1e-12);
            let lo = |v: f64, o: f64| ((v - radius - o) / size - offset).ceil().max(0.0) as usize;
            let hi = |v: f64, o: f64, m: usize| (((v + radius - o) / size - offset).floor().max(0.0) as usize).min(m);
            for j in lo(a.z.min(b.z), t.z0)..=hi(a.z.max(b.z), t.z0, cj) {
                for i in lo(a.x.min(b.x), t.x0)..=hi(a.x.max(b.x), t.x0, ci) {
                    let p = glam::DVec2::new(t.x0 + (i as f64 + offset) * size - a.x, t.z0 + (j as f64 + offset) * size - a.z);
                    let u = (p.dot(ab) / len2).clamp(0.0, 1.0);
                    if (p - ab * u).length_squared() < radius * radius {
                        mark(i, j);
                    }
                }
            }
        }
    }

    fn mark_pit(&self, t: &Terrain, step: usize, mut mark: impl FnMut(usize, usize)) {
        let Some(p) = self.paddock else {
            return;
        };
        let size = step as f64 * t.cell;
        let mut s = p.entry - 2.0;
        while s <= p.exit + 2.0 {
            let band = p.band(s.clamp(p.entry, p.exit)).unwrap();
            let (c, side) = self.frame_at(s);
            let mut lat = HALF_WIDTH;
            while lat <= band.paved_outer + 2.0 {
                let q = c + side * (lat * p.side);
                let (fx, fz) = ((q.x - t.x0) / size, (q.z - t.z0) / size);
                if fx >= 0.0 && fz >= 0.0 {
                    mark(fx as usize, fz as usize);
                }
                lat += 0.5;
            }
            s += 0.5;
        }
    }

    pub fn terrain_view(&self, stride: usize) -> Option<TerrainView> {
        let t = self.terrain.as_ref()?;
        let st = stride.max(1);
        let mut hv = self.visual_terrain_heights(st)?;
        let (cc, cr) = ((t.nx - 1) / st, (t.nz - 1) / st);
        let mut fine = vec![false; cc * cr];
        self.mark_near(t, FINE_CORRIDOR, st, 0.5, |i, j| {
            if i < cc && j < cr {
                fine[j * cc + i] = true;
            }
        });
        self.mark_pit(t, st, |i, j| {
            if i < cc && j < cr {
                fine[j * cc + i] = true;
            }
        });
        let size = st as f64 * t.cell;
        for k in 0..self.points.len() {
            let w = self.gravel_out[k].abs() - self.gravel_in[k].abs();
            if w < 1e-6 {
                continue;
            }
            let p = self.points[k];
            let r = self.gravel_out[k].abs() + 2.0;
            let (i0, i1) = (((p.x - r - t.x0) / size).floor().max(0.0) as usize, (((p.x + r - t.x0) / size).floor().max(0.0) as usize).min(cc.saturating_sub(1)));
            let (j0, j1) = (((p.z - r - t.z0) / size).floor().max(0.0) as usize, (((p.z + r - t.z0) / size).floor().max(0.0) as usize).min(cr.saturating_sub(1)));
            for j in j0..=j1 {
                for i in i0..=i1 {
                    let cx = t.x0 + (i as f64 + 0.5) * size - p.x;
                    let cz = t.z0 + (j as f64 + 0.5) * size - p.z;
                    let lat = cx * self.sides[k].x + cz * self.sides[k].z;
                    if cx * cx + cz * cz < r * r && lat * self.gravel_out[k].signum() > 0.0 {
                        fine[j * cc + i] = true;
                    }
                }
            }
        }
        let is_fine = |c: i64, r: i64| c >= 0 && r >= 0 && (c as usize) < cc && (r as usize) < cr && fine[r as usize * cc + c as usize];
        for r in 0..cr {
            for c in 0..cc {
                if !fine[r * cc + c] {
                    continue;
                }
                let (i0, j0) = (c * st, r * st);
                for (dc, dr, horizontal, fixed) in [(0i64, -1i64, true, 0usize), (0, 1, true, st), (-1, 0, false, 0), (1, 0, false, st)] {
                    if is_fine(c as i64 + dc, r as i64 + dr) {
                        continue;
                    }
                    let at = |k: usize| if horizontal { (j0 + fixed) * t.nx + i0 + k } else { (j0 + k) * t.nx + i0 + fixed };
                    let (h0, h1) = (hv[at(0)], hv[at(st)]);
                    for k in 1..st {
                        hv[at(k)] = h0 + (h1 - h0) * k as f32 / st as f32;
                    }
                }
            }
        }
        let mut index = vec![u32::MAX; t.nx * t.nz];
        let mut verts = Vec::new();
        let mut normals = Vec::new();
        let h = |i: usize, j: usize| t.h[j.min(t.nz - 1) * t.nx + i.min(t.nx - 1)] as f64;
        let mut vertex = |i: usize, j: usize, verts: &mut Vec<DVec3>, normals: &mut Vec<DVec3>| -> u32 {
            let g = j * t.nx + i;
            if index[g] == u32::MAX {
                index[g] = verts.len() as u32;
                verts.push(DVec3::new(t.x0 + i as f64 * t.cell, hv[g] as f64, t.z0 + j as f64 * t.cell));
                let dx = (h(i + 1, j) - h(i.saturating_sub(1), j)) / (2.0 * t.cell);
                let dz = (h(i, j + 1) - h(i, j.saturating_sub(1))) / (2.0 * t.cell);
                normals.push(DVec3::new(-dx, 1.0, -dz).normalize());
            }
            index[g]
        };
        let mut tris = Vec::new();
        for r in 0..cr {
            for c in 0..cc {
                let (i0, j0) = (c * st, r * st);
                let step = if fine[r * cc + c] { 1 } else { st };
                for j in (j0..j0 + st).step_by(step) {
                    for i in (i0..i0 + st).step_by(step) {
                        let a = vertex(i, j, &mut verts, &mut normals);
                        let b = vertex(i + step, j, &mut verts, &mut normals);
                        let d = vertex(i, j + step, &mut verts, &mut normals);
                        let e = vertex(i + step, j + step, &mut verts, &mut normals);
                        tris.extend_from_slice(&[a, b, e, a, e, d]);
                    }
                }
            }
        }
        Some(TerrainView { x0: t.x0, z0: t.z0, cell: t.cell, nx: t.nx, stride: st, cols: cc, rows: cr, fine, heights: hv, verts, normals, tris })
    }

    /// Cast from just above the intended road level, high enough for banking
    /// but below the deck when the point is on the road underneath.
    pub fn layered_height(&self, p: DVec3) -> f64 {
        if self.deck.is_empty() {
            return self.surface_height(p.x, p.z);
        }
        self.ground_ray(p + DVec3::Y * 2.5, DVec3::NEG_Y, 40.0)
            .map(|hit| hit.0.y)
            .unwrap_or_else(|| self.surface_height(p.x, p.z))
    }

    pub fn surface_height(&self, x: f64, z: f64) -> f64 {
        self.terrain.as_ref().and_then(|t| t.height_at(x, z)).unwrap_or(0.0)
    }

    pub fn n(&self) -> usize {
        self.points.len()
    }

    fn flat_dist2(a: DVec3, b: DVec3) -> f64 {
        (a.x - b.x) * (a.x - b.x) + (a.z - b.z) * (a.z - b.z)
    }

    pub fn nearest(&self, p: DVec3, hint: i64) -> i64 {
        if self.crossings.is_empty() {
            return self.nearest_by(hint, 4, |q| Self::flat_dist2(q, p));
        }
        // A point far above or below a stretch of road does not count as near it, so a car
        // on a bridge never snaps to the road underneath.
        self.nearest_by(hint, 2, |q| {
            let dy = ((p.y - q.y).abs() - 3.0).max(0.0);
            Self::flat_dist2(q, p) + 16.0 * dy * dy
        })
    }

    /// The point with the smallest `d`, looking from `hint` outwards. Without a hint, or with
    /// one over 30 m away, it first tries every `stride`-th point.
    fn nearest_by(&self, hint: i64, stride: usize, d: impl Fn(DVec3) -> f64) -> i64 {
        let n = self.points.len();
        let mut best = if hint >= 0 && (hint as usize) < n { hint as usize } else { 0 };
        let mut best_d = d(self.points[best]);
        if hint < 0 || best_d > 900.0 {
            for i in (0..n).step_by(stride) {
                let di = d(self.points[i]);
                if di < best_d {
                    best_d = di;
                    best = i;
                }
            }
        }
        loop {
            let mut moved = false;
            for step in [-1i64, 1] {
                let j = wrapi(best as i64 + step, n);
                let dj = d(self.points[j]);
                if dj < best_d {
                    best_d = dj;
                    best = j;
                    moved = true;
                }
            }
            if !moved {
                return best as i64;
            }
        }
    }

    pub fn locate(&self, p: DVec3, index: usize) -> (f64, f64) {
        let (lat, fi, _) = self.cross_section(p, index);
        (lat, fi)
    }

    fn cross_section(&self, p: DVec3, index: usize) -> (f64, f64, glam::DVec2) {
        let n = self.points.len();
        let q = glam::DVec2::new(p.x, p.z);
        let at = |i: usize| glam::DVec2::new(self.points[i].x, self.points[i].z);
        let tan = |i: usize| glam::DVec2::new(self.tangents[i].x, self.tangents[i].z);
        let f = |a: usize, t: f64| {
            let b = (a + 1) % n;
            let pt = at(a).lerp(at(b), t);
            let tt = tan(a).lerp(tan(b), t);
            (q - pt).dot(tt)
        };
        let along = (q - at(index)).dot(tan(index));
        let mut a = if along >= 0.0 { index } else { (index + n - 1) % n };
        for _ in 0..3 {
            if f(a, 0.0) < 0.0 {
                a = (a + n - 1) % n;
            } else if f(a, 1.0) > 0.0 {
                a = (a + 1) % n;
            } else {
                break;
            }
        }
        let (mut lo, mut hi) = (0.0, 1.0);
        if f(a, 0.0) < 0.0 {
            hi = 0.0;
        } else if f(a, 1.0) > 0.0 {
            lo = 1.0;
        } else {
            for _ in 0..24 {
                let mid = 0.5 * (lo + hi);
                if f(a, mid) > 0.0 {
                    lo = mid;
                } else {
                    hi = mid;
                }
            }
        }
        let t = 0.5 * (lo + hi);
        let b = (a + 1) % n;
        let pt = at(a).lerp(at(b), t);
        let sd = glam::DVec2::new(self.sides[a].x, self.sides[a].z).lerp(glam::DVec2::new(self.sides[b].x, self.sides[b].z), t).normalize();
        let lat = (q - pt).dot(sd);
        let fi = a as f64 + t;
        let fi = if (fi - index as f64).abs() > n as f64 * 0.5 { fi - n as f64 * (fi - index as f64).signum() } else { fi };
        (lat, fi, sd)
    }

    fn lerp_at(&self, v: &[f64], fi: f64) -> f64 {
        let n = v.len();
        let f = fi.floor();
        let t = fi - f;
        let a = wrapi(f as i64, n);
        let b = (a + 1) % n;
        v[a] + (v[b] - v[a]) * t
    }

    pub fn station_at(&self, fi: f64) -> f64 {
        let n = self.points.len();
        let f = fi.floor();
        let t = fi - f;
        let a = wrapi(f as i64, n);
        self.station[a] + (self.station[a + 1] - self.station[a]) * t
    }

    pub fn s_rel_at(&self, fi: f64) -> f64 {
        let s = self.station_at(fi);
        if s > self.length * 0.5 {
            s - self.length
        } else {
            s
        }
    }

    pub fn curbed_at(&self, fi: f64) -> bool {
        self.kerb[wrapi(fi.round() as i64, self.points.len())] == 1
    }

    pub fn gravel_depth(&self, lat: f64, fi: f64) -> f64 {
        let gi = self.lerp_at(&self.gravel_in, fi);
        let go = self.lerp_at(&self.gravel_out, fi);
        let lz = lat * go.signum();
        (lz - gi.abs()).min(go.abs() - lz)
    }

    pub fn runoff_depth(&self, lat: f64, fi: f64) -> f64 {
        let ro = self.lerp_at(&self.runoff_out, fi);
        let lz = lat * ro.signum();
        (lz - HALF_WIDTH).min(ro.abs() - lz)
    }

    pub fn pit_paved(&self, lat: f64, fi: f64) -> bool {
        match &self.paddock {
            Some(p) => lat * p.side > 0.0 && p.is_paved(self.s_rel_at(fi), lat * p.side),
            None => false,
        }
    }

    pub fn paddock_rect(&self) -> Option<RectPad> {
        let p = self.paddock?;
        let (a0, a1) = p.paddock_span();
        let i = self.index_at(p.centre());
        let (origin, side) = self.frame_at(p.centre());
        let t = self.tangents[i];
        Some(RectPad {
            origin: glam::DVec2::new(origin.x, origin.z),
            along: glam::DVec2::new(t.x, t.z).normalize(),
            across: glam::DVec2::new(side.x, side.z).normalize() * p.side,
            a0: a0 - p.centre(),
            a1: a1 - p.centre(),
            c1: p.pad_outer,
            height_index: i,
            own_from: self.index_at(a0),
            own_len: (self.index_at(a1) + self.n() - self.index_at(a0)) % self.n() + 1,
        })
    }

    pub fn in_paddock(&self, p: DVec3) -> bool {
        let Some(pd) = self.paddock else {
            return false;
        };
        let Some(r) = self.paddock_rect() else {
            return false;
        };
        let q = glam::DVec2::new(p.x, p.z) - r.origin;
        let (a, c) = (q.dot(r.along), q.dot(r.across));
        pd.on_apron(a, c)
    }

    pub fn surface_kind(&self, p: DVec3, index: usize) -> Surface {
        if self.in_paddock(p) || self.on_paved(p) {
            return Surface::Road;
        }
        let (lat, fi) = self.locate(p, index);
        self.surface_at_fi(lat, fi)
    }

    /// The circuit's own landscape covers `paved` where the two overlap.
    fn on_paved(&self, p: DVec3) -> bool {
        self.paved.iter().any(|r| r.has_point(p.x, p.z)) && !self.bounds.has_point(p.x, p.z)
    }

    pub fn surface_at(&self, lat: f64, index: usize) -> Surface {
        self.surface_at_fi(lat, index as f64)
    }

    pub fn surface_at_fi(&self, lat: f64, fi: f64) -> Surface {
        let off = lat.abs();
        if off <= HALF_WIDTH {
            return Surface::Road;
        }
        if off <= HALF_WIDTH + CURB_WIDTH && self.curbed_at(fi) {
            return Surface::Curb;
        }
        if self.pit_paved(lat, fi) {
            return Surface::Road;
        }
        if self.gravel_depth(lat, fi) > 0.0 {
            return Surface::Gravel;
        }
        if self.runoff_depth(lat, fi) > 0.0 {
            return Surface::Road;
        }
        Surface::Grass
    }

    /// Keep the centre sample for track limits, feedback and AI. For tyre forces,
    /// share the normal load uniformly across the tread projected onto this section.
    /// A wheel crossing a kerb thus gains or loses grip one shoulder at a time.
    pub(crate) fn tire_surface(&self, p: DVec3, index: usize, axle: DVec3, width: f64, wet: bool) -> (Surface, f64) {
        let (road, curb) = if wet { (WET_ROAD_GRIP, WET_CURB_GRIP) } else { (ROAD_GRIP, CURB_GRIP) };
        if self.in_paddock(p) || self.on_paved(p) {
            return (Surface::Road, road);
        }
        let (lat, fi, side) = self.cross_section(p, index);
        let kind = self.surface_at_fi(lat, fi);
        let grip = match kind {
            Surface::Road => road,
            Surface::Curb => curb,
            _ => grip_of(kind),
        };
        let centre = (kind, grip);
        let off = lat.abs();
        let half = 0.5 * width * side.dot(glam::DVec2::new(axle.x, axle.z)).abs();
        if off + half <= HALF_WIDTH || half < 1e-6 || kind == Surface::Gravel {
            return centre;
        }
        let kerb_end = HALF_WIDTH + if self.curbed_at(fi) { CURB_WIDTH } else { 0.0 };
        let paved_end = kerb_end.max(lat.signum() * self.lerp_at(&self.runoff_out, fi));
        if off - half >= paved_end {
            return centre;
        }
        // The pit lane can be a separate strip of pavement beyond a grass gap.
        if self.paddock.is_some_and(|pd| pd.side * lat > 0.0 && pd.band(self.s_rel_at(fi)).is_some()) {
            return centre;
        }
        // Fraction of the tread beyond each boundary. A narrow tarmac run-off
        // can put the kerb, asphalt and grass under one tyre at once.
        let beyond = |edge: f64| ((off + half - edge) / (2.0 * half)).clamp(0.0, 1.0);
        let kerb = beyond(HALF_WIDTH) - beyond(kerb_end);
        let grass = beyond(paved_end);
        (kind, road + kerb * (curb - road) + grass * (GRASS_GRIP - road))
    }

    fn nearest_field(&self, cell: f64) -> (usize, usize, Vec<(f64, usize)>) {
        let b = self.bounds;
        let nx = (b.w / cell).ceil() as usize + 1;
        let nz = (b.h / cell).ceil() as usize + 1;
        let mut best = vec![(f64::MAX, usize::MAX); nx * nz];
        let reach = (FIELD_REACH / cell).ceil() as i64;
        // This field paints the ground. Interpolating station numbers from
        // different decks projects unrelated kerbs and run-off onto the bank.
        let overhead = self.deck_mask(true);
        for (k, p) in self.points.iter().enumerate() {
            if overhead[k] {
                continue;
            }
            let ci = ((p.x - b.x) / cell).round() as i64;
            let cj = ((p.z - b.y) / cell).round() as i64;
            for j in (cj - reach).max(0)..=(cj + reach).min(nz as i64 - 1) {
                for i in (ci - reach).max(0)..=(ci + reach).min(nx as i64 - 1) {
                    let x = b.x + i as f64 * cell;
                    let z = b.y + j as f64 * cell;
                    let d2 = (x - p.x) * (x - p.x) + (z - p.z) * (z - p.z);
                    let slot = &mut best[j as usize * nx + i as usize];
                    if d2 < slot.0 {
                        *slot = (d2, k);
                    }
                }
            }
        }
        (nx, nz, best)
    }

    pub fn surface_field(&self, cell: f64) -> SurfaceField {
        let b = self.bounds;
        let (nx, nz, best) = self.nearest_field(cell);
        let mut data = vec![0f32; nx * nz * 4];
        for j in 0..nz {
            for i in 0..nx {
                let o = (j * nx + i) * 4;
                let (_, k) = best[j * nx + i];
                if k == usize::MAX {
                    data[o] = 1000.0;
                    data[o + 1] = 0.0;
                    continue;
                }
                let p = DVec3::new(b.x + i as f64 * cell, self.points[k].y, b.y + j as f64 * cell);
                let (lat, fi) = self.locate(p, k);
                let off = lat.abs();
                let road = off <= HALF_WIDTH || (off <= HALF_WIDTH + CURB_WIDTH && self.curbed_at(fi));
                data[o] = lat as f32;
                data[o + 1] = fi as f32;
                data[o + 2] = if !road && self.gravel_depth(lat, fi) > 0.0 { 1.0 } else { 0.0 };
                data[o + 3] = if !road && self.runoff_depth(lat, fi) > 0.0 { 1.0 } else { 0.0 };
            }
        }
        SurfaceField { x0: b.x, z0: b.y, cell, nx, nz, data }
    }

    pub fn surface_coords(&self, cell: f64) -> SurfaceField {
        let mut build = self.surface_coords_build(cell);
        while !build.step(self) {}
        build.finish()
    }

    /// `surface_coords` a row at a time (`CoordsBuild::step`), for the web build, which has
    /// no threads. The field is the same.
    pub fn surface_coords_build(&self, cell: f64) -> CoordsBuild {
        let b = self.bounds;
        let (nx, nz, best) = self.nearest_field(cell);
        CoordsBuild { field: SurfaceField { x0: b.x, z0: b.y, cell, nx, nz, data: vec![0f32; nx * nz * 2] }, best, row: 0 }
    }

    pub fn frame_at(&self, s: f64) -> (DVec3, DVec3) {
        let n = self.points.len();
        let t = s.rem_euclid(self.length);
        let i = self.station.partition_point(|&v| v <= t).saturating_sub(1).min(n - 1);
        let f = ((t - self.station[i]) / (self.station[i + 1] - self.station[i]).max(1e-6)).clamp(0.0, 1.0);
        let j = (i + 1) % n;
        let p = self.points[i].lerp(self.points[j], f);
        let side = self.sides[i].lerp(self.sides[j], f).normalize();
        (p, side)
    }

    pub fn pit_profile(&self, step: f64) -> Option<(f64, Vec<PitBand>)> {
        let p = self.paddock?;
        let count = ((p.exit - p.entry) / step).ceil() as usize + 1;
        let bands = (0..count).map(|k| p.band((p.entry + k as f64 * step).min(p.exit)).unwrap()).collect();
        Some((p.entry, bands))
    }
}

pub struct TerrainView {
    pub x0: f64,
    pub z0: f64,
    pub cell: f64,
    pub nx: usize,
    pub stride: usize,
    pub cols: usize,
    pub rows: usize,
    pub fine: Vec<bool>,
    pub heights: Vec<f32>,
    pub verts: Vec<DVec3>,
    pub normals: Vec<DVec3>,
    pub tris: Vec<u32>,
}

impl TerrainView {
    pub fn height_at(&self, x: f64, z: f64) -> Option<f64> {
        let size = self.stride as f64 * self.cell;
        let (fx, fz) = ((x - self.x0) / size, (z - self.z0) / size);
        if fx < 0.0 || fz < 0.0 {
            return None;
        }
        let (c, r) = (fx as usize, fz as usize);
        if c >= self.cols || r >= self.rows {
            return None;
        }
        let step = if self.fine[r * self.cols + c] { 1 } else { self.stride };
        let span = step as f64 * self.cell;
        let gi = c * self.stride + (((x - self.x0) - (c * self.stride) as f64 * self.cell) / span).floor().min((self.stride / step - 1) as f64) as usize * step;
        let gj = r * self.stride + (((z - self.z0) - (r * self.stride) as f64 * self.cell) / span).floor().min((self.stride / step - 1) as f64) as usize * step;
        let u = ((x - self.x0) - gi as f64 * self.cell) / span;
        let v = ((z - self.z0) - gj as f64 * self.cell) / span;
        let g = |i: usize, j: usize| self.heights[j * self.nx + i] as f64;
        let (ha, hb, hd, he) = (g(gi, gj), g(gi + step, gj), g(gi, gj + step), g(gi + step, gj + step));
        Some(if u >= v { ha + u * (hb - ha) + v * (he - hb) } else { ha + v * (hd - ha) + u * (he - hd) })
    }

    pub fn is_sunk(&self, terrain: &Terrain, i: usize, j: usize) -> bool {
        self.heights[j * self.nx + i] < terrain.h[j * self.nx + i] - (UNDER_ROAD_SINK * 0.5) as f32
    }
}

/// `Track::apply_elevation` in steps (`Track::elevation_build`): the search for a height
/// profile (`ProfileSearch`), the terrain around it (`TerrainBuild`), then the gravel traps
/// sunk into the terrain, one row per step. The web build has no threads, so
/// it runs a few milliseconds of steps a frame (`NativeTrack.elevate_step`).
pub struct ElevationBuild {
    params: ElevationParams,
    stage: ElevationStage,
}

enum ElevationStage {
    Search(ProfileSearch),
    Terrain(TerrainBuild),
    Gravel { prof: Profile, terrain: Terrain, nearest: Vec<usize>, at: usize },
    Done,
}

impl ElevationBuild {
    /// 0..1 through the work, roughly by time.
    pub fn progress(&self) -> f64 {
        match &self.stage {
            ElevationStage::Search(s) => 0.45 * s.progress(),
            ElevationStage::Terrain(t) => 0.45 + 0.45 * t.progress(),
            ElevationStage::Gravel { at, terrain, .. } => 0.9 + 0.1 * *at as f64 / terrain.nz as f64,
            ElevationStage::Done => 1.0,
        }
    }

    /// Does the next piece of work on `track`, the one this build came from; true once the
    /// track has its elevation. `track` must not be used for anything else meanwhile.
    pub fn step(&mut self, track: &mut Track) -> bool {
        self.step_with_workers(track, 1)
    }

    fn step_with_workers(&mut self, track: &mut Track, workers: usize) -> bool {
        match std::mem::replace(&mut self.stage, ElevationStage::Done) {
            ElevationStage::Search(mut search) => {
                self.stage = if search.step() { ElevationStage::Terrain(track.start_terrain(search, &self.params)) } else { ElevationStage::Search(search) };
            }
            ElevationStage::Terrain(mut build) => {
                self.stage = if build.step_with_workers(workers) {
                    let (terrain, prof, nearest) = build.finish();
                    for (i, p) in track.points.iter_mut().enumerate() {
                        p.y = prof.heights[i];
                    }
                    ElevationStage::Gravel { prof, terrain, nearest, at: 0 }
                } else {
                    ElevationStage::Terrain(build)
                };
            }
            ElevationStage::Gravel { prof, mut terrain, nearest, at } => {
                if at < terrain.nz {
                    track.gravel_row(&mut terrain, &nearest, at);
                    self.stage = ElevationStage::Gravel { prof, terrain, nearest, at: at + 1 };
                } else {
                    track.finish_elevation(prof, terrain);
                    return true;
                }
            }
            ElevationStage::Done => return true,
        }
        false
    }
}

/// `Track::surface_coords` in steps of one row (`Track::surface_coords_build`).
pub struct CoordsBuild {
    field: SurfaceField,
    best: Vec<(f64, usize)>,
    row: usize,
}

impl CoordsBuild {
    /// Fills the next row from `track`, the one this build came from; true once all are.
    pub fn step(&mut self, track: &Track) -> bool {
        let f = &mut self.field;
        if self.row >= f.nz {
            return true;
        }
        let (j, nx) = (self.row, f.nx);
        for i in 0..nx {
            let o = (j * nx + i) * 2;
            let (_, k) = self.best[j * nx + i];
            if k == usize::MAX {
                f.data[o] = 1000.0;
                continue;
            }
            let p = DVec3::new(f.x0 + i as f64 * f.cell, track.points[k].y, f.z0 + j as f64 * f.cell);
            let (lat, fi) = track.locate(p, k);
            f.data[o] = lat as f32;
            f.data[o + 1] = fi as f32;
        }
        self.row += 1;
        self.row >= f.nz
    }

    pub fn finish(self) -> SurfaceField {
        self.field
    }
}
