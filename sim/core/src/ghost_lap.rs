//! One AI flying lap, recorded for a ghost to replay. It runs in slices, so the game can
//! drive it a little each frame without a thread.
use crate::limits::CarLimits;
use crate::line::RacingLine;
use crate::race::{hot_lap_skill, Race};
use crate::track::Track;
use crate::track_tune::TrackTune;
use crate::tuning::CarTuning;
use std::sync::Arc;

pub const DT: f64 = 1.0 / 120.0;
/// Ticks between samples.
pub const EVERY: u32 = 4;
/// Floats a sample: position, rotation (x, y, z, w), steering angle, compression per wheel,
/// and the track point it is at.
pub const STRIDE: usize = 13;
/// Metres before the line where the car starts, already moving.
const RUN_UP: f64 = 70.0;

pub struct GhostLap {
    race: Race,
    ticks: u32,
    lap_ticks: Option<u32>,
    limit: u32,
    pub rows: Vec<f32>,
    pub done: bool,
    /// Seconds, or -1 without a clean lap.
    pub lap: f64,
}

impl GhostLap {
    /// `line` has the speeds the driver plans with, and `tuning` is the car it drives.
    pub fn new(track: Arc<Track>, line: Arc<RacingLine>, tune: Option<&TrackTune>, tuning: &CarTuning, wet: bool, level: f64, seed: u64) -> GhostLap {
        let mut skill = hot_lap_skill(level, tune, line.apexes.len());
        // The same lap comes round every time, so it shouldn't have a blunder in it.
        skill.mistakes = 0.0;
        let limit = ((line.lap_time * 2.5 + 20.0) / DT) as u32;
        let mut race = Race::new(track, line.clone(), None);
        let start = line.length - RUN_UP.min(line.length * 0.15);
        let id = race.add_ghost("Ghost", line, skill, seed, start, tuning);
        race.cars[id].wet = wet;
        race.begin_ghost_run();
        GhostLap { race, ticks: 0, lap_ticks: None, limit, rows: Vec::new(), done: false, lap: -1.0 }
    }

    /// The line with the speeds of a car on `grip`.
    pub fn plan(line: &RacingLine, tuning: &CarTuning, grip: f64) -> Arc<RacingLine> {
        let mut t = tuning.clone();
        t.tire_grip = grip;
        let mut own = line.clone();
        own.limits = Arc::new(CarLimits::new(&t));
        own.refresh();
        Arc::new(own)
    }

    pub fn step(&mut self, ticks: u32) {
        for _ in 0..ticks {
            if self.done {
                return;
            }
            self.race.update_logic(DT);
            let c = &self.race.competitors[0];
            if let Some(&lap) = c.lap_times.first() {
                self.lap = lap;
                self.sample();
                self.done = true;
                return;
            }
            if c.resets > 0 || self.ticks > self.limit {
                self.rows.clear();
                self.done = true;
                return;
            }
            if c.crossings >= 1 {
                let k = self.lap_ticks.map_or(0, |t| t + 1);
                self.lap_ticks = Some(k);
                if k % EVERY == 0 {
                    self.sample();
                }
            }
            self.race.step_cars(DT);
            self.ticks += 1;
        }
    }

    fn sample(&mut self) {
        let car = &self.race.cars[0];
        let (p, q) = (car.position, car.rotation);
        self.rows.extend([p.x, p.y, p.z, q.x, q.y, q.z, q.w, car.steer_angle].map(|v| v as f32));
        self.rows.extend(car.wheels.iter().map(|w| w.compression as f32));
        self.rows.push(self.race.competitors[0].idx as f32);
    }
}
