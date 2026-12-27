use crate::car::{looking_at, Car};
use crate::driver::{AiDriver, Mode, RaceView};
use crate::line::RacingLine;
use crate::rng::Rng;
use crate::skill::AiSkill;
use crate::track::Track;
use crate::track_tune::TrackTune;
use crate::tuning::{lerp, CarTuning};
use glam::{DVec2, DVec3};
use std::sync::Arc;

pub const NAMES: [&str; 11] = ["Vega", "Kato", "Reyes", "Novak", "Lind", "Okafor", "Moreau", "Sato", "Brandt", "Ilic", "Costa"];
pub const COUNTDOWN: f64 = 3.5;
pub const GRID_FIRST: f64 = 8.0;
pub const GRID_STEP: f64 = 7.5;
pub const GRID_SIDE: f64 = 2.8;
pub const PACE_SPREAD: f64 = 0.06;
pub const COOLDOWN_TIME: f64 = 40.0;
/// Seconds a rescue waits for a gap in the traffic before it takes another place.
pub const RESCUE_PATIENCE: f64 = 4.0;
pub const DRAFT: f64 = 0.45;
pub const DRAFT_RANGE: f64 = 40.0;
pub const SPIN_SLIP_DEG: f64 = 25.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum State {
    Practice,
    Countdown,
    Racing,
    Done,
}

#[derive(Clone, Debug)]
pub struct RaceSettings {
    pub ai_level: f64,
    pub opponents: f64,
    pub laps: f64,
}

impl Default for RaceSettings {
    fn default() -> Self {
        RaceSettings { ai_level: 3.0, opponents: 7.0, laps: 3.0 }
    }
}

#[derive(Clone, Debug)]
pub struct Competitor {
    pub name: String,
    pub is_player: bool,
    pub idx: i64,
    pub s: f64,
    pub d: f64,
    pub v_s: f64,
    pub v_d: f64,
    pub pace: f64,
    pub crossings: i32,
    pub progress: f64,
    pub position: usize,
    pub finished: bool,
    pub finish_time: f64,
    pub lap_start: f64,
    pub last_lap: f64,
    pub best_lap: f64,
    pub off_track: bool,
    pub off_track_count: u32,
    pub resets: u32,
    pub heading_error: f64,
    pub rescue_pending: bool,
    pub rescue_wait: f64,
    pub last_off_end: f64,
    pub grid_slot: usize,
    pub lap_times: Vec<f64>,
    pub prev_s: Option<f64>,
    pub spins: u32,
    pub spinning: bool,
}

impl Competitor {
    pub fn new(name: &str) -> Competitor {
        Competitor {
            name: name.to_string(),
            is_player: false,
            idx: -1,
            s: 0.0,
            d: 0.0,
            v_s: 0.0,
            v_d: 0.0,
            pace: 0.0,
            crossings: 0,
            progress: 0.0,
            position: 1,
            finished: false,
            finish_time: 0.0,
            lap_start: -1.0,
            last_lap: -1.0,
            best_lap: -1.0,
            off_track: false,
            off_track_count: 0,
            resets: 0,
            heading_error: 0.0,
            rescue_pending: false,
            rescue_wait: 0.0,
            last_off_end: -100.0,
            grid_slot: 0,
            lap_times: Vec::new(),
            prev_s: None,
            spins: 0,
            spinning: false,
        }
    }
}

#[derive(Clone)]
pub struct Race {
    pub track: Arc<Track>,
    pub line: Arc<RacingLine>,
    pub tune: Option<TrackTune>,
    pub settings: RaceSettings,
    pub base_tuning: CarTuning,
    pub cars: Vec<Car>,
    pub competitors: Vec<Competitor>,
    pub drivers: Vec<Option<AiDriver>>,
    pub driver_order: Vec<usize>,
    pub player: Option<usize>,
    /// Everyone playing at this computer, player 1 first.
    pub humans: Vec<usize>,
    pub state: State,
    pub race_clock: f64,
    pub laps: i32,
    pub finish_order: Vec<usize>,
    pub racing: bool,
    pub seed_value: u64,
    pub finished_at: f64,
    pub bot_level: i32,
    pub draft_enabled: bool,
    pub contacts: u64,
    touching: Vec<bool>,
    order: Vec<usize>,
}

