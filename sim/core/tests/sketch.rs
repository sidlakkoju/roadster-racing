//! Drawn tracks: the cleaner's rules, and grade separation where a track crosses itself.
use racer_core::elevation::{speed_estimate, ElevationParams, CLEARANCE, CORNER_CLEARANCE, G};
use racer_core::limits::CarLimits;
use racer_core::line::RacingLine;
use racer_core::sketch::{audit, clean_sketch, SketchParams, Structure};
use racer_core::track::{Track, DECK_HALF, DEFAULT_ORIGIN_OFFSET, HALF_WIDTH, ROAD_LIFT, TERRAIN_DROP};
use std::f64::consts::TAU;
use std::sync::Arc;

fn curve(n: usize, f: impl Fn(f64) -> (f64, f64)) -> Vec<(f64, f64)> {
    (0..n).map(|i| f(i as f64 / n as f64 * TAU)).collect()
}

fn wobble(p: Vec<(f64, f64)>) -> Vec<(f64, f64)> {
    p.into_iter().enumerate().map(|(i, (x, y))| (x + 2.0 * (i as f64 * 0.7).sin(), y + 2.0 * (i as f64 * 1.3).cos())).collect()
}

fn strokes() -> Vec<(&'static str, Vec<(f64, f64)>, usize)> {
    vec![
        ("oval", wobble(curve(200, |t| (300.0 * t.cos(), 150.0 * t.sin()))), 0),
        ("figure eight", wobble(curve(240, |t| (320.0 * t.sin(), 170.0 * (2.0 * t).sin()))), 1),
        ("shallow eight", wobble(curve(240, |t| (360.0 * t.sin(), 60.0 * (2.0 * t).sin()))), 1),
        ("trefoil", wobble(curve(360, |t| (100.0 * (t.sin() + 2.0 * (2.0 * t).sin()), 100.0 * (t.cos() - 2.0 * (2.0 * t).cos())))), 3),
    ]
}

#[test]
fn drawn_tracks_follow_the_rules() {
    let params = SketchParams::default();
    for (name, stroke, crossings) in strokes() {
        let clean = clean_sketch(&stroke, &params).unwrap();
        let t = Track::new(&clean.control_points, DEFAULT_ORIGIN_OFFSET);
        let a = audit(&t, &params);
        println!("{name}: {a:?} {:?}", clean.notes);
        assert!((a.length - params.target_length).abs() < 0.03 * params.target_length, "{name}: length {}", a.length);
        assert!(a.min_radius > 0.8 * params.min_radius, "{name}: radius {}", a.min_radius);
        assert!(a.min_separation > 0.95 * params.min_separation, "{name}: separation {}", a.min_separation);
        assert_eq!(a.crossings, crossings, "{name}: crossings");
        assert!(a.min_cross_angle_deg > params.min_cross_angle_deg - 3.0, "{name}: angle {}", a.min_cross_angle_deg);
    }
}

