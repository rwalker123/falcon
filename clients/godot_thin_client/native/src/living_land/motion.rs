//! Easing and seeded randomness.

/// Hermite ramp from 0 at `a` to 1 at `b`.
pub fn smooth(a: f32, b: f32, x: f32) -> f32 {
    let t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    t * t * (3.0 - 2.0 * t)
}

/// Ramp to 1 that overshoots a little and settles: how new scenery comes up out of the ground.
pub fn pop(x: f32) -> f32 {
    const OVERSHOOT: f32 = 1.6;
    let u = x.clamp(0.0, 1.0) - 1.0;
    1.0 + (OVERSHOOT + 1.0) * u * u * u + OVERSHOOT * u * u
}

/// Mulberry32: small, fast, and the same everywhere, so a hex looks the same on every machine.
#[derive(Clone, Debug)]
pub struct Rng(u32);

impl Rng {
    pub fn new(seed: u32) -> Self {
        Self(seed)
    }

    /// Next value in 0..1.
    pub fn unit(&mut self) -> f32 {
        self.0 = self.0.wrapping_add(0x6D2B_79F5);
        let mut t = (self.0 ^ (self.0 >> 15)).wrapping_mul(1 | self.0);
        t = t.wrapping_add((t ^ (t >> 7)).wrapping_mul(61 | t)) ^ t;
        ((t ^ (t >> 14)) as f64 / 4_294_967_296.0) as f32
    }

    /// A value in `-spread..spread`.
    pub fn jitter(&mut self, spread: f32) -> f32 {
        (self.unit() - 0.5) * 2.0 * spread
    }

    pub fn index(&mut self, len: usize) -> usize {
        ((self.unit() * len as f32) as usize).min(len.saturating_sub(1))
    }

    pub fn coin(&mut self) -> bool {
        self.unit() < 0.5
    }
}

/// A stable seed for a hex.
pub fn hex_seed(col: i32, row: i32) -> u32 {
    (col as u32)
        .wrapping_mul(7919)
        .wrapping_add((row as u32).wrapping_mul(104_729))
}

/// FNV-1a, for seeding by name.
pub fn name_seed(name: &str) -> u32 {
    name.bytes()
        .fold(0x811c_9dc5, |h, b| (h ^ b as u32).wrapping_mul(0x0100_0193))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pop_starts_at_nothing_and_settles_at_full_size() {
        assert!(pop(-1.0).abs() < 1e-5);
        assert!((pop(1.0) - 1.0).abs() < 1e-5);
        assert!(pop(0.7) > 1.0, "it should overshoot on the way");
    }

    #[test]
    fn a_seed_always_gives_the_same_numbers_in_range() {
        let (mut a, mut b) = (Rng::new(hex_seed(12, 7)), Rng::new(hex_seed(12, 7)));
        for _ in 0..200 {
            let v = a.unit();
            assert_eq!(v, b.unit());
            assert!((0.0..1.0).contains(&v));
        }
    }
}