fn randi_range(rng: &mut Rng, from: i64, to: i64) -> i64 {
    let bound = (to - from + 1) as u32;
    let threshold = bound.wrapping_neg() % bound;
    loop {
        let r = rng.randi();
        if r >= threshold {
            return (r % bound) as i64 + from;
        }
    }
}

fn boxes_overlap(a: &Car, b: &Car) -> bool {
    let hw = a.tuning.body_width.max(b.tuning.body_width) * 0.5;
    let hl = a.tuning.body_length.max(b.tuning.body_length) * 0.5;
    let ca = DVec2::new(a.position.x, a.position.z);
    let cb = DVec2::new(b.position.x, b.position.z);
    if ca.distance_squared(cb) > (2.0 * (hw * hw + hl * hl).sqrt()).powi(2) {
        return false;
    }
    let fa = a.forward();
    let fb = b.forward();
    let za = DVec2::new(fa.x, fa.z).normalize_or_zero();
    let zb = DVec2::new(fb.x, fb.z).normalize_or_zero();
    let xa = DVec2::new(-za.y, za.x);
    let xb = DVec2::new(-zb.y, zb.x);
    let t = cb - ca;
    for axis in [xa, za, xb, zb] {
        let ra = hw * xa.dot(axis).abs() + hl * za.dot(axis).abs();
        let rb = hw * xb.dot(axis).abs() + hl * zb.dot(axis).abs();
        if t.dot(axis).abs() > ra + rb {
            return false;
        }
    }
    true
}

pub fn ghost_skill(tune: Option<&TrackTune>, apexes: usize) -> AiSkill {
    let default = TrackTune::default();
    let t = tune.unwrap_or(&default);
    let mut s = AiSkill::make(5.0, 0.0, None);
    s.mu = t.mu;
    s.brake = t.brake;
    s.omega = t.omega;
    s.kr = t.kr;
    s.slip_ok = t.slip_ok;
    s.front_alpha = t.front_alpha;
    s.edge_grip = t.edge_grip;
    s.corner_speed = (0..apexes).map(|a| t.corner_speed.get(a).copied().unwrap_or(1.0)).collect();
    s.corner_brake = (0..apexes).map(|a| t.corner_brake.get(a).copied().unwrap_or(1.0)).collect();
    s.noise = 0.0;
    s.mistakes = 0.0;
    s.racecraft = false;
    s.follows = false;
    s
}

/// The driver of a lap alone at an AI level: the tune's own at the top one.
pub fn hot_lap_skill(level: f64, tune: Option<&TrackTune>, apexes: usize) -> AiSkill {
    if level >= 5.0 {
        return ghost_skill(tune, apexes);
    }
    let mut s = AiSkill::make(level, 0.0, tune);
    s.racecraft = false;
    s
}

impl Race {
    pub fn new(track: Arc<Track>, line: Arc<RacingLine>, tune: Option<TrackTune>) -> Race {
        Race {
            track,
            line,
            tune,
            settings: RaceSettings::default(),
            base_tuning: CarTuning::default(),
            cars: Vec::new(),
            competitors: Vec::new(),
            drivers: Vec::new(),
            driver_order: Vec::new(),
            player: None,
            humans: Vec::new(),
            state: State::Practice,
            race_clock: 0.0,
            laps: 3,
            finish_order: Vec::new(),
            racing: false,
            seed_value: 1,
            finished_at: -1.0,
            bot_level: 0,
            draft_enabled: true,
            contacts: 0,
            touching: Vec::new(),
            order: Vec::new(),
        }
    }

    pub fn add(&mut self, competitor: Competitor, car: Car, driver: Option<AiDriver>) -> usize {
        let id = self.competitors.len();
        self.competitors.push(competitor);
        self.cars.push(car);
        let has = driver.is_some();
        self.drivers.push(driver.map(|mut d| {
            d.me = id;
            d
        }));
        if has {
            self.driver_order.push(id);
        }
        id
    }

    pub fn clear(&mut self) {
        self.cars.clear();
        self.competitors.clear();
        self.drivers.clear();
        self.driver_order.clear();
        self.player = None;
        self.humans.clear();
        self.finish_order.clear();
        self.touching.clear();
        self.contacts = 0;
    }

