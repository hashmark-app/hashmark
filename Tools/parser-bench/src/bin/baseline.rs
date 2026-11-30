#[path = "../common.rs"]
mod common;
// Same harness with no parser: subtracting its size gives what a parser adds.
fn main() { common::run("baseline", |text| text.to_uppercase()); }
