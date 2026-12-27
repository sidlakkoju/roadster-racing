use godot::classes::Resource;
use godot::prelude::*;
use racer_core::aero::AeroMode;
use racer_core::car::Car;
use racer_core::track::{CoordsBuild, ElevationBuild, SurfaceField, Surface, Track, Zone, PIT_ROAD_WIDTH};
use racer_core::tuning::CarTuning;
use std::collections::VecDeque;
use std::sync::Arc;

mod convert;
mod curbs;
mod device_bind;
mod engine_bind;
mod flac_bind;
mod flood_bind;
mod frontier_bind;
mod haptics_bind;
mod line_search_bind;
mod line_view_bind;
mod link_bind;
#[cfg(target_os = "macos")]
mod links;
mod mesh_tiles_bind;
#[cfg(any(target_os = "ios", target_os = "macos"))]
mod metal;
mod race_bind;
mod spatial_bind;
mod tuner_bind;
mod tunnel_bind;
use convert::{dquat_from_basis, dvec, vec3};
use racer_core::elevation::ElevationParams;

struct RacerExtension;

/// Runs `job` on a new thread, or right here on the single-threaded web build,
/// where Emscripten without pthreads cannot spawn one.
pub(crate) fn spawn_detached(job: impl FnOnce() + Send + 'static) {
    #[cfg(target_family = "wasm")]
    job();
    #[cfg(not(target_family = "wasm"))]
    std::thread::spawn(job);
}

#[gdextension]
unsafe impl ExtensionLibrary for RacerExtension {
    fn on_stage_deinit(stage: InitStage) {
        if stage == InitStage::Core {
            tuner_bind::join_stopping();
        }
    }
}

#[derive(GodotClass)]
#[class(base=RefCounted, init)]
pub struct NativeTrack {
    pub track: Option<Arc<Track>>,
    elevating: Option<Elevating>,
    coords: Option<CoordsBuild>,
}

/// A `build_elevated` in progress (see `elevate_begin`).
struct Elevating {
    track: Track,
    build: ElevationBuild,
}

#[godot_api]
impl NativeTrack {
    /// Use the tire solver's coefficients for the racing line too.
    #[func]
    fn wet_grip(curb: bool) -> f64 {
        if curb { racer_core::track::WET_CURB_GRIP } else { racer_core::track::WET_ROAD_GRIP }
    }

    #[func]
    fn build(&mut self, control_points: PackedVector2Array, origin_offset: Vector3) -> i64 {
        let cps: Vec<(f64, f64)> = control_points.as_slice().iter().map(|p| (p.x as f64, p.y as f64)).collect();
        let t = Track::new(&cps, (origin_offset.x as f64, origin_offset.y as f64, origin_offset.z as f64));
        let n = t.n() as i64;
        self.track = Some(Arc::new(t));
        n
    }

    #[func]
    fn build_elevated(&mut self, control_points: PackedVector2Array, origin_offset: Vector3, seed: i64) -> i64 {
        let cps: Vec<(f64, f64)> = control_points.as_slice().iter().map(|p| (p.x as f64, p.y as f64)).collect();
        let params = ElevationParams { seed: seed as u64, ..Default::default() };
        let t = Track::with_elevation(&cps, (origin_offset.x as f64, origin_offset.y as f64, origin_offset.z as f64), &params);
        let n = t.n() as i64;
        self.track = Some(Arc::new(t));
        n
    }

    /// Tarmac away from the circuit. Call it before any car or line shares the track.
    #[func]
    fn set_paved(&mut self, rects: Array<Rect2>) -> bool {
        let Some(t) = self.track.as_mut().and_then(Arc::get_mut) else { return false };
        t.paved = rects
            .iter_shared()
            .map(|r| racer_core::track::Rect2 { x: r.position.x as f64, y: r.position.y as f64, w: r.size.x as f64, h: r.size.y as f64 })
            .collect();
        true
    }

    /// The web and iOS exports run the normal generator once, for the built-in circuit only.
    /// Keep the original precision of the profile and terrain, including the solid mask.
    #[func]
    fn bake_elevation(&self) -> VarArray {
        let mut data = VarArray::new();
        let Some(t) = &self.track else { return data };
        let Some(g) = &t.terrain else { return data };
        if !t.crossings.is_empty() {
            return data;
        }
        for v in [&t.heights, &t.grade, &t.vcurv, &t.bank] {
            data.push(&PackedFloat64Array::from(v.as_slice()).to_variant());
        }
        data.push(&(t.elevation_seed as i64).to_variant());
        data.push(&PackedFloat64Array::from(&[g.x0, g.z0, g.cell, g.nx as f64, g.nz as f64][..]).to_variant());
        data.push(&PackedFloat32Array::from(g.h.as_slice()).to_variant());
        data.push(&PackedByteArray::from(g.solid.as_slice()).to_variant());
        data
    }

