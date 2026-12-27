use crate::{read_tuning, NativeTrack};
use glam::{DMat3, DQuat, DVec3};
use godot::classes::Resource;
use godot::prelude::*;
use racer_core::car::Car;
use racer_core::driver::Mode;
use racer_core::ghost_lap::{self, GhostLap};
use racer_core::limits::CarLimits;
use racer_core::line::RacingLine;
use racer_core::plan_view;
use racer_core::race::{hot_lap_skill, Race, State};
use racer_core::rng::Rng;
use racer_core::track_tune::TrackTune;
use racer_core::tuning::CarTuning;
use std::collections::VecDeque;
use std::sync::Arc;

pub const IN_STRIDE: usize = 42;
pub const OUT_HEADER: usize = 8;
pub const OUT_STRIDE: usize = 44;

pub fn read_tune(res: &Gd<Resource>) -> TrackTune {
    let mut t = TrackTune::default();
    let num = |name: &str| res.get(name).try_to::<f64>().ok();
    let arr = |name: &str| {
        res.get(name)
            .try_to::<PackedFloat32Array>()
            .ok()
            .map(|a| a.as_slice().iter().map(|v| *v as f64).collect::<Vec<f64>>())
    };
    if let Ok(s) = res.get("signature").try_to::<GString>() {
        t.signature = s.to_string();
    }
    macro_rules! nums {
        ($($field:ident),*) => {
            $(
                if let Some(v) = num(stringify!($field)) {
                    t.$field = v;
                }
            )*
        };
    }
    macro_rules! arrs {
        ($($field:ident),*) => {
            $(
                if let Some(v) = arr(stringify!($field)) {
                    t.$field = v;
                }
            )*
        };
    }
    nums!(mu, brake, omega, kr, slip_ok, front_alpha, edge_grip, best_lap, edge_margin, curb_reach, tire_grip);
    arrs!(line_offsets, corner_speed, corner_brake, level_factors, reference_laps);
    t
}

fn state_code(s: State) -> f64 {
    match s {
        State::Practice => 0.0,
        State::Countdown => 1.0,
        State::Racing => 2.0,
        State::Done => 3.0,
    }
}

fn flag(b: bool) -> f64 {
    if b {
        1.0
    } else {
        0.0
    }
}

#[derive(GodotClass)]
#[class(base=RefCounted, init)]
pub struct NativeRace {
    race: Option<Race>,
    tuning: CarTuning,
    seen_resets: Vec<u32>,
    teleport: Vec<bool>,
    out: PackedFloat64Array,
    history: VecDeque<(i64, Option<Race>, Vec<u32>)>,
    #[init(val = 900)]
    history_capacity: usize,
    view_buf: Vec<f32>,
}

impl NativeRace {
    fn driver_line(race: &mut Race, line: Arc<RacingLine>) {
        for driver in race.drivers.iter_mut().flatten() {
            driver.line = line.clone();
            if driver.plan_i0 >= 0 {
                driver.replan_timer = 0.0;
            }
        }
    }

    fn mark_all(&mut self) {
        let n = self.race.as_ref().map_or(0, |r| r.competitors.len());
        self.teleport.clear();
        self.teleport.resize(n, true);
        self.seen_resets.clear();
        if let Some(r) = &self.race {
            self.seen_resets.extend(r.competitors.iter().map(|c| c.resets));
        }
    }

    fn detect_teleports(&mut self) {
        let Some(r) = &self.race else {
            return;
        };
        let n = r.competitors.len();
        self.teleport.resize(n, false);
        self.seen_resets.resize(n, 0);
        for (i, c) in r.competitors.iter().enumerate() {
            if c.resets != self.seen_resets[i] {
                self.seen_resets[i] = c.resets;
                self.teleport[i] = true;
            }
        }
    }

