#[path = "../common.rs"]
mod common;
use comrak::{markdown_to_html, Options};

fn main() {
    let mut options = Options::default();
    options.extension.table = true;
    options.extension.strikethrough = true;
    options.extension.tasklist = true;
    options.extension.autolink = true;
    options.extension.footnotes = true;
    options.extension.front_matter_delimiter = Some("---".to_string());
    options.render.unsafe_ = true;     // raw HTML kept for the sanitizer, like cmark UNSAFE
    options.render.sourcepos = true;   // needed for task toggling, scroll sync and the outline
    common::run("comrak", |text| markdown_to_html(text, &options));
}