    /// Restore the result of bake_elevation onto a freshly sampled flat track.
    /// A missing or incompatible bake falls back to the paced generator.
    #[func]
    fn restore_elevation(&mut self, data: VarArray) -> bool {
        let Some(t) = self.track.as_mut().and_then(Arc::get_mut) else { return false };
        if !t.crossings.is_empty() || t.terrain.is_some() || data.len() != 8 {
            return false;
        }
        let mut fields = data.iter_shared();
        let mut profile = || fields.next()?.try_to::<PackedFloat64Array>().ok().filter(|v| v.len() == t.n());
        let (Some(heights), Some(grade), Some(vcurv), Some(bank)) = (profile(), profile(), profile(), profile()) else { return false };
        let Ok(seed) = data.at(4).try_to::<i64>() else { return false };
        let Ok(grid) = data.at(5).try_to::<PackedFloat64Array>() else { return false };
        let Ok(h) = data.at(6).try_to::<PackedFloat32Array>() else { return false };
        let Ok(solid) = data.at(7).try_to::<PackedByteArray>() else { return false };
        let &[x0, z0, cell, w, d] = grid.as_slice() else { return false };
        let (nx, nz) = (w as usize, d as usize);
        if nx < 2 || nz < 2 || !x0.is_finite() || !z0.is_finite() || !cell.is_finite() || cell <= 0.0 || nx.checked_mul(nz) != Some(h.len()) || (nx - 1) * (nz - 1) != solid.len() {
            return false;
        }
        let terrain = racer_core::elevation::Terrain { x0, z0, cell, nx, nz, h: h.as_slice().to_vec(), solid: solid.as_slice().to_vec() };
        for (p, &y) in t.points.iter_mut().zip(heights.as_slice()) {
            p.y = y;
        }
        t.heights = heights.as_slice().to_vec();
        t.grade = grade.as_slice().to_vec();
        t.vcurv = vcurv.as_slice().to_vec();
        t.bank = bank.as_slice().to_vec();
        t.elevation_seed = seed as u64;
        t.terrain = Some(Arc::new(terrain));
        true
    }

    /// `build_elevated` in steps, for builds on the main thread: the web, which has no
    /// threads, and the iPhone, which leaves its threads to shader compilation.
    /// `elevate_begin`, then `elevate_step` (a frame's worth each) until it returns true,
    /// then `elevate_finish`, which returns what `build_elevated` does. The track is the
    /// same as `build_elevated`'s.
    #[func]
    fn elevate_begin(&mut self, control_points: PackedVector2Array, origin_offset: Vector3, seed: i64) {
        let cps: Vec<(f64, f64)> = control_points.as_slice().iter().map(|p| (p.x as f64, p.y as f64)).collect();
        let params = ElevationParams { seed: seed as u64, ..Default::default() };
        let track = Track::new(&cps, (origin_offset.x as f64, origin_offset.y as f64, origin_offset.z as f64));
        let build = track.elevation_build(&params);
        self.elevating = Some(Elevating { track, build });
    }

    /// Works for about `budget_ms` (at least one step); true once only `elevate_finish` is left.
    #[func]
    fn elevate_step(&mut self, budget_ms: f64) -> bool {
        let Some(e) = self.elevating.as_mut() else {
            return true;
        };
        let start = std::time::Instant::now();
        loop {
            if e.build.step(&mut e.track) {
                return true;
            }
            if start.elapsed().as_secs_f64() * 1e3 >= budget_ms {
                return false;
            }
        }
    }

    /// 0..1 through the build.
    #[func]
    fn elevate_progress(&self) -> f64 {
        self.elevating.as_ref().map_or(1.0, |e| e.build.progress())
    }

    #[func]
    fn elevate_finish(&mut self) -> i64 {
        let Some(e) = self.elevating.take() else {
            return 0;
        };
        let (mut t, mut build) = (e.track, e.build);
        while !build.step(&mut t) {}
        let n = t.n() as i64;
        self.track = Some(Arc::new(t));
        n
    }

    /// Cleans a hand-drawn stroke (any units) into control points for `build_elevated`.
    #[func]
    fn clean_sketch(&self, stroke: PackedVector2Array, length: f64) -> PackedVector2Array {
        let pts: Vec<(f64, f64)> = stroke.as_slice().iter().map(|p| (p.x as f64, p.y as f64)).collect();
        let params = racer_core::sketch::SketchParams { target_length: if length > 0.0 { length } else { 2400.0 }, ..Default::default() };
        match racer_core::sketch::clean_sketch(&pts, &params) {
            Ok(c) => {
                for n in &c.notes {
                    godot_print!("sketch: {n}");
                }
                PackedVector2Array::from(c.control_points.iter().map(|&(x, z)| Vector2::new(x as f32, z as f32)).collect::<Vec<_>>().as_slice())
            }
            Err(e) => {
                godot_warn!("sketch rejected: {e:?}");
                PackedVector2Array::new()
            }
        }
    }