    pub fn add_ghost(&mut self, name: &str, line: Arc<RacingLine>, skill: AiSkill, seed: u64, start_s: f64, tuning: &CarTuning) -> usize {
        let base = &self.line;
        let idx = base.index_at(start_s);
        let t2 = base.tan2[idx];
        let mut car = Car::new(tuning.clone());
        let p2 = line.point(idx, line.line_d[idx]);
        let (pos, rot) = ground_pose(&self.track, idx, p2, t2);
        car.reset_to(pos, rot);
        let v0 = line.line_v[idx] * 0.85;
        car.linear_velocity = (rot * DVec3::NEG_Z) * v0;
        for w in car.wheels.iter_mut() {
            w.spin = v0 / w.radius;
        }
        // A flying start in 4th, or the top gear on a car with fewer (the Roadster has one).
        car.gear = (tuning.gear_ratios.len() as i32).clamp(1, 4);
        let mut c = Competitor::new(name);
        c.idx = idx as i64;
        c.s = start_s;
        c.progress = start_s - base.length;
        c.prev_s = Some(start_s);
        let id = self.competitors.len();
        let dr = AiDriver::setup(id, &c, skill, seed, line);
        self.add(c, car, Some(dr))
    }

    pub fn begin_ghost_run(&mut self) {
        self.state = State::Racing;
        self.racing = true;
        self.race_clock = 100.0;
        self.laps = 99;
        self.draft_enabled = false;
    }

    pub fn start_race(&mut self, player_car: Option<Car>) {
        self.start_race_with(player_car, Vec::new());
    }

    /// `others` are the cars of players 2 and up. They start behind player 1, and the
    /// AI grid is the one a race without them gets.
    pub fn start_race_with(&mut self, player_car: Option<Car>, others: Vec<Car>) {
        self.end_race();
        let base_tuning = player_car.as_ref().map(|c| c.tuning.clone()).unwrap_or_else(|| self.base_tuning.clone());
        self.laps = self.settings.laps as i32;
        let count = self.settings.opponents as usize;
        let mut rng = Rng::new(self.seed_value);
        let mut ai: Vec<(Competitor, Car, Option<AiDriver>)> = Vec::new();
        for i in 0..count {
            let c = Competitor::new(NAMES[i % NAMES.len()]);
            let car = Car::new(base_tuning.clone());
            let spread = if count <= 1 { PACE_SPREAD } else { (i as f64 / (count - 1) as f64 - 0.5) * 2.0 * PACE_SPREAD };
            let skill = AiSkill::make(self.settings.ai_level, spread, self.tune.as_ref());
            let dr = AiDriver::setup(0, &c, skill, rng.randi() as u64, self.line.clone());
            ai.push((c, car, Some(dr)));
        }
        let mut perm: Vec<usize> = (0..ai.len()).collect();
        for i in (1..ai.len()).rev() {
            let j = randi_range(&mut rng, 0, i as i64) as usize;
            perm.swap(i, j);
        }
        let mut slots: Vec<Option<(Competitor, Car, Option<AiDriver>)>> = ai.into_iter().map(Some).collect();
        let mut grid: Vec<(Competitor, Car, Option<AiDriver>)> = perm.iter().map(|&k| slots[k].take().unwrap()).collect();
        let mut grid_creation: Vec<usize> = perm.clone();
        if player_car.is_none() && self.bot_level > 0 {
            let mut b = Competitor::new("Bot");
            b.is_player = true;
            let car = Car::new(base_tuning.clone());
            let mut bot_skill = AiSkill::make(self.bot_level as f64, 0.0, self.tune.as_ref());
            bot_skill.racecraft = false;
            let dr = AiDriver::setup(0, &b, bot_skill, rng.randi() as u64, self.line.clone());
            let slot = grid.len().div_ceil(2);
            grid.insert(slot, (b, car, Some(dr)));
            grid_creation.insert(slot, count);
        }
        if let Some(pc) = player_car {
            let mut p = Competitor::new("You");
            p.is_player = true;
            let autopilot = if self.bot_level > 0 {
                let skill = AiSkill::make(self.bot_level as f64, 0.0, self.tune.as_ref());
                Some(AiDriver::setup(0, &p, skill, rng.randi() as u64, self.line.clone()))
            } else {
                None
            };
            let slot = grid.len().div_ceil(2);
            grid.insert(slot, (p, pc, autopilot));
            grid_creation.insert(slot, usize::MAX);
            self.player = Some(slot);
            self.humans.push(slot);
            for (k, car) in others.into_iter().enumerate() {
                let mut o = Competitor::new(&format!("Player {}", k + 2));
                o.is_player = true;
                grid.insert(slot + 1 + k, (o, car, None));
                grid_creation.insert(slot + 1 + k, usize::MAX);
                self.humans.push(slot + 1 + k);
            }
        }
        let mut by_creation: Vec<(usize, usize)> = Vec::new();
        for (k, (c, car, dr)) in grid.into_iter().enumerate() {
            let id = self.add(c, car, dr);
            if grid_creation[k] != usize::MAX && self.drivers[id].is_some() {
                by_creation.push((grid_creation[k], id));
            }
        }
        by_creation.sort();
        self.driver_order = by_creation.into_iter().map(|(_, id)| id).collect();
        if let Some(p) = self.player {
            if self.drivers[p].is_some() {
                self.driver_order.push(p);
            }
        }
        for k in 0..self.competitors.len() {
            self.place(k, k);
            self.competitors[k].grid_slot = k;
        }
        self.state = State::Countdown;
        self.race_clock = -COUNTDOWN;
        self.finished_at = -1.0;
    }