#[test]
fn crossings_are_grade_separated_within_the_elevation_rules() {
    let params = SketchParams::default();
    let ep = ElevationParams { candidates: 12, ..Default::default() };
    for (name, stroke, crossings) in strokes() {
        if crossings == 0 {
            continue;
        }
        let clean = clean_sketch(&stroke, &params).unwrap();
        let t = Track::with_elevation(&clean.control_points, DEFAULT_ORIGIN_OFFSET, &ep);
        assert_eq!(t.crossings.len(), crossings, "{name}");
        let n = t.n();
        let seg: Vec<f64> = (0..n).map(|i| t.points[i].distance(t.points[(i + 1) % n])).collect();
        let v = speed_estimate(&t.curvature, &seg, ep.design_grip);
        for i in 0..n {
            assert!(t.grade[i].abs() <= ep.max_grade + 0.005, "{name}: grade {} at {i}", t.grade[i]);
            let load = t.vcurv[i] * v[i] * v[i] / G;
            assert!(load >= -ep.crest_g - 0.03 && load <= ep.sag_g + 0.05, "{name}: load {load} at {i}");
        }
        for c in &t.crossings {
            let gap = t.heights[c.over] - t.heights[c.under];
            assert!(gap >= CLEARANCE - 0.05, "{name}: clearance {gap}");
            // The wheels find the deck from above and the lower road from underneath it.
            let o = t.points[c.over];
            let top = t.ground_ray(o + glam::DVec3::Y * 2.0, glam::DVec3::NEG_Y, 10.0).unwrap().0.y;
            assert!((top - o.y).abs() < 0.05, "{name}: deck at {top}, road at {}", o.y);
            let u = t.points[c.under];
            let low = t.ground_ray(u + glam::DVec3::Y * 1.0, glam::DVec3::NEG_Y, 3.0).unwrap().0.y;
            assert!((low - u.y).abs() < 0.05, "{name}: under road at {low}, expected {}", u.y);
            // No lip where the embankment meets the deck: across the road, from well before the
            // structure to well after it, the surface the wheels find is the road.
            for k in -(c.span as i64 + 12)..=(c.span as i64 + 12) {
                let i = (c.over as i64 + k).rem_euclid(n as i64) as usize;
                for lat in [-6.0, -3.0, 0.0, 3.0, 6.0] {
                    let want = t.heights[i] + lat * t.bank[i];
                    let s = t.sides[i];
                    let o = glam::DVec3::new(t.points[i].x + s.x * lat, want + 3.0, t.points[i].z + s.z * lat);
                    let got = t.ground_ray(o, glam::DVec3::NEG_Y, 12.0).unwrap().0.y;
                    assert!((got - want).abs() < 0.15, "{name}: surface {:+.2} m off the road at {k} from the crossing, {lat} m across", got - want);
                }
            }
            // A car on either road locates itself on its own road.
            assert_eq!(t.nearest(o + glam::DVec3::Y * 0.5, -1) as usize, c.over, "{name}: over");
            assert_eq!(t.nearest(u + glam::DVec3::Y * 0.5, -1) as usize, c.under, "{name}: under");
        }
    }
}

/// `deck_ray` only tries the triangles near the ray. It must still find exactly what trying
/// them all does: from any height and angle, at the decks' edges and on the seams between
/// triangles, where two are equally near.
#[test]
fn deck_rays_match_a_search_of_the_whole_deck() {
    let params = SketchParams::default();
    for (name, stroke, _) in strokes() {
        let clean = clean_sketch(&stroke, &params).unwrap();
        let t = Track::with_elevation(&clean.control_points, DEFAULT_ORIGIN_OFFSET, &ElevationParams { candidates: 12, ..Default::default() });
        let whole = |o: glam::DVec3, dir: glam::DVec3, reach: f64| {
            let mut best: Option<(f64, glam::DVec3)> = None;
            for tri in &t.deck {
                if let Some((d, normal)) = racer_core::elevation::ray_triangle(o, dir, tri) {
                    if d <= reach && best.map_or(true, |b| d < b.0) {
                        best = Some((d, normal));
                    }
                }
            }
            best.map(|(d, normal)| (o + dir * d, normal))
        };
        let mut seed = 1u64;
        let mut random = |lo: f64, hi: f64| {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            lo + (hi - lo) * (seed >> 11) as f64 / (1u64 << 53) as f64
        };
        let (mut rays, mut hits) = (0, 0);
        for tri in &t.deck {
            let middle = (tri[0] + tri[1] + tri[2]) / 3.0;
            let mut targets = vec![tri[0], tri[1], tri[2], (tri[0] + tri[1]) / 2.0, (tri[1] + tri[2]) / 2.0, (tri[0] + tri[2]) / 2.0, middle];
            targets.extend((0..4).map(|_| middle + glam::DVec3::new(random(-12.0, 12.0), 0.0, random(-12.0, 12.0))));
            for p in targets {
                let lean = glam::DVec3::new(random(-1.0, 1.0), -1.0, random(-1.0, 1.0)).normalize();
                for (dir, reach) in [(glam::DVec3::NEG_Y, 40.0), (glam::DVec3::NEG_Y, 0.9), (lean, 1.5), (lean, 60.0)] {
                    let o = p - dir * random(0.0, 3.0);
                    let want = whole(o, dir, reach);
                    assert_eq!(t.deck_ray(o, dir, reach), want, "{name}: {o} {dir} {reach}");
                    rays += 1;
                    hits += want.is_some() as usize;
                }
            }
        }
        println!("{name}: {} triangles, {hits} of {rays} rays hit", t.deck.len());
        assert!(t.deck.is_empty() || (hits > rays / 4 && hits < rays));
        assert_eq!(t.deck_ray(glam::DVec3::new(1e5, 9.0, -1e5), glam::DVec3::NEG_Y, 40.0), None, "{name}: far away");
    }
}