    /// Five numbers per crossing: over index, under index, structure (0 bridge, 1 tunnel,
    /// 2 open flyover; flat thumbnails show these as bridges),
    /// half-span in track points, crossing angle in radians.
    #[func]
    fn crossings(&self) -> PackedFloat64Array {
        let Some(t) = self.track.as_ref() else {
            return PackedFloat64Array::new();
        };
        let mut out = Vec::new();
        for c in &t.crossings {
            use racer_core::sketch::Structure;
            let kind = match c.kind {
                Structure::Tunnel => 1.0,
                Structure::Flyover if t.terrain.is_some() => 2.0,
                _ => 0.0,
            };
            out.extend_from_slice(&[c.over as f64, c.under as f64, kind, c.span as f64, c.angle]);
        }
        PackedFloat64Array::from(out.as_slice())
    }

    /// The heights were lifted to clear a corner of a crossing's deck, unlike in versions
    /// before 7 of the racing line's signature.
    #[func]
    fn pinched(&self) -> bool {
        self.track.as_ref().is_some_and(|t| t.pinched)
    }

    /// 1 for every track point whose road is carried by a bridge deck or tunnel roof.
    #[func]
    fn deck_mask(&self) -> PackedByteArray {
        let Some(t) = self.track.as_ref() else {
            return PackedByteArray::new();
        };
        PackedByteArray::from(t.on_deck().iter().map(|&b| b as u8).collect::<Vec<u8>>().as_slice())
    }

    #[func]
    fn heights(&self) -> PackedFloat64Array {
        self.track.as_ref().map(|t| PackedFloat64Array::from(t.heights.as_slice())).unwrap_or_default()
    }

    #[func]
    fn bank(&self) -> PackedFloat64Array {
        self.track.as_ref().map(|t| PackedFloat64Array::from(t.bank.as_slice())).unwrap_or_default()
    }

    #[func]
    fn height_at(&self, x: f64, z: f64) -> f64 {
        self.track.as_ref().map(|t| t.surface_height(x, z)).unwrap_or(0.0)
    }

    #[func]
    fn heights_at(&self, points: PackedVector2Array) -> PackedFloat64Array {
        let Some(t) = self.track.as_ref() else {
            return PackedFloat64Array::new();
        };
        let v: Vec<f64> = points.as_slice().iter().map(|p| t.surface_height(p.x as f64, p.y as f64)).collect();
        PackedFloat64Array::from(v.as_slice())
    }

    /// Driving-surface heights for points given with a rough height: the first surface
    /// found from 2.5 m above that height. On a crossing this picks the bridge deck for
    /// the road on top and the ground for the road underneath.
    #[func]
    fn layered_heights_at(&self, points: PackedVector3Array) -> PackedFloat64Array {
        let Some(t) = self.track.as_ref() else {
            return PackedFloat64Array::new();
        };
        points.as_slice().iter().map(|&p| layered_height(t, p)).collect()
    }

    /// The row and column arrays hold triples, documented in TrackSurfaces.
    #[func]
    fn curb_strip(
        &self,
        centres: PackedVector3Array,
        sides: PackedVector3Array,
        rows: PackedFloat64Array,
        columns: PackedFloat64Array,
        signed_length: f64,
        lift: f64,
        skirt: f64,
        base: i32,
    ) -> VarArray {
        let Some(t) = self.track.as_ref() else {
            return VarArray::new();
        };
        curbs::strip(t, centres.as_slice(), sides.as_slice(), rows.as_slice(), columns.as_slice(), signed_length, lift, skirt, base)
    }

    #[func]
    fn terrain_mesh(&self, stride: i64) -> VarArray {
        let mut out = VarArray::new();
        let Some(view) = self.track.as_ref().and_then(|t| t.terrain_view(stride.max(1) as usize)) else {
            return out;
        };
        // Exact-size iterators let godot-rust allocate once and write directly to each slice.
        let verts: PackedVector3Array = view.verts.iter().copied().map(vec3).collect();
        let normals: PackedVector3Array = view.normals.iter().copied().map(vec3).collect();
        let uvs: PackedVector2Array = view.verts.iter().map(|v| Vector2::new((v.x / 8.0) as f32, (v.z / 8.0) as f32)).collect();
        let idx: PackedInt32Array = view.tris.iter().map(|&i| i as i32).collect();
        out.push(&verts.to_variant());
        out.push(&normals.to_variant());
        out.push(&uvs.to_variant());
        out.push(&idx.to_variant());
        out
    }