    fn push(&mut self, input: &[f64]) {
        let Some(r) = self.race.as_mut() else {
            return;
        };
        for (i, car) in r.cars.iter_mut().enumerate() {
            let b = i * IN_STRIDE;
            if b + IN_STRIDE > input.len() {
                break;
            }
            let v = &input[b..b + IN_STRIDE];
            car.position = DVec3::new(v[0], v[1], v[2]);
            let m = DMat3::from_cols(DVec3::new(v[3], v[4], v[5]), DVec3::new(v[6], v[7], v[8]), DVec3::new(v[9], v[10], v[11]));
            car.rotation = DQuat::from_mat3(&m).normalize();
            car.linear_velocity = DVec3::new(v[12], v[13], v[14]);
            car.angular_velocity = DVec3::new(v[15], v[16], v[17]);
            car.speed = v[18];
            car.body_slip = v[19];
            car.engine_rpm = v[20];
            car.gear = v[21] as i32;
            car.hold = v[22] > 0.5;
            car.input_steer = v[23];
            car.input_throttle = v[24];
            car.input_brake = v[25];
            for k in 0..4 {
                let w = &mut car.wheels[k];
                let o = 26 + k * 4;
                w.grounded = v[o] > 0.5;
                w.surface = v[o + 1];
                w.slip_ratio = v[o + 2];
                w.slip_angle = v[o + 3];
            }
        }
    }

    fn fill(&mut self) -> PackedFloat64Array {
        self.detect_teleports();
        let Some(r) = &self.race else {
            self.out.resize(OUT_HEADER);
            self.out.as_mut_slice().fill(0.0);
            return self.out.clone();
        };
        let n = r.competitors.len();
        self.out.resize(OUT_HEADER + n * OUT_STRIDE);
        let o = self.out.as_mut_slice();
        o[0] = state_code(r.state);
        o[1] = r.race_clock;
        o[4] = flag(r.racing);
        o[5] = r.finished_at;
        o[6] = r.finish_order.len() as f64;
        for i in 0..n {
            let c = &r.competitors[i];
            let car = &r.cars[i];
            let b = OUT_HEADER + i * OUT_STRIDE;
            let x = &mut o[b..b + OUT_STRIDE];
            x[0] = car.input_steer;
            x[1] = car.input_throttle;
            x[2] = car.input_brake;
            x[3] = flag(car.hold);
            x[4] = car.draft;
            x[5] = flag(self.teleport[i]);
            x[6] = c.idx as f64;
            x[7] = c.s;
            x[8] = c.d;
            x[9] = c.v_s;
            x[10] = c.v_d;
            x[11] = c.pace;
            x[12] = c.crossings as f64;
            x[13] = c.progress;
            x[14] = c.position as f64;
            x[15] = flag(c.finished);
            x[16] = c.finish_time;
            x[17] = c.lap_start;
            x[18] = c.last_lap;
            x[19] = c.best_lap;
            x[20] = flag(c.off_track);
            x[21] = c.off_track_count as f64;
            x[22] = c.resets as f64;
            x[25] = c.lap_times.len() as f64;
            x[26] = c.grid_slot as f64;
            x[43] = c.spins as f64;
            match r.drivers[i].as_ref() {
                Some(d) => {
                    x[28] = d.lateral_error;
                    x[29] = d.target_speed;
                    x[30] = d.plan_lane as f64;
                    x[31] = d.mistake_zone as f64;
                    x[32] = d.defend_side as f64;
                    x[33] = d.evading;
                    x[34] = d.attack_target.map_or(-1.0, |t| t as f64);
                    x[35] = d.pass_side as f64;
                    x[36] = d.free_pace;
                    x[37] = d.passes_tried as f64;
                    x[38] = d.passes_done as f64;
                    x[39] = d.passes_aborted as f64;
                    x[40] = d.mistakes_made as f64;
                    x[41] = d.following.map_or(-1.0, |t| t as f64);
                    x[42] = if d.mode == Mode::Cooldown { 1.0 } else { 0.0 };
                }
                None => {
                    x[27..43].fill(0.0);
                    x[34] = -1.0;
                    x[41] = -1.0;
                }
            }
        }
        for t in self.teleport.iter_mut() {
            *t = false;
        }
        self.out.clone()
    }
}

#[godot_api]
impl NativeRace {
    #[func]
    fn set_history_capacity(&mut self, capacity: i64) {
        self.history_capacity = capacity.max(1) as usize;
    }

    #[func]
    fn save_state(&mut self, frame: i64) {
        while self.history.back().is_some_and(|h| h.0 >= frame) {
            self.history.pop_back();
        }
        self.history.push_back((frame, self.race.clone(), self.seen_resets.clone()));
        while self.history.len() > self.history_capacity {
            self.history.pop_front();
        }
    }

    #[func]
    fn discard_states_after(&mut self, frame: i64) {
        while self.history.back().is_some_and(|h| h.0 > frame) {
            self.history.pop_back();
        }
    }