    pub fn place(&mut self, id: usize, slot: usize) {
        let line = self.line.clone();
        let dist = GRID_FIRST + slot as f64 * GRID_STEP;
        let s = crate::line::wrapf(line.length - dist, 0.0, line.length);
        let idx = line.index_at(s);
        let lateral = if slot % 2 == 0 { -GRID_SIDE } else { GRID_SIDE };
        let p2 = line.point(idx, lateral);
        let t2 = line.tan2[idx];
        let (pose, rot) = ground_pose(&self.track, idx, p2, t2);
        let car = &mut self.cars[id];
        car.reset_to(pose, rot);
        car.hold = true;
        let pos = car.position;
        let c = &mut self.competitors[id];
        c.idx = idx as i64;
        c.s = line.s_of(pos, idx);
        c.d = lateral;
        c.progress = c.s - line.length;
        c.prev_s = Some(c.s);
    }

    pub fn end_race(&mut self) {
        self.clear();
        self.state = State::Practice;
        self.racing = false;
    }

    pub fn step(&mut self, delta: f64) {
        self.update_logic(delta);
        self.step_cars(delta);
    }

    pub fn update_logic(&mut self, delta: f64) {
        self.track_events();
        self.director_process(delta);
        for k in 0..self.driver_order.len() {
            let id = self.driver_order[k];
            let Some(mut dr) = self.drivers[id].take() else {
                continue;
            };
            let view = RaceView { competitors: &self.competitors, drivers: &self.drivers, race_clock: self.race_clock, racing: self.racing };
            dr.physics_process(delta, &mut self.cars[id], &view);
            let rescue = dr.rescue_requested;
            self.drivers[id] = Some(dr);
            if rescue {
                self.rescue(id);
            }
        }
    }

    pub fn step_cars(&mut self, delta: f64) {
        let track = self.track.clone();
        for car in self.cars.iter_mut() {
            car.physics_process(delta, Some(&track));
            car.integrate(delta);
        }
    }

    fn track_events(&mut self) {
        let n = self.cars.len();
        let slip = SPIN_SLIP_DEG.to_radians();
        for (c, car) in self.competitors.iter_mut().zip(self.cars.iter()) {
            let slipping = car.body_slip.abs() > slip && car.linear_velocity.length() > 8.0;
            if slipping && !c.spinning {
                c.spins += 1;
            }
            c.spinning = slipping;
        }
        if self.touching.len() != n * n {
            self.touching.clear();
            self.touching.resize(n * n, false);
        }
        for a in 0..n {
            for b in (a + 1)..n {
                let hit = boxes_overlap(&self.cars[a], &self.cars[b]);
                let was = self.touching[a * n + b];
                if hit && !was {
                    self.contacts += 1;
                }
                self.touching[a * n + b] = hit;
            }
        }
    }