    #[func]
    fn zones(&self) -> PackedByteArray {
        let Some(t) = self.track.as_ref() else {
            return PackedByteArray::new();
        };
        let mut out = Vec::with_capacity(t.n() * 2);
        for i in 0..t.n() {
            out.push(match t.zone[i] {
                Zone::None => 0u8,
                Zone::Gravel => 1,
                Zone::Tarmac => 2,
            });
            out.push((t.zone_side[i] + 1) as u8);
        }
        PackedByteArray::from(out.as_slice())
    }

    #[func]
    fn paddock(&self) -> PackedFloat64Array {
        let Some(p) = self.track.as_ref().and_then(|t| t.paddock) else {
            return PackedFloat64Array::new();
        };
        PackedFloat64Array::from(
            &[
                p.side, p.entry, p.lane_from, p.lane_to, p.exit, p.wall, p.lane_inner, p.lane_outer, p.pad_outer, p.stand_outer, p.entry_swing, p.entry_swing, p.entry_join, p.entry_nose, p.exit_swing, p.exit_join,
                p.exit_nose, p.exit_join, PIT_ROAD_WIDTH, p.nose_lat(), p.building_length, p.size as f64,
            ][..],
        )
    }

    #[func]
    fn pit_profile(&self, step: f64) -> PackedFloat32Array {
        let Some((from, bands)) = self.track.as_ref().and_then(|t| t.pit_profile(step.max(0.05))) else {
            return PackedFloat32Array::new();
        };
        let mut out = vec![from as f32, step.max(0.05) as f32, bands.len() as f32, 0.0];
        for b in bands {
            out.extend_from_slice(&[b.paved_inner as f32, b.paved_outer as f32, b.road_inner as f32, b.road_outer as f32]);
        }
        PackedFloat32Array::from(out.as_slice())
    }

    #[func]
    fn kerbs(&self) -> PackedByteArray {
        self.track.as_ref().map(|t| PackedByteArray::from(t.kerb.as_slice())).unwrap_or_default()
    }

    #[func]
    fn zone_edges(&self) -> PackedFloat32Array {
        let Some(t) = self.track.as_ref() else {
            return PackedFloat32Array::new();
        };
        let mut out = Vec::with_capacity(t.n() * 3);
        for i in 0..t.n() {
            out.extend_from_slice(&[t.gravel_in[i] as f32, t.gravel_out[i] as f32, t.runoff_out[i] as f32]);
        }
        PackedFloat32Array::from(out.as_slice())
    }

    #[func]
    fn surface_kind_point(&self, p: Vector3, index: i64) -> i64 {
        let Some(t) = self.track.as_ref() else {
            return 0;
        };
        surface_code(t.surface_kind(dvec(p), (index.max(0) as usize).min(t.n() - 1)))
    }

    #[func]
    fn surface_coords(&self, cell: f64) -> VarArray {
        let Some(t) = self.track.as_ref() else {
            return VarArray::new();
        };
        field_array(&t.surface_coords(cell))
    }

    /// `surface_coords` in steps, for builds on the main thread (see `elevate_begin`):
    /// `surface_coords_begin`, then `surface_coords_step` (a frame's worth each) until it
    /// returns true, then `surface_coords_finish`, which returns what `surface_coords` does.
    #[func]
    fn surface_coords_begin(&mut self, cell: f64) {
        self.coords = self.track.as_ref().map(|t| t.surface_coords_build(cell));
    }

    /// Works for about `budget_ms` (at least one row); true once only `surface_coords_finish`
    /// is left.
    #[func]
    fn surface_coords_step(&mut self, budget_ms: f64) -> bool {
        let (Some(t), Some(b)) = (self.track.as_ref(), self.coords.as_mut()) else {
            return true;
        };
        let start = std::time::Instant::now();
        loop {
            if b.step(t) {
                return true;
            }
            if start.elapsed().as_secs_f64() * 1e3 >= budget_ms {
                return false;
            }
        }
    }

    #[func]
    fn surface_coords_finish(&mut self) -> VarArray {
        let (Some(t), Some(mut b)) = (self.track.as_ref(), self.coords.take()) else {
            return VarArray::new();
        };
        while !b.step(t) {}
        field_array(&b.finish())
    }

    #[func]
    fn surface_kind_at(&self, lateral: f64, index: i64) -> i64 {
        let Some(t) = self.track.as_ref() else {
            return 0;
        };
        surface_code(t.surface_at(lateral, (index.max(0) as usize).min(t.n() - 1)))
    }

    #[func]
    fn surface_field(&self, cell: f64) -> VarArray {
        let Some(t) = self.track.as_ref() else {
            return VarArray::new();
        };
        field_array(&t.surface_field(cell))
    }