/// An upper road that climbs across a skew crossing hangs much lower at one corner than in
/// the middle. A tunnel's roof has to pass under that corner with a car below it.
#[test]
fn a_sloping_deck_clears_the_road_below_at_its_corners() {
    let stroke = curve(240, |t| {
        (
            -53.0 * (t + 0.47).cos() - 186.0 * (2.0 * t + 3.66).cos() - 33.0 * (3.0 * t + 6.01).cos() + 102.0 * (4.0 * t + 2.91).cos(),
            48.0 * (t + 5.77).sin() - 195.0 * (2.0 * t + 0.69).sin() + 95.0 * (3.0 * t + 6.12).sin() - 4.0 * (4.0 * t + 1.04).sin(),
        )
    });
    let clean = clean_sketch(&stroke, &SketchParams { target_length: 1600.0, ..Default::default() }).unwrap();
    let t = Track::with_elevation(&clean.control_points, (0.0, 0.0, 240.0), &ElevationParams { seed: 7, ..Default::default() });
    let n = t.n() as i64;
    assert!(t.pinched);
    for c in t.crossings.iter().filter(|c| c.kind != Structure::Flyover) {
        let mut least = f64::INFINITY;
        for m in -40..=40 {
            let u = (c.under as i64 + m).rem_euclid(n) as usize;
            for lat in [-9.9, -5.0, 0.0, 5.0, 9.9] {
                let q = t.points[u] + t.sides[u] * lat;
                let from = glam::DVec3::new(q.x, t.heights[u] + 40.0, q.z);
                if let Some((hit, _)) = t.deck_ray(from, glam::DVec3::NEG_Y, 60.0) {
                    least = least.min(hit.y - t.heights[u]);
                }
            }
        }
        assert!(least > CORNER_CLEARANCE - 0.1, "deck only {least:.2} m above the road below");
    }
}

#[test]
fn the_visible_bank_stays_behind_the_underpass_walls() {
    let stroke = curve(300, |t| (360.0 * t.sin(), 60.0 * (2.0 * t).sin()));
    let clean = clean_sketch(&stroke, &SketchParams::default()).unwrap();
    let t = Track::with_elevation(&clean.control_points, DEFAULT_ORIGIN_OFFSET, &ElevationParams { candidates: 1, ..Default::default() });
    let c = &t.crossings[0];
    let view = t.terrain_view(2).unwrap();
    // Sample the inner face of the lining, including between its joints where a
    // diagonal through one high vertex can poke several metres into the tunnel.
    let reach = c.span as i64;
    for k in -reach..reach {
        let i = (c.under as i64 + k).rem_euclid(t.n() as i64) as usize;
        let j = (i + 1) % t.n();
        for lat in [-9.9, 9.9] {
            let wall = |i: usize| t.points[i] + t.sides[i] * lat;
            for step in 0..10 {
                let p = wall(i).lerp(wall(j), step as f64 / 10.0);
                let rise = view.height_at(p.x, p.z).unwrap() - p.y;
                assert!(rise < 0.35, "bank protrudes {rise:.2} m at {k}, {lat} m across");
            }
        }
    }
}