    pub fn director_process(&mut self, delta: f64) {
        if self.state == State::Practice {
            return;
        }
        self.race_clock += delta;
        if self.state == State::Countdown {
            if self.race_clock >= 0.0 {
                self.state = State::Racing;
                self.racing = true;
                for car in self.cars.iter_mut() {
                    car.hold = false;
                }
            }
        }
        for i in 0..self.competitors.len() {
            self.track_state(i, delta);
            if self.competitors[i].rescue_pending {
                self.competitors[i].rescue_wait += delta;
                self.try_rescue(i);
            }
        }
        self.rank();
        self.update_draft();
        if self.state == State::Racing && self.finish_order.len() == self.competitors.len() {
            self.state = State::Done;
        }
        let waiting_for_player = self.humans.iter().any(|&p| !self.competitors[p].finished);
        if self.finished_at >= 0.0 && self.race_clock - self.finished_at > COOLDOWN_TIME && !waiting_for_player {
            self.state = State::Done;
        }
    }

    fn update_draft(&mut self) {
        let line = &*self.line;
        for i in 0..self.competitors.len() {
            let mut best: f64 = 0.0;
            if self.state == State::Racing && self.draft_enabled {
                let c = &self.competitors[i];
                for (j, o) in self.competitors.iter().enumerate() {
                    if j == i {
                        continue;
                    }
                    let gap = line.ds(c.s, o.s);
                    if gap > 4.5 && gap < DRAFT_RANGE && (o.d - c.d).abs() < 1.8 {
                        best = best.max(DRAFT * (1.0 - (gap - 4.5) / (DRAFT_RANGE - 4.5)));
                    }
                }
            }
            self.cars[i].draft = best;
        }
    }

    fn track_state(&mut self, i: usize, delta: f64) {
        let line = &*self.line;
        let car = &self.cars[i];
        let c = &mut self.competitors[i];
        let pos = car.position;
        let idx = line.locate(pos, c.idx);
        c.idx = idx as i64;
        let s = line.s_of(pos, idx);
        c.d = line.d_of(pos, idx);
        let v2 = DVec2::new(car.linear_velocity.x, car.linear_velocity.z);
        c.v_s = v2.dot(line.tan2[idx]);
        c.v_d = v2.dot(line.side2[idx]);
        if v2.length() > 2.0 {
            c.heading_error = c.v_d.atan2(c.v_s);
        } else {
            let f3 = car.forward();
            let f = DVec2::new(f3.x, f3.z);
            c.heading_error = f.dot(line.side2[idx]).atan2(f.dot(line.tan2[idx]));
        }
        let rf = line.sample(&line.line_v, s).max(1.0);
        c.pace = lerp(c.pace, c.v_s / rf, 1.0 - (-delta / 0.6).exp());
        let prev = c.prev_s.unwrap_or(s);
        if prev > line.length * 0.8 && s < line.length * 0.2 {
            c.crossings += 1;
            if c.crossings >= 2 && c.lap_start >= 0.0 && !c.finished {
                c.last_lap = self.race_clock - c.lap_start;
                c.lap_times.push(c.last_lap);
                c.best_lap = if c.best_lap < 0.0 { c.last_lap } else { c.best_lap.min(c.last_lap) };
            }
            c.lap_start = self.race_clock;
            if (c.crossings > self.laps || !self.finish_order.is_empty()) && c.crossings >= 2 && !c.finished && self.state != State::Countdown {
                c.finished = true;
                c.finish_time = self.race_clock;
                self.finish_order.push(i);
                if self.finished_at < 0.0 {
                    self.finished_at = self.race_clock;
                }
                if let Some(d) = self.drivers[i].as_mut() {
                    d.mode = Mode::Cooldown;
                }
            }
        } else if prev < line.length * 0.2 && s > line.length * 0.8 {
            c.crossings -= 1;
            c.lap_start = -1.0;
        }
        c.prev_s = Some(s);
        c.s = s;
        c.progress = (c.crossings - 1) as f64 * line.length + s;
        let mut grass = 0;
        for w in car.wheels.iter() {
            if w.grounded && w.surface < 0.7 {
                grass += 1;
            }
        }
        let off = grass >= 2;
        if off && !c.off_track && !c.finished && self.race_clock - c.last_off_end > 1.5 {
            c.off_track_count += 1;
        }
        if c.off_track && !off {
            c.last_off_end = self.race_clock;
        }
        c.off_track = off;
    }