    #[func]
    fn collision_faces(&self) -> PackedVector3Array {
        let mut faces = PackedVector3Array::new();
        let Some(track) = &self.track else {
            return faces;
        };
        let Some(terrain) = &track.terrain else {
            return faces;
        };
        faces.resize(3 * (terrain.collision_triangle_count() + track.deck.len()));
        let mut slots = faces.as_mut_slice().chunks_exact_mut(3);
        let mut emit = |[a, b, c]: [glam::DVec3; 3]| {
            // Godot's front faces are clockwise; the core winds its triangles normal up.
            slots.next().unwrap().copy_from_slice(&[a, c, b].map(vec3));
        };
        terrain.visit_collision_triangles(&mut emit);
        track.deck.iter().copied().for_each(emit);
        debug_assert!(slots.next().is_none());
        faces
    }
}

fn layered_height(track: &Track, p: Vector3) -> f64 {
    track.layered_height(convert::dvec(p))
}

/// Checks a rendered block. A non-finite sample would stick in every bus effect after
/// it (reverbs, the compressor), so a bad block is replaced with silence and the caller
/// resets its state. Returns whether the block was fine.
pub fn finite_or_silence(block: &mut [[f32; 2]]) -> bool {
    if block.iter().all(|f| f[0].is_finite() && f[1].is_finite()) {
        return true;
    }
    block.iter_mut().for_each(|f| *f = [0.0, 0.0]);
    false
}

pub fn read_tuning(res: &Gd<Resource>) -> CarTuning {
    let mut t = CarTuning::default();
    t.gt3rs_aero = res.get("car_id").try_to::<GString>().is_ok_and(|id| id == "gt3rs");
    let f = |name: &str| -> f64 { res.get(name).try_to::<f64>().unwrap_or(f64::NAN) };
    macro_rules! load {
        ($($field:ident),*) => {
            $(
                let v = f(stringify!($field));
                if v.is_finite() {
                    t.$field = v;
                }
            )*
        };
    }
    load!(
        wheelbase, track_front, track_rear, wheel_radius_front, wheel_radius_rear, wheel_width_front, wheel_width_rear, mount_height, body_length, body_width, body_height, body_center_y, inertia_length, inertia_width, inertia_height,
        mass, com_height, com_forward, drag_area, downforce_front, downforce_rear, fan_downforce, aero_ride_sensitivity, rolling_resistance, spring_front, spring_rear,
        damper_bump, damper_rebound, rest_length, max_compression, bump_travel_front, bump_travel_rear, anti_roll_front, anti_roll_rear, tire_grip,
        rear_grip_scale, peak_slip_ratio, peak_slip_angle_deg, tire_falloff, load_sensitivity, low_speed_slip_floor,
        max_steer_deg, high_speed_steer_deg, steer_speed_ref, steer_smoothing, countersteer_assist,
        idle_rpm, redline_rpm, peak_torque, peak_torque_rpm, engine_braking, launch_rpm, final_drive, reverse_ratio,
        drivetrain_efficiency, shift_time, shift_up_rpm, shift_down_rpm, lsd_stiffness, lsd_preload, torque_vectoring, reverse_engage_kmh,
        brake_torque, brake_bias_front, abs_enabled, tc_enabled, tc_slip_limit, tc_min_speed, rear_steer_low, rear_steer_high,
        rear_steer_max_deg
    );
    if let Ok(c) = res.get("torque_curve").try_to::<PackedFloat32Array>() {
        t.torque_curve = c.as_slice().iter().map(|v| *v as f64).collect();
    }
    if let Ok(g) = res.get("gear_ratios").try_to::<PackedFloat32Array>() {
        if !g.is_empty() {
            t.gear_ratios = g.as_slice().iter().map(|v| *v as f64).collect();
        }
    }
    t
}

fn aero_mode(index: i64) -> AeroMode {
    match index {
        1 => AeroMode::High,
        2 => AeroMode::Low,
        3 => AeroMode::Brake,
        _ => AeroMode::Auto,
    }
}

pub const OUT_HEADER: usize = 25;
pub const OUT_WHEEL: usize = 28;

#[derive(GodotClass)]
#[class(base=RefCounted)]
pub struct NativeCar {
    car: Car,
    track: Option<Arc<Track>>,
    out: PackedFloat64Array,
    history: VecDeque<(i64, Car)>,
}

#[godot_api]
impl IRefCounted for NativeCar {
    fn init(_base: Base<RefCounted>) -> Self {
        let mut out = PackedFloat64Array::new();
        out.resize(OUT_HEADER + 4 * OUT_WHEEL);
        NativeCar { car: Car::new(CarTuning::default()), track: None, out, history: VecDeque::new() }
    }
}