#[test]
fn several_roads_can_share_one_crossing() {
    let ep = ElevationParams { candidates: 12, ..Default::default() };
    for levels in [3, 5] {
        // A closed rose visits the origin once per petal. The cleaner can
        // move the crossings slightly, just like a hand-drawn junction.
        let stroke = curve(240, |t| {
            let r = 300.0 * (levels as f64 * t / 2.0).sin();
            (r * (t / 2.0).cos(), r * (t / 2.0).sin())
        });
        let clean = clean_sketch(&stroke, &SketchParams::default()).unwrap();
        let t = Track::with_elevation(&clean.control_points, (0.0, 0.0, 240.0), &ep);
        let n = t.n();
        let deck = t.on_deck();
        let starts = (0..n).filter(|&i| deck[i] && !deck[(i + n - 1) % n]).count();
        assert_eq!(starts, levels - 1);
        assert_eq!(t.crossings.len(), levels * (levels - 1) / 2);
        // Four strips across each span, two triangles each. Each end
        // extends two stations past the terrain cut, once per whole deck.
        assert_eq!(t.deck.len(), 8 * (deck.iter().filter(|&&d| d).count() + 3 * starts));
        let ground = t.surface_coords(1.0);
        for c in &t.crossings {
            assert_eq!(c.kind, Structure::Flyover);
            assert!(deck[c.over]);
            for i in [c.over, c.under] {
                assert_eq!(t.nearest(t.points[i] + glam::DVec3::Y * 0.6, -1) as usize, i);
            }
            if !deck[c.under] {
                // Ground paint must still follow the lowest road where the
                // field could otherwise pick a kerb from a deck overhead.
                let p = t.points[c.under];
                let x = (p.x - ground.x0).round() as usize;
                let z = (p.z - ground.z0).round() as usize;
                let station = ground.data[2 * (z * ground.nx + x) + 1] as f64;
                assert!((station - c.under as f64).abs() < 1.0);
            }
            // Check the footprint, including the edges of skewed approaches.
            let r = c.span as i64;
            for a in -r..=r {
                for b in -r..=r {
                    let i = (c.over as i64 + a).rem_euclid(n as i64) as usize;
                    let j = (c.under as i64 + b).rem_euclid(n as i64) as usize;
                    let d = t.points[i] - t.points[j];
                    if d.x.hypot(d.z) < 2.0 * DECK_HALF {
                        assert!(d.y >= CLEARANCE, "{levels} levels: gap {} at {i} over {j}", d.y);
                    }
                }
            }
        }
        let view = t.terrain_view(2).unwrap();
        let seg: Vec<_> = (0..n).map(|i| t.points[i].distance(t.points[(i + 1) % n])).collect();
        let speed = speed_estimate(&t.curvature, &seg, ep.design_grip);
        for i in 0..n {
            assert!(t.grade[i].abs() <= ep.max_grade + 0.005);
            let load = t.vcurv[i] * speed[i].powi(2) / G;
            assert!(load >= -ep.crest_g - 0.03 && load <= ep.sag_g + 0.05, "{levels} levels: load {load} at {i}");
            if !(-3..=3).any(|k| deck[(i as i64 + k).rem_euclid(n as i64) as usize]) {
                continue;
            }
            for lat in [-HALF_WIDTH, 0.0, HALF_WIDTH] {
                let p = t.points[i] + lat * t.sides[i];
                let y = t.layered_height(p);
                assert!((y - p.y - lat * t.bank[i]).abs() < 0.1, "wheel on wrong level at {i}");
                assert!(view.height_at(p.x, p.z).unwrap() - TERRAIN_DROP < y + ROAD_LIFT, "grass through road at {i}");
            }
        }
        let line = RacingLine::new(Arc::new(t), Arc::new(CarLimits::new(&Default::default())));
        assert!(line.signature().ends_with(":v6"));
        for c in &line.track.crossings {
            for i in [c.over, c.under] {
                assert!(line.wmax_at[i] <= HALF_WIDTH - line.edge_margin + 1e-5);
            }
        }
    }
}

#[test]
fn gravel_beside_a_crossing_cannot_cut_into_the_other_road() {
    let stroke = curve(240, |t| (320.0 * t.sin(), 170.0 * (2.0 * t).sin()));
    let clean = clean_sketch(&stroke, &SketchParams::default()).unwrap();
    let mut t = Track::new(&clean.control_points, DEFAULT_ORIGIN_OFFSET);
    // Put a gravel trap along just one arm of the eight. Its footprint crosses
    // the other arm well away from the centre of the crossing.
    t.gravel_in.fill(9.0);
    t.gravel_out.fill(9.0);
    let c = &t.crossings[0];
    for k in -16..=16 {
        let i = (c.b as i64 + k).rem_euclid(t.n() as i64) as usize;
        t.gravel_out[i] = 26.0;
    }
    let lower = c.a;
    t.apply_elevation(&ElevationParams { seed: 2, candidates: 1, margin: 40.0, ..Default::default() });
    assert_eq!(t.crossings[0].under, lower);
    for k in -16..=16 {
        let i = (lower as i64 + k).rem_euclid(t.n() as i64) as usize;
        for lat in [-6.0, -3.0, 0.0, 3.0, 6.0] {
            let p = t.points[i] + lat * t.sides[i];
            let want = p.y + lat * t.bank[i];
            let got = t.ground_ray(p + glam::DVec3::Y, glam::DVec3::NEG_Y, 2.0).unwrap().0.y;
            assert!((got - want).abs() < 0.05, "surface {:+.3} m off at {k}, {lat} m across", got - want);
        }
    }
}
