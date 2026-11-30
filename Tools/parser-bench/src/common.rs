// Shared timing loop: parse + render to HTML `iterations` times, report the median.
use std::time::Instant;

pub fn run(name: &str, render: impl Fn(&str) -> String) {
    let args: Vec<String> = std::env::args().collect();
    let text = std::fs::read_to_string(&args[1]).expect("read");
    let iterations: usize = args.get(2).and_then(|s| s.parse().ok()).unwrap_or(5);
    let mut times = Vec::new();
    let mut size = 0;
    for _ in 0..iterations {
        let start = Instant::now();
        let html = render(&text);
        times.push(start.elapsed().as_secs_f64() * 1000.0);
        size = html.len();
    }
    times.sort_by(|a, b| a.partial_cmp(b).unwrap());
    println!("{} {} bytes -> {} bytes html: median {:.2} ms (min {:.2})", name, text.len(), size, times[times.len() / 2], times[0]);
}