#[godot_api]
impl NativeCar {
    #[func]
    fn set_tuning(&mut self, tuning: Gd<Resource>) {
        if self.car.flight.is_some() && !tuning.get("car_id").try_to::<GString>().is_ok_and(|id| id == "roadster") {
            self.car.flight = None;
        }
        self.car.set_tuning(read_tuning(&tuning));
    }

    #[func]
    fn start_flight(&mut self, request: GString, mounts: PackedVector3Array, directions: PackedVector3Array) {
        use racer_core::flight::{Maneuver, NOZZLES};
        if mounts.len() != NOZZLES || directions.len() != NOZZLES {
            return;
        }
        let mode = match request.to_string().as_str() {
            "pilot" => Maneuver::Pilot,
            "boost" => Maneuver::Boost,
            "jump" => Maneuver::Jump,
            "flip" => Maneuver::Kickflip,
            "ramp" => Maneuver::Ramp,
            "launch" => Maneuver::Launch,
            _ => return,
        };
        self.car.start_flight(
            mode,
            std::array::from_fn(|i| dvec(mounts.as_slice()[i])),
            std::array::from_fn(|i| dvec(directions.as_slice()[i]).normalize()),
        );
    }

    #[func]
    fn pilot_mode(&self) -> i32 {
        self.car.flight.as_ref().map_or(0, |h| h.pilot_mode())
    }

    #[func]
    fn jet_active(&self) -> bool {
        self.car.flight.is_some()
    }

    #[func]
    fn pilot_input(&mut self, boost: bool, fly: bool, rates: Vector3, ground_normal: Vector3,
        contact_d: f64, lift_kn: f64, response: f64, coast: f64, catch_margin: f64,
        braking: f64, touchdown: f64, leveling: f64) {
        if let Some(h) = &mut self.car.flight {
            h.pilot_input(racer_core::flight::PilotInput {
                boost, fly, rates: dvec(rates), ground_normal: dvec(ground_normal).normalize_or_zero(),
                contact_d, lift: lift_kn * 1000., response, coast, catch_margin, braking, touchdown, leveling,
            });
        }
    }

    #[func]
    fn hover_active(&self) -> bool {
        self.car.flying()
    }

    #[func]
    fn jet_forces(&self) -> PackedFloat64Array {
        self.car.flight.as_ref().map_or_else(PackedFloat64Array::new, |h| {
            PackedFloat64Array::from(h.thrust.as_slice())
        })
    }

    #[func]
    fn nitrogen_kg(&self) -> f64 {
        self.car.nitrogen_kg
    }

    /// Adds this share of a full supply, wherever the car is (DifficultyPreset.copv_refill).
    #[func]
    fn top_up(&mut self, share: f64) {
        let full = racer_core::flight::FULL_KG;
        self.car.nitrogen_kg = (self.car.nitrogen_kg + share.max(0.0) * full).min(full);
    }

    /// One physics tick at a refill pad (see Car::refill).
    #[func]
    fn refill(&mut self, delta: f64, on_pad: bool) {
        self.car.refill(delta, on_pad);
    }

    /// Seconds into the refill at a saved frame, or now when it is negative.
    #[func]
    fn refill_time(&self, frame: i64) -> f64 {
        let Some(index) = self.displayed_index(frame) else {
            return 0.0;
        };
        self.history.get(index).map_or(&self.car, |(_, car)| car).refill_time
    }

    fn displayed_index(&self, frame: i64) -> Option<usize> {
        if frame < 0 {
            Some(self.history.len())
        } else {
            self.history.iter().rposition(|(f, _)| *f == frame)
        }
    }

    /// Relative pressure, supply and available thrust. Avoid building the
    /// flight lab's actuator arrays and trace on every HUD redraw.
    #[func]
    fn copv_levels(&self, frame: i64) -> Vector3 {
        let Some(index) = self.displayed_index(frame) else {
            return Vector3::ZERO;
        };
        let c = self.history.get(index).map_or(&self.car, |(_, car)| car);
        vec3(racer_core::flight::copv_levels(c.nitrogen_kg))
    }

