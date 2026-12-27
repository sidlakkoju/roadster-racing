use racer_core::ghost_lap::{GhostLap, DT, EVERY, STRIDE};
use racer_core::limits::CarLimits;
use racer_core::line::RacingLine;
use racer_core::track::Track;
use racer_core::tuning::CarTuning;
use std::sync::Arc;

fn run(level: f64, wet: bool, slice: u32) -> GhostLap {
    let track = Arc::new(Track::default_elevated());
    let tuning = CarTuning::default();
    let mut line = RacingLine::new(track.clone(), Arc::new(CarLimits::new(&tuning)));
    line.build(None);
    let line = if wet { GhostLap::plan(&line, &tuning, tuning.tire_grip * 0.7) } else { Arc::new(line) };
    let mut g = GhostLap::new(track, line, None, &tuning, wet, level, 1);
    while !g.done {
        g.step(slice);
    }
    g
}

#[test]
fn faster_levels_record_faster_laps_from_line_to_line() {
    let mut before = f64::INFINITY;
    for level in 1..=5 {
        let started = std::time::Instant::now();
        let g = run(level as f64, false, 64);
        println!("level {level}: {:.3} s, with the line built in {:.0} ms", g.lap, started.elapsed().as_secs_f64() * 1000.0);
        assert!(g.lap > 30.0 && g.lap < before, "level {level} did {}", g.lap);
        before = g.lap;
        let n = g.rows.len() / STRIDE;
        assert_eq!(g.rows.len() % STRIDE, 0);
        // One row every few ticks, and one at the finish.
        assert_eq!(n, (g.lap / DT / EVERY as f64 - 1e-6).ceil() as usize + 1);
        let at = |i: usize| (g.rows[i * STRIDE], g.rows[i * STRIDE + 2]);
        let apart = |a: (f32, f32), b: (f32, f32)| ((a.0 - b.0).powi(2) + (a.1 - b.1).powi(2)).sqrt();
        assert!(apart(at(0), at(n - 1)) < 15.0, "it ends where it began");
        for i in 1..n {
            assert!(apart(at(i - 1), at(i)) < 5.0, "no jumps");
        }
    }
}

#[test]
fn slices_make_no_difference_and_rain_slows_it() {
    let dry = run(3.0, false, 7);
    assert_eq!(dry.rows, run(3.0, false, 5000).rows);
    let wet = run(3.0, true, 5000);
    assert!(wet.lap > dry.lap + 1.0, "wet {} dry {}", wet.lap, dry.lap);
}