    #[func]
    fn load_state(&mut self, frame: i64) -> bool {
        self.discard_states_after(frame);
        let Some((f, race, seen)) = self.history.back() else {
            return false;
        };
        if *f != frame {
            return false;
        }
        let mut restored = race.clone();
        if let (Some(active), Some(saved)) = (&self.race, &mut restored) {
            // Weather belongs to the session. Rewinding through a weather
            // change must not put the AI back on the old speed limits.
            if !Arc::ptr_eq(&active.line, &saved.line) {
                saved.line = active.line.clone();
                if let Some(driver) = active.drivers.iter().flatten().next() {
                    Self::driver_line(saved, driver.line.clone());
                }
            }
        }
        self.race = restored;
        self.seen_resets = seen.clone();
        let n = self.seen_resets.len();
        self.teleport.clear();
        self.teleport.resize(n, false);
        true
    }

    #[func]
    fn clear_states(&mut self) {
        self.history.clear();
    }

    #[constant]
    const IN_STRIDE: i64 = IN_STRIDE as i64;
    #[constant]
    const OUT_HEADER: i64 = OUT_HEADER as i64;
    #[constant]
    const OUT_STRIDE: i64 = OUT_STRIDE as i64;

    #[func]
    fn build(&mut self, track: Gd<NativeTrack>, tuning: Gd<Resource>, offsets: PackedFloat32Array, edge_margin: f64, curb_reach: f64, tune: Option<Gd<Resource>>) -> bool {
        let Some(tr) = track.bind().track.clone() else {
            return false;
        };
        self.tuning = read_tuning(&tuning);
        let limits = Arc::new(CarLimits::new(&self.tuning));
        let mut line = RacingLine::new(tr.clone(), limits);
        if offsets.len() != line.n {
            return false;
        }
        line.set_margins(edge_margin, curb_reach);
        line.line_d = offsets.as_slice().iter().map(|v| *v as f64).collect();
        line.refresh();
        let tune = tune.map(|t| read_tune(&t));
        let mut race = Race::new(tr, Arc::new(line), tune);
        // The AI's car in a race without a player.
        race.base_tuning = self.tuning.clone();
        self.race = Some(race);
        self.mark_all();
        true
    }

    #[func]
    fn set_planning_grip(&mut self, grip: f64, ai_scale: f64) {
        let Some(r) = &mut self.race else { return };
        let profile = |line: &RacingLine, tuning: &CarTuning| {
            let mut adjusted = line.clone();
            adjusted.limits = Arc::new(CarLimits::new(tuning));
            adjusted.refresh();
            Arc::new(adjusted)
        };
        // A live weather change keeps the same grid, clocks, lane offsets
        // and driver traits. Only the feasible speeds and braking points move.
        if self.tuning.tire_grip != grip {
            self.tuning.tire_grip = grip;
            r.line = profile(&r.line, &self.tuning);
        }
        // All drivers share one extra profile. Keep the player's racing
        // line at the full physical limit, independent of AI difficulty.
        if r.drivers.iter().any(Option::is_some) {
            let line = if ai_scale < 1.0 {
                let mut ai = self.tuning.clone();
                ai.tire_grip *= ai_scale;
                profile(&r.line, &ai)
            } else {
                r.line.clone()
            };
            Self::driver_line(r, line);
        }
    }

    #[func]
    fn line_positions(&self) -> PackedVector3Array {
        let mut out = PackedVector3Array::new();
        if let Some(r) = &self.race {
            let l = &r.line;
            for i in 0..l.n {
                let p = l.point(i, l.line_d[i]);
                out.push(Vector3::new(p.x as f32, r.track.surface_height(p.x, p.y) as f32, p.y as f32));
            }
        }
        out
    }

    #[func]
    fn line_speeds(&self, mu_scale: f64, brake_scale: f64) -> PackedFloat64Array {
        match &self.race {
            Some(r) => PackedFloat64Array::from(r.line.speed_profile(&r.line.line_kappa, mu_scale, brake_scale, 1.0).as_slice()),
            None => PackedFloat64Array::new(),
        }
    }

    #[func]
    fn model_lap(&self) -> f64 {
        self.race.as_ref().map_or(0.0, |r| r.line.lap_time)
    }

    #[func]
    fn start_race(&mut self, seed: i64, laps: f64, level: f64, opponents: f64, bot_level: i64, with_player: bool) -> i64 {
        self.start_race_with(seed, laps, level, opponents, bot_level, i64::from(with_player))
    }