    #[func]
    fn flight_telemetry(&self, frame: i64, trace_start: i64) -> VarDictionary {
        use racer_core::flight::{self, EXHAUST_SPEED, FULL_KG, LIMITS, NOZZLES};
        let Some(index) = self.displayed_index(frame) else {
            return VarDictionary::new();
        };
        let c = self.history.get(index).map_or(&self.car, |(_, car)| car);
        let h = c.flight.as_deref();
        let jets = h.map_or([0.; NOZZLES], |h| h.thrust);
        let (force, moments) = h.map(|h| h.output(c.center_of_mass)).unwrap_or_default();
        let demand = h.and_then(|h| h.demand);
        let (lift, moment) = demand.unwrap_or_default();
        let mut data = vdict! {
            "phase" => h.map_or("Idle", |h| h.phase_name()),
            "kg" => c.nitrogen_kg,
            "capacity" => FULL_KG,
            "reserve" => flight::reserve(c.tuning.mass),
            "flow" => jets.iter().sum::<f64>() / EXHAUST_SPEED,
            "pressure" => c.nitrogen_kg / FULL_KG,
            "knee" => flight::REGULATOR_KNEE,
            "limit" => flight::thrust_limit(c.nitrogen_kg),
            "jets" => &PackedFloat64Array::from(jets.as_slice()),
            "ratings" => &PackedFloat64Array::from(LIMITS.as_slice()),
            "height" => h.map_or(0., |h| h.height(c)),
            "climb" => c.linear_velocity.y,
            "roll_rate" => c.angular_velocity.dot(-c.forward()).to_degrees(),
            "rates" => vec3(c.rotation.conjugate() * c.angular_velocity),
            "requested_rates" => vec3(h.map_or(glam::DVec3::ZERO, |h| h.requested_rates)),
            "allocated" => demand.is_some(),
            "lift_request" => lift,
            "torque_request" => vec3(moment),
            "force" => vec3(force),
            "torque" => vec3(moments.iter().sum()),
            "moments" => &PackedVector3Array::from(moments.map(vec3).as_slice()),
        };
        if trace_start >= 0 {
            // One height per saved physics snapshot, oldest first. Gaps
            // separate manoeuvres. Never read past the rewind playhead.
            let end = (index + 1).min(self.history.len());
            let mut heights = PackedFloat32Array::new();
            for (saved, car) in self.history.range(end.saturating_sub(150)..end) {
                if *saved < trace_start {
                    continue;
                }
                heights.push(car.flight.as_ref().map_or(f32::NAN, |h| h.height(car) as f32));
            }
            data.set("heights", &heights);
        }
        data
    }

    /// How hard the ground-effect fans run, 0 (off) to 1 (normal), scaling the
    /// tuning's fan downforce.
    #[func]
    fn set_fan_scale(&mut self, scale: f64) {
        self.car.fan_scale = if scale.is_finite() { scale.clamp(0.0, 1.0) } else { 1.0 };
    }

    #[func]
    fn inertia(&self) -> Vector3 {
        if self.car.tuning.inertia_length > 0.0 {
            vec3(racer_core::car::inertia_diagonal(&self.car.tuning))
        } else {
            Vector3::ZERO
        }
    }

    #[func]
    fn set_track(&mut self, track: Option<Gd<NativeTrack>>) {
        self.track = track.and_then(|t| t.bind().track.clone());
    }

    /// The country round the circuit, for its sand and water (see NativeFrontier).
    #[func]
    fn set_land(&mut self, land: Option<Gd<frontier_bind::NativeFrontier>>) {
        self.car.land = land.and_then(|l| l.bind().land.clone());
    }

    #[func]
    fn save_state(&mut self, frame: i64, capacity: i64) {
        while self.history.back().is_some_and(|h| h.0 >= frame) {
            self.history.pop_back();
        }
        self.history.push_back((frame, self.car.clone()));
        while self.history.len() > capacity.max(1) as usize {
            self.history.pop_front();
        }
    }

    #[func]
    fn trim_rewind_history(&mut self, through: i64) {
        // A restart can cancel a hold on a capture frame. The flight HUD
        // still reads that last sample until the next physics tick.
        let mut latest = self.history.len().saturating_sub(1);
        while latest > 0 && self.history[latest - 1].0 > through {
            latest -= 1;
            self.history.remove(latest);
        }
    }

    #[func]
    fn load_state(&mut self, frame: i64) -> bool {
        while self.history.back().is_some_and(|h| h.0 > frame) {
            self.history.pop_back();
        }
        match self.history.back() {
            Some((f, car)) if *f == frame => {
                self.car = car.clone();
                true
            }
            _ => false,
        }
    }

    #[func]
    fn clear_states(&mut self) {
        self.history.clear();
    }

    /// The showroom and paused inspection advance only the mechanism.
    #[func]
    fn preview_aero(&mut self, delta: f64, setting: i64) -> Vector3 {
        self.car.aero_setting = aero_mode(setting);
        self.car.advance_aero(delta);
        let aero = self.car.aero;
        let (low, brake) = aero.weights();
        Vector3::new(aero.mode as u8 as f32, low as f32, brake as f32)
    }

    #[func]
    fn aero_load(&self) -> Vector2 {
        Vector2::new(self.car.aero_front as f32, self.car.aero_rear as f32)
    }

    #[func]
    fn reset(&mut self) {
        let p = self.car.position;
        let r = self.car.rotation;
        self.car.reset_to(p, r);
    }

