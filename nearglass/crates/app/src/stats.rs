//! Measurements of this computer's part of the pipeline.

use std::collections::VecDeque;
use std::time::{Duration, Instant};

const WINDOW: usize = 600;

/// Recent durations, for percentiles.
#[derive(Default)]
pub struct Series(VecDeque<Duration>);

impl Series {
    pub fn add(&mut self, d: Duration) {
        if self.0.len() == WINDOW {
            self.0.pop_front();
        }
        self.0.push_back(d);
    }

    /// Nearest-rank percentiles in milliseconds, or `None` with no data.
    pub fn percentiles(&self) -> Option<[f64; 3]> {
        let mut v: Vec<_> = self.0.iter().copied().collect();
        v.sort_unstable();
        let at = |p: f64| v[((p * v.len() as f64).ceil() as usize).clamp(1, v.len()) - 1].as_secs_f64() * 1000.0;
        (!v.is_empty()).then(|| [at(0.50), at(0.95), at(0.99)])
    }
}

/// Events per second over the last two seconds.
#[derive(Default)]
pub struct Rate(VecDeque<Instant>);

impl Rate {
    pub fn tick(&mut self, now: Instant) {
        self.0.push_back(now);
        self.trim(now);
    }

    fn trim(&mut self, now: Instant) {
        while self.0.front().is_some_and(|t| now.duration_since(*t) > Duration::from_secs(2)) {
            self.0.pop_front();
        }
    }

    pub fn per_second(&mut self, now: Instant) -> f64 {
        self.trim(now);
        match (self.0.front(), self.0.back()) {
            (Some(a), Some(b)) if self.0.len() > 1 => {
                (self.0.len() - 1) as f64 / b.duration_since(*a).as_secs_f64().max(1e-6)
            }
            _ => 0.0,
        }
    }
}

#[derive(Default)]
pub struct VideoStats {
    pub size: (u32, u32),
    pub decoder: &'static str,
    pub decoded: Rate,
    pub shown: Rate,
    pub total_decoded: u64,
    pub total_shown: u64,
    /// Decoded, then replaced by a newer frame before it could be drawn.
    pub superseded: u64,
    /// Frames the decoder has taken in but not returned yet.
    pub held_by_decoder: usize,
    pub decode: Series,
    pub draw: Series,
    /// Last byte received until the picture was handed to Windows for display.
    pub receive_to_present: Series,
    /// From the phone's own timestamp. An estimate: it relies on comparing two clocks.
    pub phone_to_present: Series,
}

fn triple(p: Option<[f64; 3]>) -> String {
    p.map_or("not measured".into(), |[a, b, c]| format!("{a:.1} / {b:.1} / {c:.1} ms"))
}

impl VideoStats {
    pub fn lines(&mut self) -> Vec<(&'static str, String)> {
        let now = Instant::now();
        vec![
            ("Picture", format!("{} x {}", self.size.0, self.size.1)),
            ("Decoder", self.decoder.into()),
            ("Frames decoded", format!("{:.1} per second", self.decoded.per_second(now))),
            ("Frames shown", format!("{:.1} per second", self.shown.per_second(now))),
            ("Skipped for a newer frame", format!("{} of {}", self.superseded, self.total_decoded)),
            ("Held inside decoder", self.held_by_decoder.to_string()),
            ("Decoding, p50 / p95 / p99", triple(self.decode.percentiles())),
            ("Drawing, p50 / p95 / p99", triple(self.draw.percentiles())),
            ("Received to displayed", triple(self.receive_to_present.percentiles())),
            ("Phone to displayed (estimate)", triple(self.phone_to_present.percentiles())),
        ]
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn percentiles_use_nearest_rank() {
        let mut s = Series::default();
        assert_eq!(s.percentiles(), None);
        (1..=100).rev().for_each(|i| s.add(Duration::from_millis(i)));
        assert_eq!(s.percentiles(), Some([50.0, 95.0, 99.0]));
    }

    #[test]
    fn rate_counts_intervals() {
        let (mut r, t) = (Rate::default(), Instant::now());
        (0..60).for_each(|i| r.tick(t + Duration::from_millis(i * 20)));
        assert!((r.per_second(t + Duration::from_millis(1180)) - 50.0).abs() < 0.01);
        assert_eq!(r.per_second(t + Duration::from_secs(60)), 0.0);
    }
}