    /// A race with several people at this computer.
    #[func]
    fn start_race_with(&mut self, seed: i64, laps: f64, level: f64, opponents: f64, bot_level: i64, humans: i64) -> i64 {
        let tuning = self.tuning.clone();
        let Some(r) = self.race.as_mut() else {
            return 0;
        };
        r.seed_value = seed as u64;
        r.settings.laps = laps;
        r.settings.ai_level = level;
        r.settings.opponents = opponents;
        r.bot_level = bot_level as i32;
        r.draft_enabled = true;
        let others = (1..humans).map(|_| Car::new(tuning.clone())).collect();
        r.start_race_with((humans > 0).then(|| Car::new(tuning)), others);
        let n = r.competitors.len() as i64;
        self.mark_all();
        n
    }

    #[func]
    fn start_hot_lap(&mut self, seed: i64, back: f64, level: f64) -> i64 {
        let tuning = self.tuning.clone();
        let Some(r) = self.race.as_mut() else {
            return -1;
        };
        r.end_race();
        let line = r.line.clone();
        let skill = hot_lap_skill(level, r.tune.as_ref(), line.apexes.len());
        let mut rng = Rng::new(seed as u64);
        let id = r.add_ghost("Hot lap", line.clone(), skill, rng.randi() as u64, line.length - back, &tuning);
        r.begin_ghost_run();
        self.mark_all();
        id as i64
    }

    #[func]
    fn end_race(&mut self) {
        if let Some(r) = self.race.as_mut() {
            r.end_race();
        }
        self.mark_all();
    }

    #[func]
    fn count(&self) -> i64 {
        self.race.as_ref().map_or(0, |r| r.competitors.len() as i64)
    }

    #[func]
    fn player(&self) -> i64 {
        self.race.as_ref().and_then(|r| r.player).map_or(-1, |p| p as i64)
    }

    /// 0 for player 1, 1 for player 2 and so on, -1 for the AI.
    #[func]
    fn human_index(&self, i: i64) -> i64 {
        self.race.as_ref().and_then(|r| r.humans.iter().position(|&h| h as i64 == i)).map_or(-1, |k| k as i64)
    }

    #[func]
    fn name(&self, i: i64) -> GString {
        self.race.as_ref().and_then(|r| r.competitors.get(i as usize)).map_or(GString::new(), |c| GString::from(c.name.as_str()))
    }

    #[func]
    fn is_player(&self, i: i64) -> bool {
        self.race.as_ref().and_then(|r| r.competitors.get(i as usize)).is_some_and(|c| c.is_player)
    }

    #[func]
    fn has_driver(&self, i: i64) -> bool {
        self.race.as_ref().and_then(|r| r.drivers.get(i as usize)).is_some_and(|d| d.is_some())
    }

    #[func]
    fn creation_index(&self, i: i64) -> i64 {
        self.race.as_ref().and_then(|r| r.driver_order.iter().position(|&d| d == i as usize)).map_or(-1, |p| p as i64)
    }

    #[func]
    fn skill(&self, i: i64) -> PackedFloat64Array {
        let mut a = PackedFloat64Array::new();
        let Some(d) = self.race.as_ref().and_then(|r| r.drivers.get(i as usize)).and_then(|d| d.as_ref()) else {
            return a;
        };
        let s = &d.skill;
        for v in [
            s.level as f64,
            s.level_value,
            s.mu,
            s.replan,
        ] {
            a.push(v);
        }
        a
    }

    #[func]
    fn update(&mut self, delta: f64, input: PackedFloat64Array) -> PackedFloat64Array {
        self.push(input.as_slice());
        if let Some(r) = self.race.as_mut() {
            r.update_logic(delta);
        }
        self.fill()
    }

    #[func]
    fn snapshot(&mut self) -> PackedFloat64Array {
        self.fill()
    }

    #[func]
    fn teleport_state(&self, i: i64) -> PackedFloat64Array {
        let mut a = PackedFloat64Array::new();
        let Some(car) = self.race.as_ref().and_then(|r| r.cars.get(i as usize)) else {
            return a;
        };
        let m = DMat3::from_quat(car.rotation);
        for v in [
            m.x_axis.x,
            m.x_axis.y,
            m.x_axis.z,
            m.y_axis.x,
            m.y_axis.y,
            m.y_axis.z,
            m.z_axis.x,
            m.z_axis.y,
            m.z_axis.z,
            car.position.x,
            car.position.y,
            car.position.z,
            car.linear_velocity.x,
            car.linear_velocity.y,
            car.linear_velocity.z,
            car.angular_velocity.x,
            car.angular_velocity.y,
            car.angular_velocity.z,
            car.gear as f64,
            car.wheels[0].spin,
            car.wheels[1].spin,
            car.wheels[2].spin,
            car.wheels[3].spin,
            flag(car.hold),
        ] {
            a.push(v);
        }
        a
    }