    #[func]
    fn step(
        &mut self,
        delta: f64,
        xform: Transform3D,
        linear_velocity: Vector3,
        angular_velocity: Vector3,
        center_of_mass: Vector3,
        inputs: PackedFloat64Array,
        hits: PackedFloat64Array,
    ) -> PackedFloat64Array {
        let c = &mut self.car;
        c.position = dvec(xform.origin);
        c.rotation = dquat_from_basis(&xform.basis);
        c.linear_velocity = dvec(linear_velocity);
        c.angular_velocity = dvec(angular_velocity);
        c.center_of_mass = dvec(center_of_mass);
        let i = inputs.as_slice();
        c.input_steer = i[0];
        c.input_throttle = i[1];
        c.input_brake = i[2];
        c.hold = i[3] > 0.5;
        c.draft = i[4];
        c.gear = i[5] as i32;
        c.aero_setting = aero_mode(i[10] as i64);
        c.wet = i.get(11).is_some_and(|&v| v > 0.5);
        for k in 0..4 {
            c.wheels[k].spin = i[6 + k];
        }
        let h = hits.as_slice();
        let mut ground = [None; 4];
        for k in 0..4 {
            let b = k * 7;
            if h[b] > 0.5 {
                ground[k] = Some((
                    glam::DVec3::new(h[b + 1], h[b + 2], h[b + 3]),
                    glam::DVec3::new(h[b + 4], h[b + 5], h[b + 6]),
                ));
            }
        }
        c.ground_hits = Some(ground);
        c.physics_process(delta, self.track.as_deref());
        let (force, torque) = c.take_force_torque();
        let o = self.out.as_mut_slice();
        o[0] = force.x;
        o[1] = force.y;
        o[2] = force.z;
        o[3] = torque.x;
        o[4] = torque.y;
        o[5] = torque.z;
        o[6] = c.gear as f64;
        o[7] = c.engine_rpm;
        o[8] = c.speed;
        o[9] = c.steer_angle;
        o[10] = c.body_slip;
        o[11] = c.tc_active as i32 as f64;
        o[12] = c.abs_active as i32 as f64;
        o[13] = c.limiter as i32 as f64;
        o[14] = c.shifting;
        o[15] = c.engine_load;
        o[16] = c.shift_count as f64;
        o[17] = c.last_shift_up as i32 as f64;
        o[18] = c.since_shift;
        o[19] = c.reverse_timer;
        let (low, brake) = c.aero.weights();
        o[20] = c.aero.mode as u8 as f64;
        o[21] = low;
        o[22] = brake;
        o[23] = c.afloat;
        o[24] = c.filled;
        for k in 0..4 {
            let w = &c.wheels[k];
            let b = OUT_HEADER + k * OUT_WHEEL;
            o[b] = w.grounded as i32 as f64;
            o[b + 1] = w.compression;
            o[b + 2] = w.prev_compression;
            o[b + 3] = w.compression_rate;
            o[b + 4] = w.load;
            o[b + 5] = w.spin;
            o[b + 6] = w.slip_ratio;
            o[b + 7] = w.slip_angle;
            o[b + 8] = w.grip_usage;
            o[b + 9] = w.fx;
            o[b + 10] = w.fy;
            o[b + 11] = w.drive_torque;
            o[b + 12] = w.brake_torque;
            o[b + 13] = w.tc_cut;
            o[b + 14] = w.abs_cut;
            o[b + 15] = w.surface;
            o[b + 16] = surface_code(w.surface_kind) as f64;
            o[b + 17] = w.track_hint as f64;
            o[b + 18] = w.contact.x;
            o[b + 19] = w.contact.y;
            o[b + 20] = w.contact.z;
            o[b + 21] = w.normal.x;
            o[b + 22] = w.normal.y;
            o[b + 23] = w.normal.z;
            o[b + 24] = w.depth;
            o[b + 25] = w.sunk;
            o[b + 26] = w.footing.sand;
            o[b + 27] = w.footing.damp;
        }
        self.out.clone()
    }
}

/// The numbers of RaceTrack.Surface.
fn surface_code(s: Surface) -> i64 {
    match s {
        Surface::Road => 0,
        Surface::Curb => 1,
        Surface::Grass => 2,
        Surface::Gravel => 3,
        Surface::Sand => 4,
    }
}

/// A surface field as GDScript takes it: origin and cell size, grid size, data.
fn field_array(f: &SurfaceField) -> VarArray {
    let mut out = VarArray::new();
    out.push(&Vector4::new(f.x0 as f32, f.z0 as f32, f.cell as f32, 0.0).to_variant());
    out.push(&Vector2i::new(f.nx as i32, f.nz as i32).to_variant());
    out.push(&PackedFloat32Array::from(f.data.as_slice()).to_variant());
    out
}