    fn rank(&mut self) {
        let mut order = std::mem::take(&mut self.order);
        order.clear();
        order.extend(0..self.competitors.len());
        let comps = &self.competitors;
        order.sort_by(|&a, &b| {
            let (ca, cb) = (&comps[a], &comps[b]);
            if ca.finished != cb.finished {
                return cb.finished.cmp(&ca.finished);
            }
            if ca.finished {
                return ca.finish_time.partial_cmp(&cb.finish_time).unwrap_or(std::cmp::Ordering::Equal);
            }
            cb.progress.partial_cmp(&ca.progress).unwrap_or(std::cmp::Ordering::Equal)
        });
        for (i, &id) in order.iter().enumerate() {
            self.competitors[id].position = i + 1;
        }
        self.order = order;
    }

    pub fn gap_seconds(&self, ahead: usize, behind: usize) -> f64 {
        let line = &*self.line;
        let (a, b) = (&self.competitors[ahead], &self.competitors[behind]);
        if a.finished && b.finished {
            return b.finish_time - a.finish_time;
        }
        let dist = a.progress - b.progress;
        let laps_down = (dist / line.length).floor();
        let t = laps_down * line.lap_time;
        let mut dt = line.time_at(a.s) - line.time_at(b.s);
        if dt < 0.0 && dist - laps_down * line.length > 0.0 {
            dt += line.lap_time;
        }
        (t + dt) / b.pace.max(0.6)
    }

    pub fn rescue(&mut self, id: usize) {
        let c = &mut self.competitors[id];
        if !c.rescue_pending {
            c.rescue_wait = 0.0;
        }
        c.rescue_pending = true;
        self.try_rescue(id);
    }

    fn try_rescue(&mut self, id: usize) {
        let line = self.line.clone();
        let mut s = self.competitors[id].s;
        let wait = self.competitors[id].rescue_wait;
        let relax = (1.0 - wait / 6.0).clamp(0.35, 1.0);
        let others = || self.competitors.iter().enumerate().filter(|(j, _)| *j != id).map(|(_, o)| o);
        let clear = others().all(|o| {
            let gap = line.ds(o.s, s);
            gap.abs() >= 14.0 * relax && (gap <= 0.0 || gap / o.v_s.max(5.0) >= 2.5 * relax)
        });
        if !clear {
            if wait < RESCUE_PATIENCE {
                return;
            }
            // Someone may be parked there. Take the nearest free place, behind first, on
            // this side of the start line so that no lap is gained or lost.
            let free = |q: &f64| *q > 0.0 && *q < line.length && others().all(|o| {
                let gap = line.ds(o.s, *q);
                gap.abs() > 8.0 && (gap <= 0.0 || gap / o.v_s.max(5.0) >= 2.5 * relax)
            });
            let Some(q) = (1..=60).flat_map(|k| [s - 8.0 * k as f64, s + 8.0 * k as f64]).find(free) else {
                return;
            };
            s = q;
        }
        let idx = line.index_at(s);
        let lateral = line.line_d[idx];
        let p2 = line.point(idx, lateral);
        let t2 = line.tan2[idx];
        let (pose, rot) = ground_pose(&self.track, idx, p2, t2);
        let car = &mut self.cars[id];
        let held = car.hold;
        car.reset_to(pose, rot);
        car.hold = held;
        let pos = car.position;
        let c = &mut self.competitors[id];
        c.rescue_pending = false;
        c.idx = idx as i64;
        c.s = line.s_of(pos, idx);
        c.prev_s = Some(c.s);
        c.resets += 1;
    }
}

pub fn ground_pose(track: &Track, idx: usize, p2: DVec2, t2: DVec2) -> (DVec3, glam::DQuat) {
    // Use the same road level for the centre and both pitch samples.
    let height = |p: DVec2| track.layered_height(DVec3::new(p.x, track.points[idx].y, p.y));
    let ahead = height(p2 + t2 * 2.0);
    let behind = height(p2 - t2 * 2.0);
    let y = height(p2);
    let fwd = DVec3::new(t2.x, (ahead - behind) / 4.0, t2.y).normalize();
    (DVec3::new(p2.x, y + 0.7, p2.y), looking_at(fwd, DVec3::Y))
}