    #[func]
    fn lap_time(&self, i: i64, k: i64) -> f64 {
        self.race.as_ref().and_then(|r| r.competitors.get(i as usize)).and_then(|c| c.lap_times.get(k as usize).copied()).unwrap_or(-1.0)
    }

    #[func]
    fn finish_order_at(&self, k: i64) -> i64 {
        self.race.as_ref().and_then(|r| r.finish_order.get(k as usize).copied()).map_or(-1, |v| v as i64)
    }

    #[func]
    fn rescue(&mut self, i: i64) {
        if let Some(r) = self.race.as_mut() {
            if (i as usize) < r.competitors.len() {
                r.rescue(i as usize);
            }
        }
    }

    #[func]
    fn gap_seconds(&self, ahead: i64, behind: i64) -> f64 {
        let Some(r) = &self.race else {
            return 0.0;
        };
        let n = r.competitors.len();
        if ahead < 0 || behind < 0 || ahead as usize >= n || behind as usize >= n {
            return 0.0;
        }
        r.gap_seconds(ahead as usize, behind as usize)
    }

    #[func]
    fn planner_stamp(&self, i: i64) -> i64 {
        match &self.race {
            Some(r) if i >= 0 => plan_view::stamp(r, i as usize),
            _ => -2,
        }
    }

    #[func]
    fn planner_view(&mut self, i: i64, since: i64) -> PackedFloat32Array {
        let Some(r) = &self.race else {
            return PackedFloat32Array::new();
        };
        if i < 0 || plan_view::stamp(r, i as usize) == since {
            return PackedFloat32Array::new();
        }
        if !plan_view::export(r, i as usize, &mut self.view_buf) {
            return PackedFloat32Array::new();
        }
        PackedFloat32Array::from(self.view_buf.as_slice())
    }

    #[func]
    fn plan_at(&self, i: i64, kind: i64, s: f64, fallback: f64) -> f64 {
        let Some(d) = self.race.as_ref().and_then(|r| r.drivers.get(i as usize)).and_then(|d| d.as_ref()) else {
            return fallback;
        };
        let arr = match kind {
            0 => &d.plan_d,
            1 => &d.plan_v,
            _ => &d.plan_k,
        };
        d.plan_value(arr, s, fallback)
    }
}

/// An AI lap for the player to race, driven in slices on the calling thread.
#[derive(GodotClass)]
#[class(base=RefCounted, init)]
pub struct NativeGhostLap {
    run: Option<GhostLap>,
}

#[godot_api]
impl NativeGhostLap {
    #[constant]
    const STRIDE: i64 = ghost_lap::STRIDE as i64;
    #[constant]
    const EVERY: i64 = ghost_lap::EVERY as i64;

    /// Takes the line and tune from `race` as they are now. `tuning` is the car itself,
    /// and `plan_grip` what its driver counts on.
    #[func]
    fn start(&mut self, race: Gd<NativeRace>, tuning: Gd<Resource>, plan_grip: f64, wet: bool, level: f64) -> bool {
        let race = race.bind();
        let Some(r) = race.race.as_ref() else {
            return false;
        };
        let car = read_tuning(&tuning);
        let line = GhostLap::plan(&r.line, &car, plan_grip);
        self.run = Some(GhostLap::new(r.track.clone(), line, r.tune.as_ref(), &car, wet, level, 1));
        true
    }

    /// Returns true once the lap is over.
    #[func]
    fn step(&mut self, ticks: i64) -> bool {
        let Some(run) = self.run.as_mut() else {
            return true;
        };
        run.step(ticks.max(0) as u32);
        run.done
    }

    /// Seconds, or -1 without a clean lap.
    #[func]
    fn lap(&self) -> f64 {
        self.run.as_ref().map_or(-1.0, |r| r.lap)
    }

    #[func]
    fn rows(&self) -> PackedFloat32Array {
        self.run.as_ref().map_or(PackedFloat32Array::new(), |r| PackedFloat32Array::from(r.rows.as_slice()))
    }
}
